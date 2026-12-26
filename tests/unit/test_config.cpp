/**
 * @file tests/unit/test_config.cpp
 * @brief Tests for Sunshine configuration parsing, DSCP tagging, and stream resolution capping.
 */

// test includes
#include "../tests_common.h"

// standard includes
#include <array>
#include <filesystem>
#include <string>
#include <string_view>
#include <unordered_map>

// local includes
#include <src/config.h>
#include <src/file_handler.h>
#include <src/utility.h>

using namespace std::literals;

namespace config {
  void apply_config(std::unordered_map<std::string, std::string> &&vars);
}

namespace {
  class ConfigRuntimeTest: public testing::Test {
  protected:
    void SetUp() override {
      original_video_ = config::video;
      original_stream_ = config::stream;
      original_modified_ = config::modified_config_settings;

      test_dir_ = std::filesystem::temp_directory_path() / "mizar_test_config";
      std::filesystem::create_directories(test_dir_);
      apps_file_ = test_dir_ / "apps.json";
      ASSERT_EQ(file_handler::write_file(apps_file_.string().c_str(), "{}"), 0);
      config::stream.file_apps = apps_file_.string();
    }

    void TearDown() override {
      config::video = original_video_;
      config::stream = original_stream_;
      config::modified_config_settings = original_modified_;
      std::error_code ec;
      std::filesystem::remove_all(test_dir_, ec);
    }

  private:
    config::video_t original_video_;
    config::stream_t original_stream_;
    std::unordered_map<std::string, std::string> original_modified_;
    std::filesystem::path test_dir_;
    std::filesystem::path apps_file_;
  };
}  // namespace

TEST(ConfigParsingTest, ParsedEntriesOwnKeysAndPreserveFirstNonEmptyValue) {
  std::string input = "encoder = software\nencoder = vt\n";
  const auto entries = config::parse_config(input);
  input.assign(input.size(), 'x');

  const auto found = entries.find("encoder");
  ASSERT_NE(found, entries.end());
  EXPECT_EQ(found->second, "software");
  EXPECT_EQ(entries.size(), 1U);
}

/**
 * @brief Verify the DSCP tagging option defaults to true and parses enabled and disabled values.
 */
TEST_F(ConfigRuntimeTest, ParsesDscpTaggingOption) {
  EXPECT_TRUE(config::stream.dscp_tagging);

  config::apply_config(config::parse_config("dscp_tagging = disabled\n"));
  EXPECT_FALSE(config::stream.dscp_tagging);

  config::apply_config(config::parse_config("dscp_tagging = enabled\n"));
  EXPECT_TRUE(config::stream.dscp_tagging);
}

/**
 * @brief Verify legacy non-macOS config keys are silently ignored while active options still apply.
 */
TEST_F(ConfigRuntimeTest, SilentlyIgnoresLegacyNonMacOsConfigKeys) {
  config::video.min_threads = 2;
  config::apply_config(config::parse_config(
    "nvenc_preset = 3\n"
    "nvenc_twopass = full_res\n"
    "qsv_preset = fast\n"
    "amd_quality = speed\n"
    "amd_preanalysis = enabled\n"
    "vaapi_strict_rc_buffer = enabled\n"
    "adapter_name = GPU0\n"
    "capture = dda\n"
    "dd_configuration_option = ensure_active\n"
    "install_steam_audio_drivers = disabled\n"
    "ds4_back_as_touchpad_click = disabled\n"
    "min_threads = 4\n"
  ));
  EXPECT_EQ(config::video.min_threads, 4);
}

TEST_F(ConfigRuntimeTest, ParsesIdleFpsSettings) {
  config::apply_config(config::parse_config(
    "idle_fps_enabled = disabled\n"
    "idle_stage1_delay = 3.5\n"
    "idle_stage1_fps = 10\n"
    "idle_stage2_delay = 20\n"
    "idle_stage2_fps = 1.5\n"
  ));
  EXPECT_FALSE(config::video.idle_fps_enabled);
  EXPECT_DOUBLE_EQ(config::video.idle_stage1_delay, 3.5);
  EXPECT_DOUBLE_EQ(config::video.idle_stage1_fps, 10.0);
  EXPECT_DOUBLE_EQ(config::video.idle_stage2_delay, 20.0);
  EXPECT_DOUBLE_EQ(config::video.idle_stage2_fps, 1.5);
}
