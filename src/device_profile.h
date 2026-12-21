#pragma once

#include <algorithm>
#include <optional>

namespace devices {
  struct input_access_t {
    bool keyboard = true;
    bool mouse = true;
    bool controller = true;
  };

  // A device can restrict the host policy, never enable globally disabled input.
  struct profile_t {
    input_access_t input;
    bool clipboard = true;
    bool files = true;
    int width = 0;
    int height = 0;
    int fps = 0;
    int max_kbps = 0;
    std::optional<bool> virtual_display;
    std::optional<bool> host_audio;

    int bitrate_limit(int host_limit) const {
      if (!max_kbps) return host_limit;
      return host_limit > 0 ? std::min(host_limit, max_kbps) : max_kbps;
    }
  };
}  // namespace devices
