#pragma once

#include <algorithm>
#include <string>
#include <string_view>
#include <utility>

namespace browser_client {
  struct agent_t {
    std::string browser;
    std::string major;
    std::string platform;
    std::string kind;

    std::string label() const {
      if (platform.empty()) return browser.empty() ? "WebRTC" : browser;
      return browser.empty() ? platform : platform + " · " + browser;
    }
  };

  // These are hints for display only. Do not store a raw user agent or infer
  // a specific model or Windows release from a reduced user agent.
  inline agent_t describe(std::string_view ua) {
    agent_t out;
    const auto has = [&](std::string_view value) { return ua.find(value) != ua.npos; };
    if (has("iPad") || (has("Macintosh") && has("Mobile/"))) {
      out.platform = "iPadOS";
      out.kind = "tablet";
    } else if (has("iPhone") || has("iPod")) {
      out.platform = "iOS";
      out.kind = "phone";
    } else if (has("Android")) {
      out.platform = "Android";
      out.kind = has("Mobile") ? "phone" : "tablet";
    } else {
      if (has("Windows NT")) out.platform = "Windows";
      else if (has("CrOS")) out.platform = "ChromeOS";
      else if (has("Macintosh") || has("Mac OS X")) out.platform = "macOS";
      else if (has("Linux")) out.platform = "Linux";
      if (!out.platform.empty()) out.kind = "computer";
    }

    const auto identify = [&](std::string_view marker, const char *name) {
      const auto pos = ua.find(marker);
      if (pos == ua.npos) return false;
      out.browser = name;
      const auto tail = ua.substr(pos + marker.size());
      const auto major = tail.substr(0, tail.find_first_not_of("0123456789"));
      if (major.size() <= 4) out.major = major;
      return true;
    };
    if (!identify("EdgiOS/", "Edge") && !identify("EdgA/", "Edge") && !identify("Edg/", "Edge") &&
        !identify("OPR/", "Opera") && !identify("SamsungBrowser/", "Samsung Internet") &&
        !identify("FxiOS/", "Firefox") && !identify("Firefox/", "Firefox") &&
        !identify("CriOS/", "Chrome") && !identify("Chrome/", "Chrome") && has("Safari/")) {
      if (!identify("Version/", "Safari")) out.browser = "Safari";
    }
    return out;
  }

  inline bool valid_name(std::string_view name) {
    return name.size() <= 192 && std::none_of(name.begin(), name.end(), [](unsigned char c) {
      return c < 0x20 || c == 0x7f;
    });
  }

  inline bool valid_key(std::string_view key) {
    if (key.size() != 36) return false;
    for (std::size_t i = 0; i < key.size(); ++i) {
      if (i == 8 || i == 13 || i == 18 || i == 23) {
        if (key[i] != '-') return false;
      } else if (std::string_view("0123456789abcdefABCDEF").find(key[i]) == key.npos) return false;
    }
    return true;
  }
}  // namespace browser_client
