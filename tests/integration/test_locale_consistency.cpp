/**
 * @file tests/integration/test_locale_consistency.cpp
 * @brief Verify frontend Play locale JSON files are well-formed, trimmed to active consumers, and symmetric.
 */
#include "../tests_common.h"

#include <filesystem>
#include <format>
#include <map>
#include <regex>
#include <set>
#include <string>

#include <nlohmann/json.hpp>

#include "src/file_handler.h"

namespace fs = std::filesystem;

namespace {
  std::set<std::string, std::less<>> getAvailableLocaleFiles() {
    std::set<std::string, std::less<>> locales;
    const fs::path localeDir = "src_assets/common/assets/web/public/assets/locale";
    if (!fs::exists(localeDir)) {
      return locales;
    }
    for (const auto &entry : fs::directory_iterator(localeDir)) {
      if (entry.is_regular_file() && entry.path().extension() == ".json") {
        locales.insert(entry.path().stem().string());
      }
    }
    return locales;
  }

  void collectLeaves(const nlohmann::json &node, const std::string &prefix, std::map<std::string, std::string> &out) {
    for (const auto &[key, value] : node.items()) {
      const std::string fullKey = prefix.empty() ? key : std::format("{}.{}", prefix, key);
      if (value.is_object()) {
        collectLeaves(value, fullKey, out);
      } else if (value.is_string()) {
        out.emplace(fullKey, value.get<std::string>());
      }
    }
  }

  std::set<std::string> extractPlaceholders(const std::string &text) {
    std::set<std::string> params;
    static const std::regex kPlaceholderRe(R"(\{([a-zA-Z0-9_]+)\})");
    std::sregex_iterator iter(text.begin(), text.end(), kPlaceholderRe);
    for (std::sregex_iterator end; iter != end; ++iter) {
      params.insert((*iter)[1].str());
    }
    return params;
  }
}  // namespace

TEST(LocaleConsistencyTest, AllLocaleFilesAreValidAndSymmetric) {
  const auto localeFiles = getAvailableLocaleFiles();
  ASSERT_FALSE(localeFiles.empty());
  EXPECT_TRUE(localeFiles.contains("en"));
  EXPECT_TRUE(localeFiles.contains("zh"));

  std::map<std::string, std::map<std::string, std::string>> leavesByLocale;
  for (const auto &locale : localeFiles) {
    const std::string filePath = std::format("src_assets/common/assets/web/public/assets/locale/{}.json", locale);
    const std::string content = file_handler::read_file(filePath.c_str());
    const nlohmann::json parsed = nlohmann::json::parse(content);
    ASSERT_TRUE(parsed.is_object() && !parsed.empty()) << filePath;
    // Only the active play.* subtree is consumed from public/assets/locale/*.json;
    // Admin console translations live in src_assets/common/assets/web/admin/i18n/{en,zh}.ts.
    EXPECT_EQ(parsed.size(), 1u) << filePath << " should contain only active 'play' subtree";
    ASSERT_TRUE(parsed.contains("play") && parsed["play"].is_object()) << filePath;
    collectLeaves(parsed["play"], "play", leavesByLocale[locale]);
    EXPECT_GT(leavesByLocale[locale].size(), 500u) << filePath;
  }

  const auto &enLeaves = leavesByLocale.at("en");
  const auto &zhLeaves = leavesByLocale.at("zh");

  for (const auto &[key, enVal] : enLeaves) {
    ASSERT_TRUE(zhLeaves.contains(key)) << "zh.json missing key: " << key;
    if (key == "play.danger_confirm") {
      continue;  // English buttons say only "Confirm"; the row beside them names the action.
    }
    EXPECT_EQ(extractPlaceholders(enVal), extractPlaceholders(zhLeaves.at(key)))
      << "interpolation placeholder mismatch for key: " << key;
  }
  for (const auto &[key, _] : zhLeaves) {
    EXPECT_TRUE(enLeaves.contains(key)) << "en.json missing key: " << key;
  }
}
