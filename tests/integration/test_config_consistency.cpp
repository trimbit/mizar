/**
 * @file tests/integration/test_config_consistency.cpp
 * @brief Verify consistency between src/config.cpp, config_schema, and Admin i18n catalogs.
 */
#include "../tests_common.h"

// standard includes
#include <algorithm>
#include <format>
#include <map>
#include <regex>
#include <set>
#include <string>
#include <string_view>
#include <vector>

// local includes
#include "src/config.h"
#include "src/config_schema.h"
#include "src/file_handler.h"

TEST(MizarDefaults, FreshCoreMatchesSchema) {
  std::map<std::string, std::string> defaults;
  std::set<std::string> group_ids;
  for (const auto &g : config::config_schema_groups()) {
    ASSERT_TRUE(group_ids.emplace(g.id).second) << g.id;
  }
  for (const auto &field : config::config_schema_fields()) {
    ASSERT_TRUE(group_ids.contains(std::string(field.group))) << field.key << " -> " << field.group;
    ASSERT_TRUE(defaults.emplace(std::string(field.key), std::string(field.default_value)).second) << field.key;
  }

  // Compare effective runtime defaults with the backend schema definitions.
  const auto toggle = [](bool value) { return value ? "enabled" : "disabled"; };
  const std::map<std::string, std::string> expected {
    {"sunshine_name", ""  /* resolved by the host */},
    {"min_log_level", std::format("{}", config::sunshine.min_log_level)},
    {"global_prep_cmd", "[]"},
    {"audio_sink", config::audio.sink},
    {"virtual_sink", config::audio.virtual_sink},
    {"stream_audio", toggle(config::audio.stream)},
    {"stream_mic", toggle(config::audio.stream_mic)},
    {"output_name", config::video.output_name},
    {"virtual_display", config::video.virtual_display},
    {"virtual_display_scale", std::format("{:.1f}", config::video.virtual_display_scale)},
    {"max_bitrate", std::format("{}", config::video.max_bitrate)},
    {"idle_fps_enabled", toggle(config::video.idle_fps_enabled)},
    {"idle_stage1_delay", std::format("{}", config::video.idle_stage1_delay)},
    {"idle_stage1_fps", std::format("{}", config::video.idle_stage1_fps)},
    {"idle_stage2_delay", std::format("{}", config::video.idle_stage2_delay)},
    {"idle_stage2_fps", std::format("{}", config::video.idle_stage2_fps)},
    {"encoder", config::video.encoder},
    {"vt_coder", config::video.vt.vt_coder <= 0 ? "auto" : (config::video.vt.vt_coder == 1 ? "cabac" : "cavlc")},
    {"vt_software", config::video.vt.vt_require_sw ? "forced" : (config::video.vt.vt_allow_sw ? "allowed" : "auto")},
    {"capture_dynamic_range_macos", config::video.vt.capture_dynamic_range_macos},
    {"hdr_max_luminance_macos", config::video.vt.hdr_max_luminance_macos == -1 ? "" : std::to_string(config::video.vt.hdr_max_luminance_macos)},
    {"hdr_min_luminance_macos", config::video.vt.hdr_min_luminance_macos == -1 ? "" : std::to_string(config::video.vt.hdr_min_luminance_macos)},
    {"hdr_max_cll_macos", config::video.vt.hdr_max_cll_macos == -1 ? "" : std::to_string(config::video.vt.hdr_max_cll_macos)},
    {"hdr_max_fall_macos", config::video.vt.hdr_max_fall_macos == -1 ? "" : std::to_string(config::video.vt.hdr_max_fall_macos)},
    {"sw_preset", config::video.sw.sw_preset},
    {"sw_tune", config::video.sw.sw_tune},
    {"controller", toggle(config::input.controller)},
    {"back_button_timeout", std::format("{}", config::input.back_button_timeout.count())},
    {"keyboard", toggle(config::input.keyboard)},
    {"key_rightalt_to_key_win", toggle(config::input.keybindings.contains(0xA5))},
    {"keybindings", ""},
    {"key_repeat_delay", std::format("{}", config::input.key_repeat_delay.count())},
    {"key_repeat_frequency", "24.9"},
    {"mouse", toggle(config::input.mouse)},
    {"mouse_confine_to_stream_display", toggle(config::input.mouse_confine_to_stream_display)},
    {"high_resolution_scrolling", toggle(config::input.high_resolution_scrolling)},
    {"native_pen_touch", toggle(config::input.native_pen_touch)},
    {"clipboard_sync", toggle(config::input.clipboard_sync)},
    {"web_file_transfer", toggle(config::sunshine.web_file_transfer)},
    {"web_files_allow_home", toggle(config::sunshine.web_files_allow_home)},
    {"upnp", toggle(config::sunshine.flags[config::flag::UPNP])},
    {"address_family", config::sunshine.address_family},
    {"bind_address", config::sunshine.bind_address},
    {"port", std::format("{}", config::sunshine.port)},
    {"origin_web_ui_allowed", config::nvhttp.origin_web_ui_allowed},
    {"external_ip", config::nvhttp.external_ip},
    {"lan_encryption_mode", std::format("{}", config::stream.lan_encryption_mode)},
    {"wan_encryption_mode", std::format("{}", config::stream.wan_encryption_mode)},
    {"ping_timeout", std::format("{}", config::stream.ping_timeout.count())},
    {"dscp_tagging", toggle(config::stream.dscp_tagging)},
    {"fec_percentage", std::format("{}", config::stream.fec_percentage)},
    {"auto_fec", toggle(config::stream.auto_fec)},
    {"auto_bitrate", toggle(config::stream.auto_bitrate)},
    {"video_pacing_threshold", std::format("{}", config::video.video_pacing_threshold)},
    {"min_threads", std::format("{}", config::video.min_threads)},
    {"hevc_mode", std::format("{}", config::video.hevc_mode)},
    {"av1_mode", std::format("{}", config::video.av1_mode)},
    {"webrtc_ice_servers", config::stream.webrtc_ice_servers},
    {"webrtc_turn_username", config::stream.webrtc_turn_username},
    {"webrtc_turn_password", config::stream.webrtc_turn_password},
    {"webrtc_turn_secret", config::stream.webrtc_turn_secret},
    {"webrtc_port_range", config::stream.webrtc_port_range},
    {"web_file_transfer_dir", config::stream.web_file_transfer_dir},
  };
  EXPECT_EQ(defaults.size(), expected.size());
  for (const auto &[key, value] : expected) {
    ASSERT_TRUE(defaults.contains(key)) << key;
    EXPECT_EQ(defaults.at(key), value) << key;
  }
}

class ConfigConsistencyTest: public ::testing::Test {
protected:
  // Deliberate non-UI host-managed path, certificate, and runtime state keys parsed in config.cpp.
  static const std::set<std::string, std::less<>> &internalOnlyOptions() {
    static const std::set<std::string, std::less<>> kInternal {
      "cert",              // Host-managed TLS certificate path for Moonlight/NVHTTP
      "pkey",              // Host-managed TLS private key path for Moonlight/NVHTTP
      "web_cert",          // Host-managed TLS certificate path for Admin/Web UI
      "web_pkey",          // Host-managed TLS private key path for Admin/Web UI
      "credentials_file",  // Internal encrypted credential storage path
      "file_apps",         // Internal apps.json storage path
      "file_state",        // Internal mizar_state.json paired client state path
      "log_path",          // Internal mizar.log output path
      "show_cursor",       // Persisted by runtime cursor toggle hotkey, not exposed in settings UI
    };
    return kInternal;
  }

  static std::set<std::string, std::less<>> extractConfigCppOptions() {
    std::set<std::string, std::less<>> options;
    const std::string content = file_handler::read_file("src/config.cpp");

    const std::vector patterns = {
      std::regex(R"DELIM((?:string_f|path_f|string_restricted_f)\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
      std::regex(R"DELIM((?:int_f|int_between_f)\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
      std::regex(R"DELIM(bool_f\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
      std::regex(R"DELIM((?:double_f|double_between_f)\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
      std::regex(R"DELIM(generic_f\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
      std::regex(R"DELIM(list_prep_cmd_f\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
      std::regex(R"DELIM(map_int_int_f\s*\(\s*vars\s*,\s*"([^"]+)")DELIM"),
    };

    for (const auto &pattern : patterns) {
      std::sregex_iterator iter(content.begin(), content.end(), pattern);
      for (std::sregex_iterator end; iter != end; ++iter) {
        options.insert((*iter)[1].str());
      }
    }
    return options;
  }

  static std::string extractBraceBlockAfter(const std::string &content, const std::string &anchor) {
    const size_t pos = content.find(anchor);
    if (pos == std::string::npos) {
      return {};
    }
    const size_t open = content.find('{', pos + anchor.size() - 1);
    if (open == std::string::npos) {
      return {};
    }
    size_t i = open + 1;
    int depth = 1;
    char quote = '\0';
    while (i < content.size() && depth > 0) {
      const char ch = content[i];
      if (quote != '\0') {
        if (ch == '\\' && i + 1 < content.size()) {
          i += 2;
          continue;
        }
        if (ch == quote) {
          quote = '\0';
        }
      } else if (ch == '\'' || ch == '"' || ch == '`') {
        quote = ch;
      } else if (ch == '{') {
        ++depth;
      } else if (ch == '}') {
        --depth;
      }
      ++i;
    }
    if (depth != 0) {
      return {};
    }
    return content.substr(open + 1, i - open - 2);
  }

  static std::set<std::string, std::less<>> extractDirectObjectKeys(const std::string &block, size_t expectedIndent) {
    std::set<std::string, std::less<>> keys;
    const std::regex keyPattern(
      std::format(R"((?:^|\n) {{{}}}([a-z0-9_]+):\s*\{{)", expectedIndent)
    );
    std::sregex_iterator iter(block.begin(), block.end(), keyPattern);
    for (std::sregex_iterator end; iter != end; ++iter) {
      keys.insert((*iter)[1].str());
    }
    return keys;
  }

  static std::set<std::string, std::less<>> extractAdminLocaleSettingsKeys(
    const std::string &tsPath,
    const std::string &sectionAnchor,
    size_t expectedIndent
  ) {
    const std::string content = file_handler::read_file(tsPath.c_str());
    const std::string settingsBlock = extractBraceBlockAfter(content, "\n  settings: {");
    const std::string sectionBlock = extractBraceBlockAfter(settingsBlock, sectionAnchor);
    return extractDirectObjectKeys(sectionBlock, expectedIndent);
  }

  static std::vector<std::string> validateConsistency(
    const std::set<std::string, std::less<>> &cppOptions,
    const std::vector<config::schema_group_t> &groups,
    const std::vector<config::schema_field_t> &fields,
    const std::set<std::string, std::less<>> &internalOptions,
    const std::set<std::string, std::less<>> &enGroupKeys,
    const std::set<std::string, std::less<>> &zhGroupKeys,
    const std::set<std::string, std::less<>> &enFieldKeys,
    const std::set<std::string, std::less<>> &zhFieldKeys
  ) {
    std::vector<std::string> issues;
    std::set<std::string, std::less<>> groupIds;
    std::set<std::string, std::less<>> usedGroups;
    int prevOrder = -1;

    for (const auto &g : groups) {
      const std::string id(g.id);
      if (!groupIds.insert(id).second) {
        issues.push_back(std::format("duplicate schema group: {}", id));
      }
      if (g.order <= prevOrder) {
        issues.push_back(std::format("non-increasing schema group order: {} ({})", id, g.order));
      }
      prevOrder = g.order;
      if (!enGroupKeys.contains(id)) {
        issues.push_back(std::format("admin en.ts settings.groups missing: {}", id));
      }
      if (!zhGroupKeys.contains(id)) {
        issues.push_back(std::format("admin zh.ts settings.groups missing: {}", id));
      }
    }

    std::set<std::string, std::less<>> schemaKeys;
    for (const auto &field : fields) {
      const std::string key(field.key);
      const std::string group(field.group);
      if (!schemaKeys.insert(key).second) {
        issues.push_back(std::format("duplicate schema field: {}", key));
      }
      if (!groupIds.contains(group)) {
        issues.push_back(std::format("schema field '{}' references unknown group '{}'", key, group));
      } else {
        usedGroups.insert(group);
      }
      if (!cppOptions.contains(key)) {
        issues.push_back(std::format("schema field '{}' not parsed in src/config.cpp", key));
      }
      if (!enFieldKeys.contains(key)) {
        issues.push_back(std::format("admin en.ts settings.schema missing: {}", key));
      }
      if (!zhFieldKeys.contains(key)) {
        issues.push_back(std::format("admin zh.ts settings.schema missing: {}", key));
      }
      if (field.type == "enum" && field.options.empty()) {
        issues.push_back(std::format("enum schema field '{}' has no options", key));
      }
    }

    for (const auto &field : fields) {
      if (field.depends_on) {
        const std::string depKey(field.depends_on->key);
        if (depKey == field.key) {
          issues.push_back(std::format("schema field '{}' depends on itself", field.key));
        } else if (!schemaKeys.contains(depKey)) {
          issues.push_back(std::format("schema field '{}' depends on unknown key '{}'", field.key, depKey));
        }
      }
    }

    for (const auto &gid : groupIds) {
      if (!usedGroups.contains(gid)) {
        issues.push_back(std::format("schema group '{}' has no fields", gid));
      }
    }

    for (const auto &opt : cppOptions) {
      if (!schemaKeys.contains(opt) && !internalOptions.contains(opt)) {
        issues.push_back(std::format("config.cpp option '{}' missing from config_schema and internal allowlist", opt));
      }
    }

    for (const auto &internalOpt : internalOptions) {
      if (!cppOptions.contains(internalOpt)) {
        issues.push_back(std::format("internal allowlist option '{}' not parsed in src/config.cpp", internalOpt));
      }
      if (schemaKeys.contains(internalOpt)) {
        issues.push_back(std::format("internal allowlist option '{}' is already exposed in config_schema", internalOpt));
      }
    }

    for (const auto &key : enFieldKeys) {
      if (!zhFieldKeys.contains(key)) {
        issues.push_back(std::format("admin zh.ts settings.schema missing key present in en.ts: {}", key));
      }
    }
    for (const auto &key : zhFieldKeys) {
      if (!enFieldKeys.contains(key)) {
        issues.push_back(std::format("admin en.ts settings.schema missing key present in zh.ts: {}", key));
      }
    }

    return issues;
  }
};

TEST_F(ConfigConsistencyTest, AllConfigOptionsExistInSchemaAndAdminLocales) {
  const auto cppOptions = extractConfigCppOptions();
  const auto enGroupKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/en.ts", "\n    groups: {", 6);
  const auto zhGroupKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/zh.ts", "\n    groups: {", 6);
  const auto enFieldKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/en.ts", "\n    schema: {", 6);
  const auto zhFieldKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/zh.ts", "\n    schema: {", 6);

  ASSERT_FALSE(cppOptions.empty());
  ASSERT_FALSE(enGroupKeys.empty());
  ASSERT_FALSE(zhGroupKeys.empty());
  ASSERT_FALSE(enFieldKeys.empty());
  ASSERT_FALSE(zhFieldKeys.empty());

  const auto issues = validateConsistency(
    cppOptions,
    config::config_schema_groups(),
    config::config_schema_fields(),
    internalOnlyOptions(),
    enGroupKeys,
    zhGroupKeys,
    enFieldKeys,
    zhFieldKeys
  );

  if (!issues.empty()) {
    std::string msg = "Configuration schema / Admin i18n inconsistencies:\n";
    for (const auto &issue : issues) {
      msg += std::format("  {}\n", issue);
    }
    FAIL() << msg;
  }
}

TEST_F(ConfigConsistencyTest, SchemaGroupsAndDependenciesMatchAdminLocales) {
  const auto &groups = config::config_schema_groups();
  const auto &fields = config::config_schema_fields();
  const auto enGroupKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/en.ts", "\n    groups: {", 6);
  const auto zhGroupKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/zh.ts", "\n    groups: {", 6);

  ASSERT_FALSE(groups.empty());
  ASSERT_FALSE(fields.empty());

  std::set<std::string, std::less<>> groupIds;
  for (const auto &g : groups) {
    groupIds.emplace(g.id);
    EXPECT_TRUE(enGroupKeys.contains(std::string(g.id))) << "en.ts missing group " << g.id;
    EXPECT_TRUE(zhGroupKeys.contains(std::string(g.id))) << "zh.ts missing group " << g.id;
  }

  for (const auto &f : fields) {
    EXPECT_TRUE(groupIds.contains(std::string(f.group))) << f.key;
    if (f.type == "enum") {
      ASSERT_FALSE(f.options.empty()) << f.key;
      const bool defaultListed = std::any_of(f.options.begin(), f.options.end(), [&](const auto &opt) {
        return opt.value == f.default_value;
      });
      EXPECT_TRUE(defaultListed || f.default_value.empty())
        << "enum field " << f.key << " default '" << f.default_value << "' not in options";
    }
    if (f.depends_on) {
      EXPECT_NE(f.depends_on->key, f.key);
      EXPECT_NE(config::find_config_schema_field(f.depends_on->key), nullptr)
        << f.key << " depends on missing key " << f.depends_on->key;
    }
  }
}

TEST_F(ConfigConsistencyTest, InternalAllowlistStaysDisjointFromSchema) {
  const auto cppOptions = extractConfigCppOptions();
  for (const auto &internalOpt : internalOnlyOptions()) {
    EXPECT_TRUE(cppOptions.contains(internalOpt)) << "Stale internal allowlist entry: " << internalOpt;
    EXPECT_EQ(config::find_config_schema_field(internalOpt), nullptr)
      << "Schema already exposes option listed as internal-only: " << internalOpt;
  }
  // Explicitly guard previously misclassified keys that are now first-class schema fields.
  EXPECT_NE(config::find_config_schema_field("video_pacing_threshold"), nullptr);
  EXPECT_NE(config::find_config_schema_field("web_files_allow_home"), nullptr);
}

TEST_F(ConfigConsistencyTest, DummyConfigOptionsDoNotExist) {
  const auto cppOptions = extractConfigCppOptions();
  const auto enFieldKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/en.ts", "\n    schema: {", 6);
  const auto zhFieldKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/zh.ts", "\n    schema: {", 6);

  const std::vector<std::string> dummyOptions {
    "dummy_config_option",
    "nonexistent_setting",
    "fake_config_parameter",
    "test_dummy_option",
    "invalid_config_key",
  };

  for (const auto &dummy : dummyOptions) {
    EXPECT_FALSE(cppOptions.contains(dummy)) << dummy;
    EXPECT_EQ(config::find_config_schema_field(dummy), nullptr) << dummy;
    EXPECT_FALSE(enFieldKeys.contains(dummy)) << dummy;
    EXPECT_FALSE(zhFieldKeys.contains(dummy)) << dummy;
  }
}

TEST_F(ConfigConsistencyTest, TestFrameworkDetectsMissingOptionsAndBrokenDependencies) {
  auto cppOptions = extractConfigCppOptions();
  auto groups = config::config_schema_groups();
  auto fields = config::config_schema_fields();
  auto enGroupKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/en.ts", "\n    groups: {", 6);
  auto zhGroupKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/zh.ts", "\n    groups: {", 6);
  auto enFieldKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/en.ts", "\n    fields: {", 6);
  auto zhFieldKeys = extractAdminLocaleSettingsKeys("src_assets/common/assets/web/admin/i18n/zh.ts", "\n    fields: {", 6);

  // Inject deliberate regressions: unmapped cpp option, missing translations, unknown group, bad depends_on.
  cppOptions.insert("injected_unmapped_option");
  enFieldKeys.erase("port");
  zhFieldKeys.erase("max_bitrate");
  config::schema_field_t brokenField;
  brokenField.key = "injected_broken_schema_field";
  brokenField.group = "nonexistent_group";
  brokenField.type = "bool";
  brokenField.default_value = "disabled";
  brokenField.depends_on = config::schema_dependency_t {"missing_dependency_key", "enabled"};
  fields.push_back(brokenField);

  const auto issues = validateConsistency(
    cppOptions,
    groups,
    fields,
    internalOnlyOptions(),
    enGroupKeys,
    zhGroupKeys,
    enFieldKeys,
    zhFieldKeys
  );

  const auto hasIssue = [&](std::string_view needle) {
    return std::any_of(issues.begin(), issues.end(), [&](const std::string &item) {
      return item.find(needle) != std::string::npos;
    });
  };

  EXPECT_TRUE(hasIssue("injected_unmapped_option"));
  EXPECT_TRUE(hasIssue("admin en.ts settings.schema missing: port"));
  EXPECT_TRUE(hasIssue("admin zh.ts settings.schema missing: max_bitrate"));
  EXPECT_TRUE(hasIssue("unknown group 'nonexistent_group'"));
  EXPECT_TRUE(hasIssue("unknown key 'missing_dependency_key'"));
}

TEST(ConfigParsingSemantics, StrictBoolParsingRejectsSubstringOne) {
  for (const auto *truthy : {"true", "TRUE", " yes ", "enable", "enabled", "ON", "1"}) {
    const auto parsed = config::parse_bool_strict(truthy);
    ASSERT_TRUE(parsed.has_value()) << truthy;
    EXPECT_TRUE(*parsed) << truthy;
  }
  for (const auto *falsy : {"false", "FALSE", " no ", "disable", "disabled", "off", "0"}) {
    const auto parsed = config::parse_bool_strict(falsy);
    ASSERT_TRUE(parsed.has_value()) << falsy;
    EXPECT_FALSE(*parsed) << falsy;
  }
  for (const auto *invalid : {"", "   ", "abc1", "10", "01", "enabled1", "maybe"}) {
    EXPECT_FALSE(config::parse_bool_strict(invalid).has_value()) << invalid;
  }

  // Invalid boolean strings containing '1' must never silently expand sensitive permissions.
  const bool orig_ft = config::sunshine.web_file_transfer.load();
  const bool orig_home = config::sunshine.web_files_allow_home.load();
  const bool orig_clip = config::input.clipboard_sync;

  config::sunshine.web_file_transfer.store(false);
  config::sunshine.web_files_allow_home.store(false);
  config::input.clipboard_sync = false;

  std::unordered_map<std::string, std::string> vars {
    {"web_file_transfer", "abc1"},
    {"web_files_allow_home", "10"},
    {"clipboard_sync", "foo1bar"},
  };
  config::apply_config(std::move(vars));

  EXPECT_FALSE(config::sunshine.web_file_transfer.load());
  EXPECT_FALSE(config::sunshine.web_files_allow_home.load());
  EXPECT_FALSE(config::input.clipboard_sync);

  config::sunshine.web_file_transfer.store(orig_ft);
  config::sunshine.web_files_allow_home.store(orig_home);
  config::input.clipboard_sync = orig_clip;
}

TEST(ConfigParsingSemantics, PortRangeEnforcesDerivedHttpsAndRtspBounds) {
  const auto orig_port = config::sunshine.port;

  auto apply_port = [](std::string val) {
    config::sunshine.port = 47989;
    std::unordered_map<std::string, std::string> vars {{"port", std::move(val)}};
    config::apply_config(std::move(vars));
    return config::sunshine.port;
  };

  EXPECT_EQ(apply_port("1019"), 47989);
  EXPECT_EQ(apply_port("1028"), 47989);
  EXPECT_EQ(apply_port("1029"), 1029);
  EXPECT_EQ(apply_port("47989"), 47989);
  EXPECT_EQ(apply_port("65514"), 65514);
  EXPECT_EQ(apply_port("65515"), 47989);

  config::sunshine.port = orig_port;
}

TEST(ConfigParsingSemantics, StartupSettingsAndPendingRestartNormalizeEffectiveValues) {
  const config::settings_map_t raw_startup {
    {"port", "1019"},            // out of range -> effective default 47989
    {"upnp", "abc1"},            // invalid bool -> effective default disabled
    {"idle_stage1_delay", "2.0"},  // numerically equal to default 2
  };
  config::remember_startup_settings(raw_startup);

  const auto display = config::startup_display_values();
  EXPECT_EQ(display.at("port"), "47989");
  EXPECT_EQ(display.at("upnp"), "disabled");
  EXPECT_EQ(display.at("idle_stage1_delay"), "2");
  // Live-applied display/input settings must not require a host restart.
  EXPECT_FALSE(display.contains("virtual_display"));
  EXPECT_FALSE(display.contains("virtual_display_scale"));
  EXPECT_FALSE(display.contains("output_name"));
  EXPECT_FALSE(display.contains("mouse_confine_to_stream_display"));

  // Equivalent spellings must not trigger false pending-restart alerts.
  const config::settings_map_t equivalent_saved {
    {"port", "47989"},
    {"upnp", "false"},
    {"idle_stage1_delay", "2"},
    {"virtual_display", "disabled"},
    {"virtual_display_scale", "1.75"},
    {"output_name", "69733248"},
    {"mouse_confine_to_stream_display", "disabled"},
  };
  EXPECT_TRUE(config::pending_restart_fields(equivalent_saved).empty());

  // Non-default equivalent floating-point spellings must also normalize identically.
  const config::settings_map_t non_default_startup {
    {"idle_stage1_delay", "5"},
    {"idle_stage1_fps", "7.5"},
    {"hdr_max_luminance_macos", "1000.0"},
  };
  config::remember_startup_settings(non_default_startup);
  const config::settings_map_t non_default_equivalent_saved {
    {"idle_stage1_delay", "5.0"},
    {"idle_stage1_fps", "7.50"},
    {"hdr_max_luminance_macos", "1000"},
  };
  EXPECT_TRUE(config::pending_restart_fields(non_default_equivalent_saved).empty());

  // key_repeat_frequency obeys the shared [0.0, 200.0] schema ceiling in config::apply_config.
  const auto orig_period = config::input.key_repeat_period;
  config::input.key_repeat_period = std::chrono::duration<double> {1.0 / 24.9};
  config::apply_config({{"key_repeat_frequency", "250.0"}});
  EXPECT_NEAR(config::input.key_repeat_period.count(), 1.0 / 24.9, 1e-6);
  config::apply_config({{"key_repeat_frequency", "100.0"}});
  EXPECT_NEAR(config::input.key_repeat_period.count(), 0.01, 1e-6);
  config::input.key_repeat_period = orig_period;

  // Genuine effective changes must be flagged.
  config::remember_startup_settings(raw_startup);
  const config::settings_map_t changed_saved {
    {"port", "48000"},
    {"upnp", "true"},
  };
  const auto pending = config::pending_restart_fields(changed_saved);
  EXPECT_NE(std::find(pending.begin(), pending.end(), "port"), pending.end());
  EXPECT_NE(std::find(pending.begin(), pending.end(), "upnp"), pending.end());

  // Devices and addresses detected on this Mac are not in the static option list.
  for (const auto *key : {"bind_address", "audio_sink", "virtual_sink"}) {
    config::remember_startup_settings({});
    EXPECT_EQ(config::pending_restart_fields({{key, "detected-value"}}), std::vector<std::string> {key});
    config::remember_startup_settings({{key, "detected-value"}});
    EXPECT_EQ(config::pending_restart_fields({}), std::vector<std::string> {key});
    EXPECT_TRUE(config::pending_restart_fields({{key, " detected-value "}}).empty());
  }

  config::remember_startup_settings({});
}
