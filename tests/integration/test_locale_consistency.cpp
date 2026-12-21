/**
 * @file tests/integration/test_locale_consistency.cpp
 * @brief Verify frontend locale JSON files are well-formed and match the supported locales.
 */
#include "../tests_common.h"

#include <filesystem>
#include <format>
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
}  // namespace

TEST(LocaleConsistencyTest, AllLocaleFilesAreValid) {
  const auto localeFiles = getAvailableLocaleFiles();
  ASSERT_FALSE(localeFiles.empty());
  EXPECT_TRUE(localeFiles.contains("en"));
  EXPECT_TRUE(localeFiles.contains("zh"));

  for (const auto &locale : localeFiles) {
    const std::string filePath = std::format("src_assets/common/assets/web/public/assets/locale/{}.json", locale);
    const std::string content = file_handler::read_file(filePath.c_str());
    const nlohmann::json parsed = nlohmann::json::parse(content);
    EXPECT_TRUE(parsed.is_object() && !parsed.empty()) << filePath;
  }
}
