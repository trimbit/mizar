#include "host_metrics.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <string_view>

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <sys/sysctl.h>

namespace platf {
  namespace {
    // Driver counters are optional. Missing keys must not read as an idle GPU.
    std::optional<double> gpu_usage() {
      auto device = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
      if (!device) {
        return std::nullopt;
      }
      auto stats = IORegistryEntryCreateCFProperty(device, CFSTR("PerformanceStatistics"), kCFAllocatorDefault, 0);
      IOObjectRelease(device);
      if (!stats) {
        return std::nullopt;
      }
      std::optional<double> result;
      if (CFGetTypeID(stats) == CFDictionaryGetTypeID()) {
        const auto value = CFDictionaryGetValue(static_cast<CFDictionaryRef>(stats), CFSTR("Device Utilization %"));
        double percent;
        if (value && CFGetTypeID(value) == CFNumberGetTypeID() &&
            CFNumberGetValue(static_cast<CFNumberRef>(value), kCFNumberDoubleType, &percent) &&
            percent >= 0 && percent <= 100) {
          result = percent;
        }
      }
      CFRelease(stats);
      return result;
    }
  }  // namespace

  host_metrics_t sample_host_metrics() {
    host_metrics_t result;
    result.sampled_at_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now().time_since_epoch()
    ).count();
    auto host = mach_host_self();
    host_cpu_load_info_data_t cpu {};
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, reinterpret_cast<host_info_t>(&cpu), &count) == KERN_SUCCESS) {
      result.cpu_busy = static_cast<std::uint64_t>(cpu.cpu_ticks[CPU_STATE_USER]) +
                        cpu.cpu_ticks[CPU_STATE_SYSTEM] + cpu.cpu_ticks[CPU_STATE_NICE];
      result.cpu_idle = cpu.cpu_ticks[CPU_STATE_IDLE];
    }
    vm_statistics64_data_t vm {};
    count = HOST_VM_INFO64_COUNT;
    size_t size = sizeof(result.memory_bytes);
    if (host_statistics64(host, HOST_VM_INFO64, reinterpret_cast<host_info64_t>(&vm), &count) == KERN_SUCCESS &&
        sysctlbyname("hw.memsize", &result.memory_bytes, &size, nullptr, 0) == 0) {
      // App memory (non-purgeable internal pages), wired and compressed memory.
      auto app = vm.internal_page_count - std::min(vm.internal_page_count, vm.purgeable_count);
      result.used_bytes = (static_cast<std::uint64_t>(app) + vm.wire_count + vm.compressor_page_count) * vm_page_size;
    }
    mach_port_deallocate(mach_task_self(), host);
    result.gpu_percent = gpu_usage();

    // Count physical Wi-Fi/Ethernet traffic once, excluding VPNs, bridges and loopback.
    if (auto *interfaces = if_nameindex()) {
      for (auto *entry = interfaces; entry->if_index; ++entry) {
        if (!std::string_view(entry->if_name).starts_with("en")) {
          continue;
        }
        int mib[] {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, static_cast<int>(entry->if_index), IFDATA_GENERAL};
        ifmibdata info {};
        size = sizeof(info);
        if (sysctl(mib, 6, &info, &size, nullptr, 0) == 0 && (info.ifmd_flags & IFF_UP)) {
          result.interfaces[entry->if_index] = {info.ifmd_data.ifi_obytes, info.ifmd_data.ifi_ibytes};
        }
      }
      if_freenameindex(interfaces);
    }
    return result;
  }
}  // namespace platf
