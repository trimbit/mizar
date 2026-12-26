/**
 * @file src/config_schema.h
 * @brief Authoritative backend configuration schema for Mizar settings.
 */
#pragma once

#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

#include <nlohmann/json.hpp>

namespace config {

  struct schema_option_t {
    std::string_view value;
    std::string_view label_key;
    std::string_view fallback_label;
    bool recommended {false};
  };

  struct schema_dependency_t {
    std::string_view key;
    std::string_view equals;
  };

  struct schema_field_t {
    std::string_view key;
    std::string_view group;
    std::string_view type;  ///< bool | string | password | int | double | enum | directory | prep_cmds | keybindings | port_range
    std::string_view default_value;
    bool advanced {false};
    bool sensitive {false};
    bool requires_restart {true};
    std::string_view scope;  ///< all | moonlight | play
    std::optional<double> min {};
    std::optional<double> max {};
    std::optional<double> step {};
    std::string_view placeholder {};
    std::optional<schema_dependency_t> depends_on {};
    std::string_view link_route {};
    std::vector<schema_option_t> options {};
    bool dynamic_options {false};  ///< `options` is only the static part. The rest is detected on this Mac, so any value is valid.
  };

  struct schema_group_t {
    std::string_view id;
    int order;
  };

  /**
   * @brief Ordered settings groups exposed to the admin console.
   */
  const std::vector<schema_group_t> &config_schema_groups();

  /**
   * @brief Authoritative list of user-configurable host settings.
   */
  const std::vector<schema_field_t> &config_schema_fields();

  /**
   * @brief Find a schema field by key, or nullptr if not in the public schema.
   */
  const schema_field_t *find_config_schema_field(std::string_view key);

  /**
   * @brief Serialize groups and fields to JSON for GET /api/config.
   */
  nlohmann::json config_schema_to_json();

  // Capture once during core startup. Only typed, non-sensitive values may be returned.
  using settings_map_t = std::unordered_map<std::string, std::string>;
  std::string normalize_schema_value(const schema_field_t &field, std::string_view raw);
  void remember_startup_settings(const settings_map_t &settings);
  std::vector<std::string> pending_restart_fields(const settings_map_t &saved);
  settings_map_t startup_display_values();

}  // namespace config
