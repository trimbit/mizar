/**
 * @file src/utf8.h
 * @brief Validation and truncation of UTF-8 text received from peers.
 */
#pragma once

#include <cstdint>
#include <string_view>

namespace utf8 {
  /// True when `text` is well-formed UTF-8: no truncated or overlong sequences and no surrogates.
  [[nodiscard]] inline bool valid(std::string_view text) {
    for (std::size_t i = 0; i < text.size();) {
      const auto lead = static_cast<unsigned char>(text[i]);
      if (lead < 0x80) {
        ++i;
        continue;
      }
      const std::size_t extra = (lead & 0xE0) == 0xC0 ? 1 : (lead & 0xF0) == 0xE0 ? 2 : (lead & 0xF8) == 0xF0 ? 3 : 0;
      if (extra == 0 || text.size() - i <= extra) {
        return false;
      }
      std::uint32_t cp = lead & (0x3F >> extra);
      for (std::size_t k = 1; k <= extra; ++k) {
        const auto cc = static_cast<unsigned char>(text[i + k]);
        if ((cc & 0xC0) != 0x80) {
          return false;
        }
        cp = (cp << 6) | (cc & 0x3F);
      }
      constexpr std::uint32_t smallest[] {0, 0x80, 0x800, 0x10000};
      if (cp < smallest[extra] || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
        return false;
      }
      i += extra + 1;
    }
    return true;
  }

  /// Longest prefix of valid UTF-8 `text` within `max_bytes` that does not split a character.
  [[nodiscard]] inline std::string_view prefix(std::string_view text, std::size_t max_bytes) {
    if (text.size() <= max_bytes) {
      return text;
    }
    while (max_bytes > 0 && (static_cast<unsigned char>(text[max_bytes]) & 0xC0) == 0x80) {
      --max_bytes;
    }
    return text.substr(0, max_bytes);
  }
}  // namespace utf8
