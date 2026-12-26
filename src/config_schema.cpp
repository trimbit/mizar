/**
 * @file src/config_schema.cpp
 * @brief Authoritative backend configuration schema definitions.
 */
#include "config_schema.h"

#include <algorithm>
#include <cctype>
#include <charconv>
#include <cmath>
#include <cstdlib>
#include <iomanip>
#include <locale>
#include <sstream>
#include <unordered_map>

#include "config.h"

using namespace std::literals;

namespace config {

  namespace {
    settings_map_t startup_settings;

    std::string_view trim_ascii(std::string_view sv) {
      while (!sv.empty() && std::isspace(static_cast<unsigned char>(sv.front()))) {
        sv.remove_prefix(1);
      }
      while (!sv.empty() && std::isspace(static_cast<unsigned char>(sv.back()))) {
        sv.remove_suffix(1);
      }
      return sv;
    }
  }  // namespace

  std::string normalize_schema_value(const schema_field_t &field, std::string_view raw) {
    const std::string_view trimmed = trim_ascii(raw);
    if (trimmed.empty()) {
      return std::string(field.default_value);
    }

    if (field.type == "bool"sv) {
      if (const auto parsed = parse_bool_strict(trimmed)) {
        return *parsed ? "enabled"s : "disabled"s;
      }
      return std::string(field.default_value);
    }

    if (field.type == "int"sv) {
      long long parsed = 0;
      const char *begin = trimmed.data();
      const char *end = trimmed.data() + trimmed.size();
      const auto [ptr, ec] = std::from_chars(begin, end, parsed);
      if (ec != std::errc {} || ptr != end) {
        return std::string(field.default_value);
      }
      if (field.min && static_cast<double>(parsed) < *field.min) {
        return std::string(field.default_value);
      }
      if (field.max && static_cast<double>(parsed) > *field.max) {
        return std::string(field.default_value);
      }
      return std::to_string(parsed);
    }

    if (field.type == "double"sv) {
      const std::string buf(trimmed);
      char *endptr = nullptr;
      const double parsed = std::strtod(buf.c_str(), &endptr);
      if (endptr != buf.c_str() + buf.size() || !std::isfinite(parsed)) {
        return std::string(field.default_value);
      }
      if (field.min && parsed < *field.min) {
        return std::string(field.default_value);
      }
      if (field.max && parsed > *field.max) {
        return std::string(field.default_value);
      }
      if (!field.default_value.empty()) {
        const std::string def_buf(field.default_value);
        char *def_end = nullptr;
        const double def_val = std::strtod(def_buf.c_str(), &def_end);
        if (def_end == def_buf.c_str() + def_buf.size() && std::isfinite(def_val) && std::fabs(parsed - def_val) < 1e-9) {
          return std::string(field.default_value);
        }
      }
      const double canonical = (parsed == 0.0) ? 0.0 : parsed;
      std::ostringstream oss;
      oss.imbue(std::locale::classic());
      oss << std::setprecision(12) << canonical;
      return oss.str();
    }

    if (field.type == "enum"sv) {
      for (const auto &opt : field.options) {
        if (opt.value == trimmed) {
          return std::string(opt.value);
        }
      }
      return field.dynamic_options ? std::string(trimmed) : std::string(field.default_value);
    }

    return std::string(trimmed);
  }

  void remember_startup_settings(const settings_map_t &settings) {
    startup_settings.clear();
    for (const auto &field : config_schema_fields()) {
      if (!field.requires_restart) continue;
      const std::string key(field.key);
      const auto it = settings.find(key);
      const std::string normalized = it == settings.end()
                                       ? std::string(field.default_value)
                                       : normalize_schema_value(field, it->second);
      startup_settings.emplace(key, normalized);
    }
  }

  settings_map_t startup_display_values() {
    settings_map_t values;
    for (const auto &field : config_schema_fields()) {
      if (!field.requires_restart || field.sensitive ||
          !(field.type == "bool" || field.type == "int" || field.type == "double" || field.type == "enum")) continue;
      const std::string key(field.key);
      const auto it = startup_settings.find(key);
      values.emplace(key, it == startup_settings.end() ? std::string(field.default_value) : it->second);
    }
    return values;
  }

  std::vector<std::string> pending_restart_fields(const settings_map_t &saved) {
    std::vector<std::string> keys;
    for (const auto &field : config_schema_fields()) {
      if (!field.requires_restart) continue;
      const std::string key(field.key);
      const auto startup_it = startup_settings.find(key);
      const std::string startup_val = startup_it == startup_settings.end()
                                        ? std::string(field.default_value)
                                        : startup_it->second;
      const auto saved_it = saved.find(key);
      const std::string saved_val = saved_it == saved.end()
                                      ? std::string(field.default_value)
                                      : normalize_schema_value(field, saved_it->second);
      if (startup_val != saved_val) keys.push_back(key);
    }
    return keys;
  }

  const std::vector<schema_group_t> &config_schema_groups() {
    static const std::vector<schema_group_t> groups {
      {"general"sv, 1},
      {"display"sv, 2},
      {"encoding"sv, 3},
      {"audio"sv, 4},
      {"input"sv, 5},
      {"transfer"sv, 6},
      {"network"sv, 7},
      {"security"sv, 8},
    };
    return groups;
  }

  const std::vector<schema_field_t> &config_schema_fields() {
    static const std::vector<schema_field_t> fields {
      // 1. General
      {
        .key = "sunshine_name"sv,
        .group = "general"sv,
        .type = "string"sv,
        .default_value = ""sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .placeholder = "Mizar"sv,
      },
      {
        .key = "min_log_level"sv,
        .group = "general"sv,
        .type = "enum"sv,
        .default_value = "2"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"0"sv, "settings.options.logVerbose"sv, "Verbose"sv},
          {"1"sv, "settings.options.logDebug"sv, "Debug"sv},
          {"2"sv, "settings.options.logInfo"sv, "Info"sv, true},
          {"3"sv, "settings.options.logWarning"sv, "Warning"sv},
          {"4"sv, "settings.options.logError"sv, "Error"sv},
          {"5"sv, "settings.options.logFatal"sv, "Fatal"sv},
          {"6"sv, "settings.options.logNone"sv, "None"sv},
        },
      },
      {
        .key = "global_prep_cmd"sv,
        .group = "general"sv,
        .type = "prep_cmds"sv,
        .default_value = "[]"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },

      // 2. Display
      {
        .key = "virtual_display"sv,
        .group = "display"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "all"sv,
      },
      {
        .key = "virtual_display_scale"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = "1.0"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "moonlight"sv,
        .min = 1.0,
        .max = 2.0,
        .step = 0.05,
        .depends_on = schema_dependency_t {"virtual_display"sv, "enabled"sv},
        .link_route = "devices"sv,
      },
      {
        .key = "capture_dynamic_range_macos"sv,
        .group = "display"sv,
        .type = "enum"sv,
        .default_value = "auto"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"auto"sv, "common.auto"sv, "Auto"sv, true},
          {"sdr"sv, "settings.options.hdrSdr"sv, "SDR"sv},
          {"hdr_local"sv, "settings.options.hdrLocal"sv, "HDR Local"sv},
          {"hdr_canonical"sv, "settings.options.hdrCanonical"sv, "HDR Canonical"sv},
        },
      },
      {
        .key = "idle_fps_enabled"sv,
        .group = "display"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "idle_stage1_delay"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = "2"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.5,
        .max = 60.0,
        .step = 0.5,
        .depends_on = schema_dependency_t {"idle_fps_enabled"sv, "enabled"sv},
      },
      {
        .key = "idle_stage1_fps"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = "5"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.1,
        .max = 240.0,
        .step = 0.5,
        .depends_on = schema_dependency_t {"idle_fps_enabled"sv, "enabled"sv},
      },
      {
        .key = "idle_stage2_delay"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = "10"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 1.0,
        .max = 300.0,
        .step = 1.0,
        .depends_on = schema_dependency_t {"idle_fps_enabled"sv, "enabled"sv},
      },
      {
        .key = "idle_stage2_fps"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = "0.25"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.1,
        .max = 240.0,
        .step = 0.05,
        .depends_on = schema_dependency_t {"idle_fps_enabled"sv, "enabled"sv},
      },
      {
        .key = "output_name"sv,
        .group = "display"sv,
        .type = "enum"sv,
        .default_value = ""sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "all"sv,
        .depends_on = schema_dependency_t {"virtual_display"sv, "disabled"sv},
        .options = {
          {""sv, "settings.options.autoDisplay"sv, "Auto"sv, true},
        },
        .dynamic_options = true,
      },
      {
        .key = "hdr_max_luminance_macos"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.0,
        .max = 10000.0,
        .step = 10.0,
      },
      {
        .key = "hdr_min_luminance_macos"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.0,
        .max = 100.0,
        .step = 0.001,
      },
      {
        .key = "hdr_max_cll_macos"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.0,
        .max = 10000.0,
        .step = 10.0,
      },
      {
        .key = "hdr_max_fall_macos"sv,
        .group = "display"sv,
        .type = "double"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.0,
        .max = 10000.0,
        .step = 10.0,
      },

      // 3. Encoding
      {
        .key = "encoder"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = ""sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {""sv, "common.auto"sv, "Auto"sv, true},
          {"videotoolbox"sv, "settings.options.encoderVideoToolbox"sv, "VideoToolbox"sv},
          {"software"sv, "settings.options.encoderSoftware"sv, "Software"sv},
        },
      },
      {
        .key = "max_bitrate"sv,
        .group = "encoding"sv,
        .type = "int"sv,
        .default_value = "0"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "all"sv,
        .min = 0.0,
        .max = 1000000.0,
        .step = 1000.0,
      },
      {
        .key = "hevc_mode"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = "0"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"0"sv, "settings.options.codecAuto"sv, "Auto"sv, true},
          {"1"sv, "settings.options.codecDisabled"sv, "Disabled"sv},
          {"2"sv, "settings.options.codec8bit"sv, "8-bit"sv},
          {"3"sv, "settings.options.codec10bitHdr"sv, "10-bit HDR"sv},
        },
      },
      {
        .key = "av1_mode"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = "0"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"0"sv, "settings.options.codecAuto"sv, "Auto"sv, true},
          {"1"sv, "settings.options.codecDisabled"sv, "Disabled"sv},
          {"2"sv, "settings.options.codec8bit"sv, "8-bit"sv},
          {"3"sv, "settings.options.codec10bitHdr"sv, "10-bit HDR"sv},
        },
      },
      {
        .key = "vt_coder"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = "auto"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"auto"sv, "common.auto"sv, "Auto"sv, true},
          {"cabac"sv, ""sv, "CABAC"sv},
          {"cavlc"sv, ""sv, "CAVLC"sv},
        },
      },
      {
        .key = "vt_software"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = "auto"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"auto"sv, "common.auto"sv, "Auto"sv, true},
          {"disabled"sv, "common.disabled"sv, "Disabled"sv},
          {"allowed"sv, "settings.options.vtSwAllowed"sv, "Allowed"sv},
          {"forced"sv, "settings.options.vtSwForced"sv, "Forced"sv},
        },
      },
      {
        .key = "min_threads"sv,
        .group = "encoding"sv,
        .type = "int"sv,
        .default_value = "2"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 1.0,
        .max = 64.0,
        .step = 1.0,
      },
      {
        .key = "sw_preset"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = "superfast"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"ultrafast"sv, ""sv, "ultrafast"sv},
          {"superfast"sv, ""sv, "superfast"sv, true},
          {"veryfast"sv, ""sv, "veryfast"sv},
          {"faster"sv, ""sv, "faster"sv},
          {"fast"sv, ""sv, "fast"sv},
          {"medium"sv, ""sv, "medium"sv},
          {"slow"sv, ""sv, "slow"sv},
          {"slower"sv, ""sv, "slower"sv},
          {"veryslow"sv, ""sv, "veryslow"sv},
        },
      },
      {
        .key = "sw_tune"sv,
        .group = "encoding"sv,
        .type = "enum"sv,
        .default_value = "zerolatency"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"zerolatency"sv, ""sv, "zerolatency"sv, true},
          {"fastdecode"sv, ""sv, "fastdecode"sv},
          {"film"sv, ""sv, "film"sv},
          {"animation"sv, ""sv, "animation"sv},
          {"grain"sv, ""sv, "grain"sv},
          {"stillimage"sv, ""sv, "stillimage"sv},
        },
      },

      // 4. Audio
      {
        .key = "stream_audio"sv,
        .group = "audio"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "stream_mic"sv,
        .group = "audio"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "audio_sink"sv,
        .group = "audio"sv,
        .type = "enum"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {""sv, "settings.options.systemAudio"sv, "System Audio (Core Audio)"sv, true},
        },
        .dynamic_options = true,
      },
      {
        .key = "virtual_sink"sv,
        .group = "audio"sv,
        .type = "enum"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {""sv, "common.auto"sv, "Auto"sv, true},
        },
        .dynamic_options = true,
      },

      // 5. Input
      {
        .key = "keyboard"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "mouse"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "mouse_confine_to_stream_display"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "all"sv,
        .depends_on = schema_dependency_t {"mouse"sv, "enabled"sv},
      },
      {
        .key = "controller"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "clipboard_sync"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "all"sv,
      },
      {
        .key = "high_resolution_scrolling"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "native_pen_touch"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "key_rightalt_to_key_win"sv,
        .group = "input"sv,
        .type = "bool"sv,
        .default_value = "disabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "keybindings"sv,
        .group = "input"sv,
        .type = "keybindings"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "key_repeat_delay"sv,
        .group = "input"sv,
        .type = "int"sv,
        .default_value = "500"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.0,
        .max = 10000.0,
        .step = 50.0,
      },
      {
        .key = "key_repeat_frequency"sv,
        .group = "input"sv,
        .type = "double"sv,
        .default_value = "24.9"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 0.0,
        .max = 200.0,
        .step = 0.5,
      },
      {
        .key = "back_button_timeout"sv,
        .group = "input"sv,
        .type = "int"sv,
        .default_value = "-1"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = -1.0,
        .max = 10000.0,
        .step = 100.0,
      },

      // 6. Transfer
      {
        .key = "web_file_transfer"sv,
        .group = "transfer"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "play"sv,
      },
      {
        .key = "web_file_transfer_dir"sv,
        .group = "transfer"sv,
        .type = "directory"sv,
        .default_value = ""sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = false,
        .scope = "play"sv,
        .depends_on = schema_dependency_t {"web_file_transfer"sv, "enabled"sv},
      },
      {
        .key = "web_files_allow_home"sv,
        .group = "transfer"sv,
        .type = "bool"sv,
        .default_value = "disabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = false,
        .scope = "play"sv,
        .depends_on = schema_dependency_t {"web_file_transfer"sv, "enabled"sv},
      },

      // 7. Network
      {
        .key = "port"sv,
        .group = "network"sv,
        .type = "int"sv,
        .default_value = "47989"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .min = 1029.0,
        .max = 65514.0,
        .step = 1.0,
      },
      {
        .key = "upnp"sv,
        .group = "network"sv,
        .type = "bool"sv,
        .default_value = "disabled"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "webrtc_port_range"sv,
        .group = "network"sv,
        .type = "port_range"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "play"sv,
        .placeholder = "48100-48120"sv,
      },
      {
        .key = "webrtc_ice_servers"sv,
        .group = "network"sv,
        .type = "string"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "play"sv,
      },
      {
        .key = "webrtc_turn_username"sv,
        .group = "network"sv,
        .type = "string"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "play"sv,
      },
      {
        .key = "webrtc_turn_password"sv,
        .group = "network"sv,
        .type = "password"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = true,
        .requires_restart = true,
        .scope = "play"sv,
      },
      {
        .key = "webrtc_turn_secret"sv,
        .group = "network"sv,
        .type = "password"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = true,
        .requires_restart = true,
        .scope = "play"sv,
      },
      {
        .key = "bind_address"sv,
        .group = "network"sv,
        .type = "enum"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {""sv, "settings.options.bindAll"sv, "All interfaces"sv, true},
        },
        .dynamic_options = true,
      },
      {
        .key = "external_ip"sv,
        .group = "network"sv,
        .type = "string"sv,
        .default_value = ""sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "address_family"sv,
        .group = "network"sv,
        .type = "enum"sv,
        .default_value = "ipv4"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
        .options = {
          {"ipv4"sv, ""sv, "IPv4"sv},
          {"both"sv, ""sv, "IPv4 + IPv6"sv},
        },
      },
      {
        .key = "dscp_tagging"sv,
        .group = "network"sv,
        .type = "bool"sv,
        .default_value = "enabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "all"sv,
      },
      {
        .key = "auto_bitrate"sv,
        .group = "network"sv,
        .type = "bool"sv,
        .default_value = "disabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
      },
      {
        .key = "auto_fec"sv,
        .group = "network"sv,
        .type = "bool"sv,
        .default_value = "disabled"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
      },
      {
        .key = "fec_percentage"sv,
        .group = "network"sv,
        .type = "int"sv,
        .default_value = "20"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
        .min = 0.0,
        .max = 255.0,
        .step = 1.0,
      },
      {
        .key = "video_pacing_threshold"sv,
        .group = "network"sv,
        .type = "int"sv,
        .default_value = "65536"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
        .min = 0.0,
        .max = 16777216.0,
        .step = 1024.0,
      },
      {
        .key = "ping_timeout"sv,
        .group = "network"sv,
        .type = "int"sv,
        .default_value = "10000"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
        .min = 1000.0,
        .max = 600000.0,
        .step = 1000.0,
      },

      // 8. Security
      {
        .key = "origin_web_ui_allowed"sv,
        .group = "security"sv,
        .type = "enum"sv,
        .default_value = "lan"sv,
        .advanced = false,
        .sensitive = false,
        .requires_restart = true,
        .scope = "play"sv,
        .options = {
          {"pc"sv, "settings.fields.originPc"sv, "Local only (localhost)"sv},
          {"lan"sv, "settings.fields.originLan"sv, "LAN & Local"sv, true},
          {"wan"sv, "settings.fields.originWan"sv, "WAN (Public)"sv},
        },
      },
      {
        .key = "lan_encryption_mode"sv,
        .group = "security"sv,
        .type = "enum"sv,
        .default_value = "0"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
        .options = {
          {"0"sv, "common.disabled"sv, "Disabled"sv, true},
          {"1"sv, "settings.options.encryptionOpportunistic"sv, "Opportunistic"sv},
          {"2"sv, "settings.options.encryptionMandatory"sv, "Mandatory"sv},
        },
      },
      {
        .key = "wan_encryption_mode"sv,
        .group = "security"sv,
        .type = "enum"sv,
        .default_value = "1"sv,
        .advanced = true,
        .sensitive = false,
        .requires_restart = true,
        .scope = "moonlight"sv,
        .options = {
          {"0"sv, "common.disabled"sv, "Disabled"sv},
          {"1"sv, "settings.options.encryptionOpportunistic"sv, "Opportunistic"sv, true},
          {"2"sv, "settings.options.encryptionMandatory"sv, "Mandatory"sv},
        },
      },
    };
    return fields;
  }

  const schema_field_t *find_config_schema_field(std::string_view key) {
    static const auto index = []() {
      std::unordered_map<std::string_view, const schema_field_t *> map;
      for (const auto &field : config_schema_fields()) {
        map.emplace(field.key, &field);
      }
      return map;
    }();
    if (const auto it = index.find(key); it != index.end()) {
      return it->second;
    }
    return nullptr;
  }

  nlohmann::json config_schema_to_json() {
    nlohmann::json groups = nlohmann::json::array();
    for (const auto &g : config_schema_groups()) {
      groups.push_back({
        {"id", g.id},
        {"order", g.order},
      });
    }

    nlohmann::json fields = nlohmann::json::array();
    for (const auto &f : config_schema_fields()) {
      nlohmann::json item {
        {"key", f.key},
        {"group", f.group},
        {"type", f.type},
        {"default", f.default_value},
        {"advanced", f.advanced},
        {"sensitive", f.sensitive},
        {"requiresRestart", f.requires_restart},
        {"scope", f.scope},
      };
      if (f.min) {
        item["min"] = *f.min;
      }
      if (f.max) {
        item["max"] = *f.max;
      }
      if (f.step) {
        item["step"] = *f.step;
      }
      if (!f.placeholder.empty()) {
        item["placeholder"] = f.placeholder;
      }
      if (f.depends_on) {
        item["dependsOn"] = {
          {"key", f.depends_on->key},
          {"equals", f.depends_on->equals},
        };
      }
      if (!f.link_route.empty()) {
        item["linkRoute"] = f.link_route;
      }
      if (!f.options.empty()) {
        nlohmann::json opts = nlohmann::json::array();
        for (const auto &opt : f.options) {
          nlohmann::json o {
            {"value", opt.value},
            {"fallbackLabel", opt.fallback_label},
          };
          if (!opt.label_key.empty()) {
            o["labelKey"] = opt.label_key;
          }
          if (opt.recommended) {
            o["recommended"] = true;
          }
          opts.push_back(std::move(o));
        }
        item["options"] = std::move(opts);
      }
      fields.push_back(std::move(item));
    }

    return nlohmann::json {
      {"groups", std::move(groups)},
      {"fields", std::move(fields)},
    };
  }

}  // namespace config
