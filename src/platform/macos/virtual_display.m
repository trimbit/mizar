/**
 * @file src/platform/macos/virtual_display.m
 * @brief CGVirtualDisplay-based virtual display management for macOS 14+.
 *
 * Spawns a helper subprocess (vd_helper) to create and hold the virtual display.
 * This avoids process-level state in Mizar (TCC, frameworks, etc.) that prevents
 * CGVirtualDisplay from registering with WindowServer when created in-process.
 *
 * This file is compiled with ARC (-fobjc-arc). See macos.cmake.
 */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "virtual_display.h"
#include "virtual_display_barrier.h"

extern char **environ;

typedef struct {
  bool valid;
  int stream_width;
  int stream_height;
  int fps;
  int logical_width;
  int logical_height;
  int backing_width;
  int backing_height;
  uint32_t product_id;
  bool enable_hdr;
} vd_params_t;

// Lifecycle & IPC state protected by vd_mutex; display_id/edr_headroom readable lock-free.
// Lock order: vd_mutex (outer) -> vd_reconfig_mutex (inner leaf). Never acquire vd_mutex
// inside vd_reconfig_mutex or inside the CoreGraphics reconfiguration callback.
static pthread_mutex_t vd_mutex = PTHREAD_MUTEX_INITIALIZER;
static pid_t vd_helper_pid = 0;
static _Atomic uint32_t vd_display_id = 0;
static _Atomic double vd_edr_headroom = 1.0;
static _Atomic int vd_lifecycle_state_atomic = VD_STATE_INACTIVE;
static int vd_ctrl_pipe_write = -1;
static int vd_ctrl_pipe_read = -1;
static vd_params_t vd_last_params = {0};
static dispatch_source_t vd_destroy_timer = nil;
static uint64_t vd_destroy_gen = 0;
static vd_lifecycle_machine_t vd_lifecycle = {
  .state = VD_STATE_INACTIVE,
  .virtual_display_enabled = true,
  .warm_standby_seconds = MIZAR_VD_DEFAULT_WARM_STANDBY_SECONDS,
  .physical_attach_grace_seconds = MIZAR_VD_DEFAULT_PHYSICAL_ATTACH_GRACE_SECONDS,
};
static bool vd_cg_callback_registered = false;
static dispatch_queue_t vd_lifecycle_queue = nil;

// CoreGraphics reconfiguration confirmation barrier state (leaf lock only).
static pthread_mutex_t vd_reconfig_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t vd_reconfig_cond = PTHREAD_COND_INITIALIZER;
static bool vd_reconfig_in_progress = false;
static int64_t vd_reconfig_begin_ms = 0;
static uint64_t vd_reconfig_completed_gen = 0;
static int vd_active_reconfig_ops = 0;

static int64_t monotonic_now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000LL + (int64_t)ts.tv_nsec / 1000000LL;
}

static dispatch_queue_t get_lifecycle_queue(void) {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    vd_lifecycle_queue = dispatch_queue_create("io.github.trimbit.mizar.vd_lifecycle", DISPATCH_QUEUE_SERIAL);
  });
  return vd_lifecycle_queue;
}

static void handle_topology_change_async(void);

static void vd_cg_reconfig_callback(CGDirectDisplayID display,
                                    CGDisplayChangeSummaryFlags flags,
                                    void *userInfo) {
  (void)display;
  (void)userInfo;

  const bool is_begin = (flags & kCGDisplayBeginConfigurationFlag) != 0;
  const int64_t now_ms = monotonic_now_ms();

  pthread_mutex_lock(&vd_reconfig_mutex);
  if (is_begin) {
    vd_reconfig_in_progress = true;
    vd_reconfig_begin_ms = now_ms;
  } else {
    vd_reconfig_in_progress = false;
    vd_reconfig_begin_ms = 0;
    ++vd_reconfig_completed_gen;
    pthread_cond_broadcast(&vd_reconfig_cond);
  }
  pthread_mutex_unlock(&vd_reconfig_mutex);

  if (!is_begin &&
      atomic_load_explicit(&vd_display_id, memory_order_acquire) != 0 &&
      (flags & (kCGDisplayAddFlag | kCGDisplayRemoveFlag |
                kCGDisplayEnabledFlag | kCGDisplayDisabledFlag)) != 0) {
    dispatch_async(get_lifecycle_queue(), ^{
      handle_topology_change_async();
    });
  }
}

static void ensure_cg_reconfig_callback_locked(void) {
  if (!vd_cg_callback_registered) {
    if (CGDisplayRegisterReconfigurationCallback(vd_cg_reconfig_callback, NULL) == kCGErrorSuccess) {
      vd_cg_callback_registered = true;
    }
  }
}

static bool take_cg_reconfig_callback_unregister_locked(void) {
  if (!vd_cg_callback_registered) {
    return false;
  }
  vd_cg_callback_registered = false;
  return true;
}

static void unregister_cg_reconfig_callback_unlocked(bool should_unregister) {
  if (should_unregister) {
    CGDisplayRemoveReconfigurationCallback(vd_cg_reconfig_callback, NULL);
  }
}

static uint64_t begin_reconfig_op(void) {
  pthread_mutex_lock(&vd_reconfig_mutex);
  ++vd_active_reconfig_ops;
  const uint64_t gen = vd_reconfig_completed_gen;
  pthread_mutex_unlock(&vd_reconfig_mutex);
  return gen;
}

static void end_reconfig_op(void) {
  pthread_mutex_lock(&vd_reconfig_mutex);
  if (vd_active_reconfig_ops > 0) {
    --vd_active_reconfig_ops;
  }
  pthread_cond_broadcast(&vd_reconfig_cond);
  pthread_mutex_unlock(&vd_reconfig_mutex);
}

static bool probe_cg_display_geometry(uint32_t display_id,
                                      vd_display_geometry_probe_t *out_probe,
                                      void *ctx) {
  (void)ctx;
  if (!out_probe || display_id == 0) {
    return false;
  }
  memset(out_probe, 0, sizeof(*out_probe));
  out_probe->display_id = display_id;
  out_probe->is_online = CGDisplayIsOnline(display_id) ? true : false;

  CGDirectDisplayID activeDisplays[32];
  uint32_t displayCount = 0;
  if (CGGetActiveDisplayList(32, activeDisplays, &displayCount) == kCGErrorSuccess) {
    for (uint32_t i = 0; i < displayCount; ++i) {
      if (activeDisplays[i] == display_id) {
        out_probe->in_active_list = true;
        break;
      }
    }
  }

  const CGRect bounds = CGDisplayBounds(display_id);
  if (!CGRectIsEmpty(bounds) && isfinite(bounds.size.width) && isfinite(bounds.size.height)) {
    out_probe->has_bounds = true;
    out_probe->bounds_width = (int)llround(bounds.size.width);
    out_probe->bounds_height = (int)llround(bounds.size.height);
  }

  CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display_id);
  if (mode) {
    out_probe->has_mode = true;
    out_probe->mode_logical_width = (int)CGDisplayModeGetWidth(mode);
    out_probe->mode_logical_height = (int)CGDisplayModeGetHeight(mode);
    out_probe->mode_pixel_width = (int)CGDisplayModeGetPixelWidth(mode);
    out_probe->mode_pixel_height = (int)CGDisplayModeGetPixelHeight(mode);
    CFRelease(mode);
  }

  const int64_t now_ms = monotonic_now_ms();
  pthread_mutex_lock(&vd_reconfig_mutex);
  out_probe->reconfig_in_progress = vd_reconfig_in_progress;
  out_probe->reconfig_in_progress_ms =
    (vd_reconfig_in_progress && vd_reconfig_begin_ms > 0 && now_ms >= vd_reconfig_begin_ms)
      ? (now_ms - vd_reconfig_begin_ms)
      : 0;
  out_probe->reconfig_completed_gen = vd_reconfig_completed_gen;
  pthread_mutex_unlock(&vd_reconfig_mutex);

  return true;
}

static int64_t barrier_now_ms_cb(void *ctx) {
  (void)ctx;
  return monotonic_now_ms();
}

static void barrier_wait_step_cb(int wait_ms, uint64_t observed_gen, void *ctx) {
  (void)ctx;
  if (wait_ms <= 0) {
    return;
  }
  struct timespec rel_ts;
  rel_ts.tv_sec = (time_t)(wait_ms / 1000);
  rel_ts.tv_nsec = (long)(wait_ms % 1000) * 1000000L;

  pthread_mutex_lock(&vd_reconfig_mutex);
  if (vd_reconfig_completed_gen == observed_gen) {
    pthread_cond_timedwait_relative_np(&vd_reconfig_cond, &vd_reconfig_mutex, &rel_ts);
  }
  pthread_mutex_unlock(&vd_reconfig_mutex);
}

static vd_barrier_result_t wait_for_cg_reconfig_confirmation(uint32_t display_id,
                                                             int expected_logical_w,
                                                             int expected_logical_h,
                                                             int expected_backing_w,
                                                             int expected_backing_h,
                                                             uint64_t before_gen,
                                                             bool require_reconfig_event,
                                                             int timeout_ms) {
  vd_barrier_expectation_t expect = {
    .display_id = display_id,
    .expected_logical_width = expected_logical_w,
    .expected_logical_height = expected_logical_h,
    .expected_backing_width = expected_backing_w,
    .expected_backing_height = expected_backing_h,
    .min_reconfig_gen = before_gen,
    .require_geometry_match = (expected_logical_w > 0 && expected_logical_h > 0),
    .require_reconfig_event = require_reconfig_event,
    .event_grace_ms = MIZAR_VD_BARRIER_EVENT_GRACE_MS,
  };
  return vd_barrier_wait_with_hooks(
    &expect,
    timeout_ms,
    MIZAR_VD_BARRIER_POLL_STEP_MS,
    probe_cg_display_geometry,
    barrier_now_ms_cb,
    barrier_wait_step_cb,
    NULL
  );
}

static bool probe_has_physical_display_locked(void) {
  const uint32_t own_id = atomic_load_explicit(&vd_display_id, memory_order_acquire);
  CGDirectDisplayID onlineDisplays[32];
  uint32_t count = 0;
  if (CGGetOnlineDisplayList(32, onlineDisplays, &count) != kCGErrorSuccess || count == 0) {
    return false;
  }
  vd_display_probe_t probes[32];
  const uint32_t capped = count > 32 ? 32 : count;
  for (uint32_t i = 0; i < capped; ++i) {
    const CGDirectDisplayID d = onlineDisplays[i];
    probes[i] = (vd_display_probe_t){
      .display_id = (uint32_t)d,
      .vendor_id = CGDisplayVendorNumber(d),
      .model_id = CGDisplayModelNumber(d),
      .is_online = CGDisplayIsOnline(d) ? true : false,
      .is_builtin = CGDisplayIsBuiltin(d) ? true : false,
    };
  }
  return vd_has_physical_display(probes, capped, own_id);
}

static void sync_lifecycle_state_atomic_locked(void) {
  atomic_store_explicit(&vd_lifecycle_state_atomic, (int)vd_lifecycle.state, memory_order_release);
}

static void cancel_pending_destroy_locked(void) {
  ++vd_destroy_gen;
  if (vd_destroy_timer) {
    dispatch_source_cancel(vd_destroy_timer);
    vd_destroy_timer = nil;
  }
}

static void clear_dead_helper_state_locked(void) {
  if (vd_ctrl_pipe_write != -1) {
    close(vd_ctrl_pipe_write);
    vd_ctrl_pipe_write = -1;
  }
  if (vd_ctrl_pipe_read != -1) {
    close(vd_ctrl_pipe_read);
    vd_ctrl_pipe_read = -1;
  }
  vd_helper_pid = 0;
  atomic_store_explicit(&vd_display_id, 0, memory_order_release);
  atomic_store_explicit(&vd_edr_headroom, 1.0, memory_order_release);
  vd_last_params.valid = false;
  macos_invalidate_sck_ready_content();
}

static void terminate_helper_process(pid_t pid, uint32_t display_id);
static void arm_standby_destroy_timer_locked(int delay_seconds);

static bool apply_lifecycle_transition_locked(const vd_lifecycle_transition_t *tr,
                                              bool has_physical_display,
                                              const char *reason) {
  sync_lifecycle_state_atomic_locked();
  const uint32_t current_id = atomic_load_explicit(&vd_display_id, memory_order_relaxed);
  if (tr->prev_state != tr->next_state || tr->action != VD_ACTION_NONE) {
    NSLog(@"[Mizar] Virtual display %u lifecycle (%s): %s -> %s (action=%s, delay=%ds, headless=%s, policy=%s)",
          current_id,
          reason ? reason : "event",
          vd_lifecycle_state_name(tr->prev_state),
          vd_lifecycle_state_name(tr->next_state),
          vd_lifecycle_action_name(tr->action),
          tr->delay_seconds,
          has_physical_display ? "no" : "yes",
          vd_lifecycle.virtual_display_enabled ? "enabled" : "disabled");
  }

  switch (tr->action) {
    case VD_ACTION_NONE:
      return false;

    case VD_ACTION_CANCEL_DESTROY:
    case VD_ACTION_KEEP_ANCHOR:
      cancel_pending_destroy_locked();
      return false;

    case VD_ACTION_SCHEDULE_DESTROY:
      arm_standby_destroy_timer_locked(tr->delay_seconds);
      return false;

    case VD_ACTION_DESTROY_NOW:
      cancel_pending_destroy_locked();
      if (vd_helper_pid > 0) {
        terminate_helper_process(vd_helper_pid, current_id);
        vd_helper_pid = 0;
        atomic_store_explicit(&vd_display_id, 0, memory_order_release);
        atomic_store_explicit(&vd_edr_headroom, 1.0, memory_order_release);
        vd_last_params.valid = false;
        macos_invalidate_sck_ready_content();
      }
      return take_cg_reconfig_callback_unregister_locked();

    case VD_ACTION_CLEANUP_DEAD_HELPER:
      cancel_pending_destroy_locked();
      clear_dead_helper_state_locked();
      return take_cg_reconfig_callback_unregister_locked();
  }
  return false;
}

static bool is_warm_display_healthy_locked(uint32_t displayID, bool *out_mode_drifted) {
  if (out_mode_drifted) {
    *out_mode_drifted = false;
  }
  if (vd_helper_pid <= 0 || displayID == 0 || !vd_last_params.valid) {
    return false;
  }

  // Verify vd_helper process is still alive (non-blocking).
  int status = 0;
  pid_t waited = waitpid(vd_helper_pid, &status, WNOHANG);
  if (waited != 0) {
    NSLog(@"[Mizar] Warm virtual display %u helper (pid=%d) already exited; will recreate",
          displayID, vd_helper_pid);
    clear_dead_helper_state_locked();
    vd_lifecycle_step(&vd_lifecycle, VD_EVENT_HELPER_EXITED, NULL);
    sync_lifecycle_state_atomic_locked();
    return false;
  }

  // Verify WindowServer still lists the display as online and active (e.g. survived sleep/wake).
  if (!CGDisplayIsOnline(displayID)) {
    NSLog(@"[Mizar] Warm virtual display %u is offline; will recreate", displayID);
    return false;
  }
  CGDirectDisplayID activeDisplays[32];
  uint32_t displayCount = 0;
  BOOL found = NO;
  if (CGGetActiveDisplayList(32, activeDisplays, &displayCount) == kCGErrorSuccess) {
    for (uint32_t i = 0; i < displayCount; i++) {
      if (activeDisplays[i] == displayID) {
        found = YES;
        break;
      }
    }
  }
  if (!found) {
    NSLog(@"[Mizar] Warm virtual display %u missing from CGGetActiveDisplayList; will recreate", displayID);
    return false;
  }

  CGDisplayModeRef mode = CGDisplayCopyDisplayMode(displayID);
  if (!mode) {
    // In long-lived headless/child processes (such as mizar-core), CoreGraphics can return NULL
    // for dynamically created CGVirtualDisplays even while vd_helper is alive and WindowServer
    // still lists the display in CGGetActiveDisplayList. Trust the live helper + active list.
    NSLog(@"[Mizar] Warm virtual display %u has NULL CGDisplayCopyDisplayMode in child process; trusting live vd_helper (pid=%d) + active display list",
          displayID, vd_helper_pid);
    return true;
  }
  const size_t logicalW = CGDisplayModeGetWidth(mode);
  const size_t logicalH = CGDisplayModeGetHeight(mode);
  const size_t pixelW = CGDisplayModeGetPixelWidth(mode);
  const size_t pixelH = CGDisplayModeGetPixelHeight(mode);
  CFRelease(mode);

  if (logicalW != (size_t)vd_last_params.logical_width ||
      logicalH != (size_t)vd_last_params.logical_height ||
      pixelW != (size_t)vd_last_params.backing_width ||
      pixelH != (size_t)vd_last_params.backing_height) {
    NSLog(@"[Mizar] Warm virtual display %u mode drifted (%zux%zu / %zux%zu); will reshape in-place",
          displayID, logicalW, logicalH, pixelW, pixelH);
    if (out_mode_drifted) {
      *out_mode_drifted = true;
    }
  }

  return true;
}

static bool params_match_locked(int stream_width, int stream_height, int fps,
                                int logical_width, int logical_height,
                                int backing_width, int backing_height,
                                uint32_t product_id, bool enable_hdr) {
  return vd_last_params.valid &&
         vd_last_params.stream_width == stream_width &&
         vd_last_params.stream_height == stream_height &&
         vd_last_params.fps == fps &&
         vd_last_params.logical_width == logical_width &&
         vd_last_params.logical_height == logical_height &&
         vd_last_params.backing_width == backing_width &&
         vd_last_params.backing_height == backing_height &&
         vd_last_params.product_id == product_id &&
         vd_last_params.enable_hdr == enable_hdr;
}

static bool write_all(int fd, const char *data, size_t len) {
  size_t written = 0;
  while (written < len) {
    ssize_t n = write(fd, data + written, len - written);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return false;
    }
    if (n == 0) {
      return false;
    }
    written += (size_t)n;
  }
  return true;
}

static ssize_t read_line_with_timeout(int fd, char *buf, size_t buf_size, int timeout_ms) {
  if (fd < 0 || !buf || buf_size < 2) {
    return -1;
  }

  struct timespec start_ts;
  clock_gettime(CLOCK_MONOTONIC, &start_ts);
  const int64_t deadline_ms =
    (int64_t)start_ts.tv_sec * 1000LL + (int64_t)start_ts.tv_nsec / 1000000LL + (int64_t)timeout_ms;

  size_t pos = 0;
  while (pos + 1 < buf_size) {
    struct timespec now_ts;
    clock_gettime(CLOCK_MONOTONIC, &now_ts);
    const int64_t now_ms =
      (int64_t)now_ts.tv_sec * 1000LL + (int64_t)now_ts.tv_nsec / 1000000LL;
    const int64_t rem_ms = deadline_ms - now_ms;
    if (rem_ms <= 0) {
      break;
    }

    struct pollfd pfd;
    pfd.fd = fd;
    pfd.events = POLLIN;
    pfd.revents = 0;
    const int wait_ms = rem_ms > INT_MAX ? INT_MAX : (int)rem_ms;
    int pr = poll(&pfd, 1, wait_ms);
    if (pr < 0) {
      if (errno == EINTR) {
        continue;
      }
      return -1;
    }
    if (pr == 0) {
      break;
    }
    if (pfd.revents & (POLLIN | POLLHUP)) {
      char ch = 0;
      ssize_t r = read(fd, &ch, 1);
      if (r < 0) {
        if (errno == EINTR) {
          continue;
        }
        return -1;
      }
      if (r == 0) {
        break;
      }
      if (ch == '\n') {
        buf[pos] = '\0';
        return (ssize_t)pos;
      }
      if (ch != '\r') {
        buf[pos++] = ch;
      }
    } else if (pfd.revents & (POLLERR | POLLNVAL)) {
      return -1;
    }
  }
  buf[pos] = '\0';
  return pos > 0 ? (ssize_t)pos : 0;
}

// Get the path to the vd_helper binary (same directory as mizar-core)
static NSString *helperPath(void) {
  NSString *mainExe = [[NSBundle mainBundle] executablePath];
  if (!mainExe) {
    // Fallback: use /proc/self or _NSGetExecutablePath
    char buf[4096];
    uint32_t size = sizeof(buf);
    if (_NSGetExecutablePath(buf, &size) == 0) {
      mainExe = [[NSString stringWithUTF8String:buf] stringByResolvingSymlinksInPath];
    }
  }
  if (!mainExe) return nil;
  NSString *dir = [mainExe stringByDeletingLastPathComponent];
  return [dir stringByAppendingPathComponent:@"vd_helper"];
}

static NSString *virtual_display_config_dir(void) {
  const char *config_dir = getenv("MIZAR_CONFIG_DIR");
  if (config_dir && config_dir[0] != '\0') {
    return [NSString stringWithUTF8String:config_dir];
  }
  const char *home = getenv("HOME");
  if (!home || home[0] == '\0') {
    return nil;
  }
  return [[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"Library/Application Support/Mizar"];
}

bool virtual_display_resolve_config_dir(char *out_buf, size_t out_buf_size) {
  if (!out_buf || out_buf_size == 0) {
    return false;
  }
  @autoreleasepool {
    NSString *dir = virtual_display_config_dir();
    if (!dir || dir.length == 0) {
      out_buf[0] = '\0';
      return false;
    }
    const char *utf8 = [dir UTF8String];
    if (!utf8 || utf8[0] == '\0') {
      out_buf[0] = '\0';
      return false;
    }
    int written = snprintf(out_buf, out_buf_size, "%s", utf8);
    return written > 0 && (size_t)written < out_buf_size;
  }
}

static NSString *virtual_display_pid_file_path(void) {
  NSString *dir = virtual_display_config_dir();
  return dir ? [dir stringByAppendingPathComponent:@".vd_helper.pid"] : nil;
}

static void write_vd_helper_pid_file(pid_t pid) {
  if (pid <= 1) {
    return;
  }
  NSString *path = virtual_display_pid_file_path();
  if (!path) {
    return;
  }
  NSString *dir = [path stringByDeletingLastPathComponent];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  unsigned long long start_sec = 0;
  struct proc_bsdinfo bsdinfo;
  if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdinfo, sizeof(bsdinfo)) > 0) {
    start_sec = (unsigned long long)bsdinfo.pbi_start_tvsec;
  }
  NSString *content = [NSString stringWithFormat:@"%d %llu\n", (int)pid, start_sec];
  [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void remove_vd_helper_pid_file(void) {
  NSString *path = virtual_display_pid_file_path();
  if (path) {
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
  }
}

// Clean up a stale orphaned vd_helper recorded in this instance's PID file (never scans UID-wide).
static void cleanup_stale_vd_helper_from_pid_file(void) {
  NSString *path = virtual_display_pid_file_path();
  if (!path) {
    return;
  }
  NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
  if (!content) {
    return;
  }

  long parsed_pid = 0;
  unsigned long long recorded_start_sec = 0;
  const int fields = sscanf(content.UTF8String ?: "", "%ld %llu", &parsed_pid, &recorded_start_sec);
  const pid_t p = (pid_t)parsed_pid;
  const pid_t my_pid = getpid();
  const uid_t my_uid = getuid();

  if (fields >= 1 && p > 1 && p != my_pid) {
    struct proc_bsdinfo bsdinfo;
    if (proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &bsdinfo, sizeof(bsdinfo)) > 0 &&
        bsdinfo.pbi_uid == my_uid &&
        (recorded_start_sec == 0 || (unsigned long long)bsdinfo.pbi_start_tvsec == recorded_start_sec)) {
      char proc_path[PROC_PIDPATHINFO_MAXSIZE];
      if (proc_pidpath(p, proc_path, sizeof(proc_path)) > 0) {
        const char *slash = strrchr(proc_path, '/');
        const char *base = slash ? (slash + 1) : proc_path;
        if (strcmp(base, "vd_helper") == 0) {
          NSLog(@"[Mizar] Found tracked stale vd_helper (pid=%d), terminating with SIGKILL", p);
          kill(p, SIGKILL);
        }
      }
    }
  }

  [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
}

// Terminate a helper process reliably with SIGTERM, stdin EOF, and SIGKILL fallback
static void terminate_helper_process(pid_t pid, uint32_t display_id) {
  if (pid <= 0) return;

  NSLog(@"[Mizar] Destroying virtual display %u (terminating vd_helper pid=%d)", display_id, pid);

  // Close stdin/stdout control pipes to signal EOF to vd_helper
  if (vd_ctrl_pipe_write != -1) {
    close(vd_ctrl_pipe_write);
    vd_ctrl_pipe_write = -1;
  }
  if (vd_ctrl_pipe_read != -1) {
    close(vd_ctrl_pipe_read);
    vd_ctrl_pipe_read = -1;
  }

  kill(pid, SIGTERM);

  int status;
  bool exited = false;
  for (int i = 0; i < 75; i++) {
    pid_t waited = waitpid(pid, &status, WNOHANG);
    if (waited == pid || (waited == -1 && errno == ECHILD)) {
      exited = true;
      break;
    }
    usleep(20000); // 20ms
  }

  if (!exited) {
    NSLog(@"[Mizar] vd_helper (pid=%d) did not terminate within 1.5s, sending SIGKILL", pid);
    kill(pid, SIGKILL);
    waitpid(pid, &status, 0);
  }

  NSLog(@"[Mizar] Destroyed virtual display %u (vd_helper pid=%d exited)", display_id, pid);
  remove_vd_helper_pid_file();
}

// Must be called with vd_mutex held.
static uint32_t virtual_display_create_locked(int stream_width, int stream_height, int fps,
                                              int logical_width, int logical_height,
                                              int backing_width, int backing_height,
                                              uint32_t product_id, bool enable_hdr) {
  // Destroy existing display first if active
  if (vd_helper_pid > 0) {
    terminate_helper_process(vd_helper_pid, atomic_load_explicit(&vd_display_id, memory_order_relaxed));
    vd_helper_pid = 0;
    atomic_store_explicit(&vd_display_id, 0, memory_order_release);
    atomic_store_explicit(&vd_edr_headroom, 1.0, memory_order_release);
    vd_last_params.valid = false;
  }

  // Clean up any stale orphaned vd_helper tracked by this instance's PID file
  cleanup_stale_vd_helper_from_pid_file();

  NSString *helper = helperPath();
  if (!helper) {
    NSLog(@"[Mizar] Could not determine vd_helper path");
    return 0;
  }

  if (![[NSFileManager defaultManager] isExecutableFileAtPath:helper]) {
    NSLog(@"[Mizar] vd_helper not found at: %@", helper);
    return 0;
  }

  NSLog(@"[Mizar] Spawning vd_helper: %@ stream=%dx%d logical=%dx%d backing=%dx%d fps=%d product=%u hdr=%s",
        helper, stream_width, stream_height, logical_width, logical_height,
        backing_width, backing_height, fps, product_id, enable_hdr ? "yes" : "no");

  // Pipe for reading displayID from child's stdout
  int outpipe[2];
  if (pipe(outpipe) != 0) {
    NSLog(@"[Mizar] pipe() for stdout failed: %s", strerror(errno));
    return 0;
  }

  // Pipe for monitoring parent lifecycle and sending resize commands via child's stdin
  int inpipe[2];
  if (pipe(inpipe) != 0) {
    NSLog(@"[Mizar] pipe() for stdin failed: %s", strerror(errno));
    close(outpipe[0]);
    close(outpipe[1]);
    return 0;
  }

  // Mark all pipe ends FD_CLOEXEC so unrelated child processes spawned by mizar-core can never
  // inherit vd_ctrl_pipe_write and keep vd_helper alive as an orphan if mizar-core exits.
  // posix_spawn_file_actions_adddup2 clears FD_CLOEXEC on vd_helper's STDIN/STDOUT fds.
  (void)fcntl(outpipe[0], F_SETFD, FD_CLOEXEC);
  (void)fcntl(outpipe[1], F_SETFD, FD_CLOEXEC);
  (void)fcntl(inpipe[0], F_SETFD, FD_CLOEXEC);
  (void)fcntl(inpipe[1], F_SETFD, FD_CLOEXEC);

  // Suppress SIGPIPE on parent's write end so a crashed vd_helper returns EPIPE instead of killing Mizar.
  if (fcntl(inpipe[1], F_SETNOSIGPIPE, 1) != 0) {
    NSLog(@"[Mizar] fcntl(F_SETNOSIGPIPE) failed: %s", strerror(errno));
  }

  ensure_cg_reconfig_callback_locked();
  const uint64_t before_reconfig_gen = begin_reconfig_op();
  macos_invalidate_sck_ready_content();

  // Build argv
  char streamWidthStr[16], streamHeightStr[16], fpsStr[16];
  char logicalWidthStr[16], logicalHeightStr[16], backingWidthStr[16], backingHeightStr[16], productIDStr[16];
  snprintf(streamWidthStr, sizeof(streamWidthStr), "%d", stream_width);
  snprintf(streamHeightStr, sizeof(streamHeightStr), "%d", stream_height);
  snprintf(fpsStr, sizeof(fpsStr), "%d", fps);
  snprintf(logicalWidthStr, sizeof(logicalWidthStr), "%d", logical_width);
  snprintf(logicalHeightStr, sizeof(logicalHeightStr), "%d", logical_height);
  snprintf(backingWidthStr, sizeof(backingWidthStr), "%d", backing_width);
  snprintf(backingHeightStr, sizeof(backingHeightStr), "%d", backing_height);
  snprintf(productIDStr, sizeof(productIDStr), "%u", product_id);
  const char *hdrStr = enable_hdr ? "1" : "0";

  const char *argv[] = {
    [helper fileSystemRepresentation],
    streamWidthStr,
    streamHeightStr,
    fpsStr,
    logicalWidthStr,
    logicalHeightStr,
    backingWidthStr,
    backingHeightStr,
    productIDStr,
    hdrStr,
    NULL
  };

  // Set up posix_spawn file actions
  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  // Child's stdout -> outpipe write end
  posix_spawn_file_actions_adddup2(&actions, outpipe[1], STDOUT_FILENO);
  posix_spawn_file_actions_addclose(&actions, outpipe[0]);
  posix_spawn_file_actions_addclose(&actions, outpipe[1]);
  // Child's stdin -> inpipe read end
  posix_spawn_file_actions_adddup2(&actions, inpipe[0], STDIN_FILENO);
  posix_spawn_file_actions_addclose(&actions, inpipe[0]);
  posix_spawn_file_actions_addclose(&actions, inpipe[1]);

  // 仅继承显式映射的管道和标准错误，避免辅助进程占住服务端口与实例锁。
  posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO);
  posix_spawnattr_t attributes;
  int err = posix_spawnattr_init(&attributes);
  pid_t pid;
  if (err == 0) {
    err = posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (err == 0) {
      err = posix_spawn(&pid, argv[0], &actions, &attributes, (char *const *)argv, environ);
    }
    posix_spawnattr_destroy(&attributes);
  }
  posix_spawn_file_actions_destroy(&actions);

  // Close child's ends in parent
  close(outpipe[1]);
  close(inpipe[0]);

  if (err != 0) {
    end_reconfig_op();
    NSLog(@"[Mizar] posix_spawn failed: %s", strerror(err));
    close(outpipe[0]);
    close(inpipe[1]);
    return 0;
  }

  vd_ctrl_pipe_write = inpipe[1];
  vd_ctrl_pipe_read = outpipe[0];
  write_vd_helper_pid_file(pid);
  NSLog(@"[Mizar] vd_helper spawned (pid=%d)", pid);

  // Read full displayID line from child's stdout (with 10s timeout via poll)
  char buf[160] = {0};
  ssize_t n = read_line_with_timeout(vd_ctrl_pipe_read, buf, sizeof(buf), 10000);
  if (n <= 0) {
    end_reconfig_op();
    NSLog(@"[Mizar] vd_helper produced no output, killing");
    terminate_helper_process(pid, 0);
    return 0;
  }

  char *endptr = NULL;
  uint32_t displayID = (uint32_t)strtoul(buf, &endptr, 10);
  if (displayID == 0) {
    end_reconfig_op();
    NSLog(@"[Mizar] vd_helper returned displayID=0, killing");
    terminate_helper_process(pid, 0);
    return 0;
  }

  double measuredEDR = 1.0;
  int actual_logical_width = logical_width;
  int actual_logical_height = logical_height;
  int actual_backing_width = backing_width;
  int actual_backing_height = backing_height;
  uint32_t actual_product_id = product_id;
  if (endptr && *endptr != '\0') {
    char *edrEnd = NULL;
    double parsedEDR = strtod(endptr, &edrEnd);
    if (edrEnd != endptr && isfinite(parsedEDR) && parsedEDR > 1.0) {
      measuredEDR = parsedEDR;
    }
    if (edrEnd && *edrEnd != '\0') {
      int lw = 0, lh = 0, bw = 0, bh = 0;
      unsigned int pidVal = 0;
      if (sscanf(edrEnd, "%d %d %d %d %u", &lw, &lh, &bw, &bh, &pidVal) == 5 &&
          lw > 0 && lh > 0 && bw > 0 && bh > 0 && pidVal != 0) {
        actual_logical_width = lw;
        actual_logical_height = lh;
        actual_backing_width = bw;
        actual_backing_height = bh;
        actual_product_id = pidVal;
      }
    }
  }

  if (actual_logical_width != logical_width || actual_logical_height != logical_height ||
      actual_backing_width != backing_width || actual_backing_height != backing_height) {
    NSLog(@"[Mizar] Virtual display %u fell back from requested logical=%dx%d backing=%dx%d to actual logical=%dx%d backing=%dx%d (product=0x%x)",
          displayID, logical_width, logical_height, backing_width, backing_height,
          actual_logical_width, actual_logical_height, actual_backing_width, actual_backing_height,
          actual_product_id);
  }

  vd_helper_pid = pid;
  atomic_store_explicit(&vd_display_id, displayID, memory_order_release);
  atomic_store_explicit(&vd_edr_headroom, measuredEDR, memory_order_release);
  vd_last_params = (vd_params_t){
    .valid = true,
    .stream_width = stream_width,
    .stream_height = stream_height,
    .fps = fps,
    .logical_width = actual_logical_width,
    .logical_height = actual_logical_height,
    .backing_width = actual_backing_width,
    .backing_height = actual_backing_height,
    .product_id = actual_product_id,
    .enable_hdr = enable_hdr,
  };

  NSLog(@"[Mizar] Virtual display %u created via vd_helper (pid=%d, edr_headroom=%.2fx)", displayID, pid, measuredEDR);

  // Wait for CoreGraphics in mizar-core to observe the new online display with non-empty
  // bounds matching the activated geometry before releasing capture callers.
  const vd_barrier_result_t barrier = wait_for_cg_reconfig_confirmation(
    displayID,
    actual_logical_width,
    actual_logical_height,
    actual_backing_width,
    actual_backing_height,
    before_reconfig_gen,
    true,
    2000
  );
  end_reconfig_op();
  NSLog(@"[Mizar] Virtual display %u create CG barrier: status=%s elapsed=%lldms polls=%d online=%s active=%s bounds=%dx%d",
        displayID,
        vd_barrier_status_name(barrier.status),
        (long long)barrier.elapsed_ms,
        barrier.polls,
        barrier.last_probe.is_online ? "yes" : "no",
        barrier.last_probe.in_active_list ? "yes" : "no",
        barrier.last_probe.bounds_width,
        barrier.last_probe.bounds_height);

  return displayID;
}

static void copy_resize_reason(char *out_buf, size_t out_size, const char *reason) {
  if (!out_buf || out_size == 0) {
    return;
  }
  snprintf(out_buf, out_size, "%s", (reason && reason[0] != '\0') ? reason : "unknown");
}

// Ask the live vd_helper to change geometry without destroying the display, so its CGDirectDisplayID
// and any running capture stream survive. Must be called with vd_mutex held. Returns 0 (and a reason)
// when the caller has to recreate the display instead.
static uint32_t virtual_display_resize_in_place_locked(int stream_width, int stream_height, int fps,
                                                       int logical_width, int logical_height,
                                                       int backing_width, int backing_height,
                                                       uint32_t product_id, bool enable_hdr,
                                                       char *out_reason, size_t reason_size) {
  if (vd_ctrl_pipe_write == -1 || vd_ctrl_pipe_read == -1) {
    copy_resize_reason(out_reason, reason_size, "no_ctrl_pipe");
    return 0;
  }

  const bool hidpi = (logical_width != stream_width || logical_height != stream_height) ||
                     (backing_width != logical_width || backing_height != logical_height);
  char cmd[128];
  int len = snprintf(cmd, sizeof(cmd), "RESIZE %d %d %d %d %d %d %d\n",
                     logical_width, logical_height, backing_width, backing_height,
                     fps, hidpi ? 1 : 0, enable_hdr ? 1 : 0);
  if (len <= 0 || (size_t)len >= sizeof(cmd)) {
    copy_resize_reason(out_reason, reason_size, "cmd_format_failed");
    return 0;
  }

  ensure_cg_reconfig_callback_locked();
  const bool same_logical_size = vd_last_params.valid &&
                                 vd_last_params.logical_width == logical_width &&
                                 vd_last_params.logical_height == logical_height;
  const uint64_t before_reconfig_gen = begin_reconfig_op();
  macos_invalidate_sck_ready_content();

  if (!write_all(vd_ctrl_pipe_write, cmd, (size_t)len)) {
    end_reconfig_op();
    copy_resize_reason(out_reason, reason_size, "pipe_write_failed");
    return 0;
  }

  // Normally ~1s. A busy WindowServer can take several seconds, and recreating would be slower still.
  char resp[128] = {0};
  if (read_line_with_timeout(vd_ctrl_pipe_read, resp, sizeof(resp), 5000) <= 0) {
    end_reconfig_op();
    copy_resize_reason(out_reason, reason_size, "pipe_read_timeout");
    return 0;
  }
  if (strncmp(resp, "OK ", 3) != 0) {
    end_reconfig_op();
    resp[strcspn(resp, "\r\n")] = '\0';
    copy_resize_reason(out_reason, reason_size, strncmp(resp, "ERR ", 4) == 0 ? resp + 4 : "helper_err");
    return 0;
  }
  const uint32_t displayID = (uint32_t)strtoul(resp + 3, NULL, 10);
  if (displayID == 0) {
    end_reconfig_op();
    copy_resize_reason(out_reason, reason_size, "invalid_ok_id");
    return 0;
  }

  atomic_store_explicit(&vd_display_id, displayID, memory_order_release);
  // product_id is the identity this geometry would get on a fresh create. The live display keeps
  // the one it was created with; only the request is tracked here so warm reuse can match it.
  vd_last_params = (vd_params_t){
    .valid = true,
    .stream_width = stream_width,
    .stream_height = stream_height,
    .fps = fps,
    .logical_width = logical_width,
    .logical_height = logical_height,
    .backing_width = backing_width,
    .backing_height = backing_height,
    .product_id = product_id,
    .enable_hdr = enable_hdr,
  };

  // Explicit CoreGraphics reconfiguration confirmation barrier: wait until WindowServer
  // finishes the in-place mode transition in mizar-core's CG client view with online display
  // and non-empty bounds matching the requested logical geometry before resuming ScreenCaptureKit.
  const vd_barrier_result_t barrier = wait_for_cg_reconfig_confirmation(
    displayID,
    logical_width,
    logical_height,
    backing_width,
    backing_height,
    before_reconfig_gen,
    same_logical_size,
    1500
  );
  end_reconfig_op();

  NSLog(@"[Mizar] Resized virtual display %u in-place to logical=%dx%d backing=%dx%d@%d (CG barrier: %s in %lldms, bounds=%dx%d)",
        displayID, logical_width, logical_height, backing_width, backing_height, fps,
        vd_barrier_status_name(barrier.status),
        (long long)barrier.elapsed_ms,
        barrier.last_probe.bounds_width,
        barrier.last_probe.bounds_height);
  return displayID;
}

uint32_t virtual_display_create_ex2(int stream_width, int stream_height, int fps,
                                    int logical_width, int logical_height,
                                    int backing_width, int backing_height,
                                    uint32_t product_id, bool enable_hdr,
                                    bool *out_reused,
                                    bool *out_reshaped) {
  if (out_reused) {
    *out_reused = false;
  }
  if (out_reshaped) {
    *out_reshaped = false;
  }

  pthread_mutex_lock(&vd_mutex);
  cancel_pending_destroy_locked();

  const uint32_t existingID = atomic_load_explicit(&vd_display_id, memory_order_acquire);
  bool mode_drifted = false;
  if (is_warm_display_healthy_locked(existingID, &mode_drifted)) {
    uint32_t warmID = 0;
    bool reshaped = false;
    if (!mode_drifted && params_match_locked(stream_width, stream_height, fps,
                                             logical_width, logical_height,
                                             backing_width, backing_height,
                                             product_id, enable_hdr)) {
      warmID = existingID;
    } else {
      // Reconnecting to warm/anchored display with another geometry (or after mode drift):
      // reshape in-place instead of cold destroy/recreate.
      char reason[128] = {0};
      warmID = virtual_display_resize_in_place_locked(stream_width, stream_height, fps,
                                                      logical_width, logical_height,
                                                      backing_width, backing_height,
                                                      product_id, enable_hdr,
                                                      reason, sizeof(reason));
      if (warmID != 0) {
        reshaped = true;
      } else {
        NSLog(@"[Mizar] Warm virtual display %u could not be resized in-place (%s); recreating", existingID, reason);
      }
    }
    if (warmID != 0) {
      const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_DISPLAY_ACTIVATED, NULL);
      (void)apply_lifecycle_transition_locked(&tr, probe_has_physical_display_locked(),
                                              reshaped ? "anchor_reshape" : "anchor_reuse");
      NSLog(@"[Mizar] Reusing warm virtual display %u (%dx%d@%dHz, hdr=%s, reshaped=%s)",
            warmID, stream_width, stream_height, fps, enable_hdr ? "yes" : "no",
            reshaped ? "yes" : "no");
      if (out_reused) {
        *out_reused = true;
      }
      if (out_reshaped) {
        *out_reshaped = reshaped;
      }
      pthread_mutex_unlock(&vd_mutex);
      return warmID;
    }
  }

  uint32_t displayID = virtual_display_create_locked(stream_width, stream_height, fps,
                                                     logical_width, logical_height,
                                                     backing_width, backing_height,
                                                     product_id, enable_hdr);
  if (displayID != 0) {
    const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_DISPLAY_ACTIVATED, NULL);
    (void)apply_lifecycle_transition_locked(&tr, probe_has_physical_display_locked(), "create");
  }
  pthread_mutex_unlock(&vd_mutex);
  return displayID;
}

uint32_t virtual_display_create_ex(int stream_width, int stream_height, int fps,
                                   int logical_width, int logical_height,
                                   int backing_width, int backing_height,
                                   uint32_t product_id, bool enable_hdr,
                                   bool *out_reused) {
  return virtual_display_create_ex2(stream_width, stream_height, fps,
                                    logical_width, logical_height,
                                    backing_width, backing_height,
                                    product_id, enable_hdr,
                                    out_reused, NULL);
}

uint32_t virtual_display_create(int stream_width, int stream_height, int fps,
                                int logical_width, int logical_height,
                                int backing_width, int backing_height,
                                uint32_t product_id, bool enable_hdr) {
  return virtual_display_create_ex(stream_width, stream_height, fps,
                                   logical_width, logical_height,
                                   backing_width, backing_height,
                                   product_id, enable_hdr, NULL);
}

uint32_t virtual_display_resize_ex(int stream_width, int stream_height, int fps,
                                   int logical_width, int logical_height,
                                   int backing_width, int backing_height,
                                   uint32_t product_id, bool enable_hdr,
                                   bool *out_recreated,
                                   char *out_fallback_reason,
                                   size_t fallback_reason_size) {
  if (out_recreated) {
    *out_recreated = false;
  }
  if (out_fallback_reason && fallback_reason_size > 0) {
    out_fallback_reason[0] = '\0';
  }

  pthread_mutex_lock(&vd_mutex);
  cancel_pending_destroy_locked();
  // Never spawn a fresh virtual display if the active display was already destroyed (e.g. concurrent disconnect).
  if (vd_helper_pid <= 0) {
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  const uint32_t resizedID = virtual_display_resize_in_place_locked(stream_width, stream_height, fps,
                                                                    logical_width, logical_height,
                                                                    backing_width, backing_height,
                                                                    product_id, enable_hdr,
                                                                    out_fallback_reason, fallback_reason_size);
  if (resizedID != 0) {
    const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_DISPLAY_ACTIVATED, NULL);
    (void)apply_lifecycle_transition_locked(&tr, probe_has_physical_display_locked(), "resize_in_place");
    pthread_mutex_unlock(&vd_mutex);
    return resizedID;
  }

  // Fallback: recreate virtual display while still holding vd_mutex so destroy() cannot interleave.
  const vd_params_t prev_params = vd_last_params;
  if (out_recreated) {
    *out_recreated = true;
  }
  uint32_t newID = virtual_display_create_locked(stream_width, stream_height, fps,
                                                 logical_width, logical_height,
                                                 backing_width, backing_height,
                                                 product_id, enable_hdr);
  if (newID == 0 && prev_params.valid) {
    NSLog(@"[Mizar] Virtual display resize recreate failed; restoring previous %dx%d@%d",
          prev_params.stream_width, prev_params.stream_height, prev_params.fps);
    (void)virtual_display_create_locked(prev_params.stream_width, prev_params.stream_height, prev_params.fps,
                                        prev_params.logical_width, prev_params.logical_height,
                                        prev_params.backing_width, prev_params.backing_height,
                                        prev_params.product_id, prev_params.enable_hdr);
  }
  bool unregister_cg = false;
  if (vd_helper_pid > 0 && atomic_load_explicit(&vd_display_id, memory_order_acquire) != 0) {
    const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_DISPLAY_ACTIVATED, NULL);
    unregister_cg = apply_lifecycle_transition_locked(&tr, probe_has_physical_display_locked(), "resize_recreated");
  } else {
    const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_HELPER_EXITED, NULL);
    unregister_cg = apply_lifecycle_transition_locked(&tr, false, "resize_failed");
  }
  pthread_mutex_unlock(&vd_mutex);
  unregister_cg_reconfig_callback_unlocked(unregister_cg);
  return newID;
}

uint32_t virtual_display_resize(int stream_width, int stream_height, int fps,
                                int logical_width, int logical_height,
                                int backing_width, int backing_height,
                                uint32_t product_id, bool enable_hdr) {
  return virtual_display_resize_ex(stream_width, stream_height, fps,
                                   logical_width, logical_height,
                                   backing_width, backing_height,
                                   product_id, enable_hdr, NULL, NULL, 0);
}

static void arm_standby_destroy_timer_locked(int delay_seconds) {
  cancel_pending_destroy_locked();
  if (vd_helper_pid <= 0 || delay_seconds <= 0) {
    return;
  }

  const uint64_t expected_gen = vd_destroy_gen;
  const uint32_t current_id = atomic_load_explicit(&vd_display_id, memory_order_relaxed);
  NSLog(@"[Mizar] Keeping virtual display %u in warm standby for %ds", current_id, delay_seconds);

  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, get_lifecycle_queue());
  if (timer) {
    dispatch_source_set_timer(
      timer,
      dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay_seconds * (int64_t)NSEC_PER_SEC),
      DISPATCH_TIME_FOREVER,
      (uint64_t)(delay_seconds >= 10 ? NSEC_PER_SEC : (NSEC_PER_SEC / 4))
    );
    dispatch_source_set_event_handler(timer, ^{
      bool unregister_cg = false;
      pthread_mutex_lock(&vd_mutex);
      if (vd_destroy_gen == expected_gen) {
        if (vd_destroy_timer) {
          dispatch_source_cancel(vd_destroy_timer);
          vd_destroy_timer = nil;
        }
        if (vd_helper_pid > 0) {
          const bool has_physical = probe_has_physical_display_locked();
          const vd_lifecycle_env_t env = {
            .virtual_display_enabled = vd_lifecycle.virtual_display_enabled,
            .has_physical_display = has_physical,
            .warm_standby_seconds = vd_lifecycle.warm_standby_seconds,
            .physical_attach_grace_seconds = vd_lifecycle.physical_attach_grace_seconds,
          };
          const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_STANDBY_TIMEOUT, &env);
          unregister_cg = apply_lifecycle_transition_locked(&tr, has_physical, "standby_timeout");
        }
      }
      pthread_mutex_unlock(&vd_mutex);
      unregister_cg_reconfig_callback_unlocked(unregister_cg);
    });
    vd_destroy_timer = timer;
    dispatch_resume(timer);
  }
}

static void handle_topology_change_async(void) {
  bool unregister_cg = false;
  pthread_mutex_lock(&vd_mutex);
  if (vd_helper_pid > 0 &&
      (vd_lifecycle.state == VD_STATE_HEADLESS_ANCHOR || vd_lifecycle.state == VD_STATE_WARM_STANDBY)) {
    const bool has_physical = probe_has_physical_display_locked();
    const vd_lifecycle_env_t env = {
      .virtual_display_enabled = vd_lifecycle.virtual_display_enabled,
      .has_physical_display = has_physical,
      .warm_standby_seconds = vd_lifecycle.warm_standby_seconds,
      .physical_attach_grace_seconds = vd_lifecycle.physical_attach_grace_seconds,
    };
    const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_TOPOLOGY_CHANGED, &env);
    unregister_cg = apply_lifecycle_transition_locked(&tr, has_physical, "topology_changed");
  }
  pthread_mutex_unlock(&vd_mutex);
  unregister_cg_reconfig_callback_unlocked(unregister_cg);
}

void virtual_display_destroy(void) {
  bool unregister_cg = false;
  pthread_mutex_lock(&vd_mutex);
  const bool has_physical = (vd_helper_pid > 0) ? probe_has_physical_display_locked() : false;
  const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_EXPLICIT_DESTROY, NULL);
  unregister_cg = apply_lifecycle_transition_locked(&tr, has_physical, "explicit_destroy");
  // Defensive cleanup if helper was alive while state was already inactive.
  if (vd_helper_pid > 0) {
    terminate_helper_process(vd_helper_pid, atomic_load_explicit(&vd_display_id, memory_order_relaxed));
    vd_helper_pid = 0;
    atomic_store_explicit(&vd_display_id, 0, memory_order_release);
    atomic_store_explicit(&vd_edr_headroom, 1.0, memory_order_release);
    vd_last_params.valid = false;
    macos_invalidate_sck_ready_content();
    unregister_cg = take_cg_reconfig_callback_unregister_locked() || unregister_cg;
  }
  pthread_mutex_unlock(&vd_mutex);
  unregister_cg_reconfig_callback_unlocked(unregister_cg);
}

void virtual_display_set_policy(bool virtual_display_enabled) {
  bool unregister_cg = false;
  pthread_mutex_lock(&vd_mutex);
  const bool has_physical = (vd_helper_pid > 0) ? probe_has_physical_display_locked() : false;
  const vd_lifecycle_env_t env = {
    .virtual_display_enabled = virtual_display_enabled,
    .has_physical_display = has_physical,
    .warm_standby_seconds = vd_lifecycle.warm_standby_seconds,
    .physical_attach_grace_seconds = vd_lifecycle.physical_attach_grace_seconds,
  };
  const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_POLICY_CHANGED, &env);
  unregister_cg = apply_lifecycle_transition_locked(&tr, has_physical, "policy_changed");
  pthread_mutex_unlock(&vd_mutex);
  unregister_cg_reconfig_callback_unlocked(unregister_cg);
}

void virtual_display_on_streaming_started(void) {
  pthread_mutex_lock(&vd_mutex);
  const bool has_physical = (vd_helper_pid > 0) ? probe_has_physical_display_locked() : false;
  const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_STREAMING_STARTED, NULL);
  (void)apply_lifecycle_transition_locked(&tr, has_physical, "streaming_started");
  pthread_mutex_unlock(&vd_mutex);
}

void virtual_display_on_streaming_stopped(bool virtual_display_enabled, int warm_standby_seconds) {
  bool unregister_cg = false;
  pthread_mutex_lock(&vd_mutex);
  if (vd_helper_pid <= 0) {
    vd_lifecycle.virtual_display_enabled = virtual_display_enabled;
    if (warm_standby_seconds >= 0) {
      vd_lifecycle.warm_standby_seconds = warm_standby_seconds;
    }
    cancel_pending_destroy_locked();
    pthread_mutex_unlock(&vd_mutex);
    return;
  }

  const bool has_physical = probe_has_physical_display_locked();
  const vd_lifecycle_env_t env = {
    .virtual_display_enabled = virtual_display_enabled,
    .has_physical_display = has_physical,
    .warm_standby_seconds = warm_standby_seconds,
    .physical_attach_grace_seconds = vd_lifecycle.physical_attach_grace_seconds,
  };
  const vd_lifecycle_transition_t tr = vd_lifecycle_step(&vd_lifecycle, VD_EVENT_STREAMING_STOPPED, &env);
  unregister_cg = apply_lifecycle_transition_locked(&tr, has_physical, "streaming_stopped");
  pthread_mutex_unlock(&vd_mutex);
  unregister_cg_reconfig_callback_unlocked(unregister_cg);
}

void virtual_display_schedule_destroy(int delay_seconds) {
  if (delay_seconds <= 0) {
    virtual_display_destroy();
    return;
  }

  pthread_mutex_lock(&vd_mutex);
  const bool enabled = vd_lifecycle.virtual_display_enabled;
  pthread_mutex_unlock(&vd_mutex);
  virtual_display_on_streaming_stopped(enabled, delay_seconds);
}

void virtual_display_cancel_destroy(void) {
  virtual_display_on_streaming_started();
}

vd_lifecycle_state_t virtual_display_get_lifecycle_state(void) {
  return (vd_lifecycle_state_t)atomic_load_explicit(&vd_lifecycle_state_atomic, memory_order_acquire);
}

bool virtual_display_is_reconfiguring(void) {
  const int64_t now_ms = monotonic_now_ms();
  pthread_mutex_lock(&vd_reconfig_mutex);
  const bool op_active = vd_active_reconfig_ops > 0;
  const bool cg_active = vd_reconfig_in_progress &&
                         vd_reconfig_begin_ms > 0 &&
                         (now_ms - vd_reconfig_begin_ms) < MIZAR_VD_BARRIER_STALE_BEGIN_MS;
  pthread_mutex_unlock(&vd_reconfig_mutex);
  return op_active || cg_active;
}

bool virtual_display_wait_for_barrier(uint32_t display_id, int timeout_ms) {
  if (display_id == 0) {
    return false;
  }
  const int64_t start_ms = monotonic_now_ms();
  const int bounded_timeout_ms = timeout_ms > 0 ? timeout_ms : 0;
  const int64_t deadline_ms = start_ms + bounded_timeout_ms;

  // 1. Wait for any active vd_helper create/resize operation to finish first.
  pthread_mutex_lock(&vd_reconfig_mutex);
  while (vd_active_reconfig_ops > 0) {
    const int64_t now_ms = monotonic_now_ms();
    if (now_ms >= deadline_ms) {
      pthread_mutex_unlock(&vd_reconfig_mutex);
      return false;
    }
    const int64_t rem_ms = deadline_ms - now_ms;
    const int64_t step_ms = rem_ms < 50 ? rem_ms : 50;
    struct timespec rel_ts;
    rel_ts.tv_sec = (time_t)(step_ms / 1000);
    rel_ts.tv_nsec = (long)(step_ms % 1000) * 1000000L;
    pthread_cond_timedwait_relative_np(&vd_reconfig_cond, &vd_reconfig_mutex, &rel_ts);
  }
  pthread_mutex_unlock(&vd_reconfig_mutex);

  // 2. Confirm CoreGraphics reports display_id online with non-empty bounds matching actual mode.
  int expect_log_w = 0, expect_log_h = 0, expect_back_w = 0, expect_back_h = 0;
  if (display_id == atomic_load_explicit(&vd_display_id, memory_order_acquire)) {
    (void)virtual_display_get_actual_mode(&expect_log_w, &expect_log_h, &expect_back_w, &expect_back_h);
  }
  const int64_t elapsed_ms = monotonic_now_ms() - start_ms;
  const int remaining_ms = bounded_timeout_ms > elapsed_ms ? (int)(bounded_timeout_ms - elapsed_ms) : 0;
  const vd_barrier_result_t res = wait_for_cg_reconfig_confirmation(
    display_id,
    expect_log_w,
    expect_log_h,
    expect_back_w,
    expect_back_h,
    0,
    false,
    remaining_ms
  );
  return vd_barrier_status_is_confirmed(res.status);
}

uint32_t virtual_display_get_id(void) {
  return atomic_load_explicit(&vd_display_id, memory_order_acquire);
}

double virtual_display_get_edr_headroom(void) {
  return atomic_load_explicit(&vd_edr_headroom, memory_order_acquire);
}

bool virtual_display_get_actual_mode(int *out_logical_width, int *out_logical_height,
                                     int *out_backing_width, int *out_backing_height) {
  pthread_mutex_lock(&vd_mutex);
  const bool active = (vd_helper_pid > 0 && vd_last_params.valid &&
                       atomic_load_explicit(&vd_display_id, memory_order_acquire) != 0);
  if (active) {
    if (out_logical_width) *out_logical_width = vd_last_params.logical_width;
    if (out_logical_height) *out_logical_height = vd_last_params.logical_height;
    if (out_backing_width) *out_backing_width = vd_last_params.backing_width;
    if (out_backing_height) *out_backing_height = vd_last_params.backing_height;
  }
  pthread_mutex_unlock(&vd_mutex);
  return active;
}
