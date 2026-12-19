/**
 * @file src/platform/macos/capture_guard.mm
 * @brief Definitions for serializing macOS capture backend callbacks with the capture thread.
 */
// local includes
#include "src/platform/macos/capture_guard.h"
#include "src/utility.h"

namespace platf {
  capture_cb_guard_t::capture_cb_guard_t(const push_cb_t &push_cb, const pull_cb_t &pull_cb):
      push_cb {push_cb},
      pull_cb {pull_cb} {
  }

  bool capture_cb_guard_t::pull(std::shared_ptr<img_t> &img_out) {
    std::lock_guard<std::mutex> lock {cb_mutex};
    if (detached) {
      return false;
    }
    in_flight.fetch_add(1, std::memory_order_acq_rel);
    auto dec = util::fail_guard([this]() {
      in_flight.fetch_sub(1, std::memory_order_acq_rel);
    });
    return pull_cb(img_out);
  }

  bool capture_cb_guard_t::push(std::shared_ptr<img_t> &&img, bool frame_captured) {
    std::lock_guard<std::mutex> lock {cb_mutex};
    if (detached) {
      return false;
    }
    in_flight.fetch_add(1, std::memory_order_acq_rel);
    auto dec = util::fail_guard([this]() {
      in_flight.fetch_sub(1, std::memory_order_acq_rel);
    });
    return push_cb(std::move(img), frame_captured);
  }

  void capture_cb_guard_t::detach() {
    // Acquiring cb_mutex waits for any active callback to complete and finish decrementing
    // in_flight; once detached is set, no future pull()/push() can invoke bound callbacks.
    std::lock_guard<std::mutex> lock {cb_mutex};
    detached = true;
  }

  int capture_cb_guard_t::in_flight_count() const {
    return in_flight.load(std::memory_order_acquire);
  }
}  // namespace platf

@implementation SunshineCaptureCallbackGuard

- (instancetype)initWithPushCallback:(const platf::capture_cb_guard_t::push_cb_t &)push_cb
                        pullCallback:(const platf::capture_cb_guard_t::pull_cb_t &)pull_cb {
  self = [super init];
  if (self != nil) {
    cb_guard = new platf::capture_cb_guard_t(push_cb, pull_cb);
  }
  return self;
}

- (void)dealloc {
  delete cb_guard;
  cb_guard = nullptr;

  [super dealloc];
}

- (BOOL)pullImage:(std::shared_ptr<platf::img_t> *)img_out {
  if (cb_guard == nullptr || img_out == nullptr) {
    return NO;
  }
  return cb_guard->pull(*img_out) ? YES : NO;
}

- (BOOL)pushImage:(std::shared_ptr<platf::img_t> *)img captured:(BOOL)frame_captured {
  if (cb_guard == nullptr || img == nullptr) {
    return NO;
  }
  return cb_guard->push(std::move(*img), frame_captured == YES) ? YES : NO;
}

- (void)detach {
  if (cb_guard != nullptr) {
    cb_guard->detach();
  }
}

@end
