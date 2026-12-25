/**
 * @file tests/unit/test_logging.cpp
 * @brief Test src/logging.*.
 */
#include "../tests_common.h"
#include "../tests_log_checker.h"

#include <filesystem>
#include <format>
#include <fstream>
#include <random>
#include <src/logging.h>

namespace {
  std::array log_levels = {
    std::tuple("verbose", &verbose),
    std::tuple("debug", &debug),
    std::tuple("info", &info),
    std::tuple("warning", &warning),
    std::tuple("error", &error),
    std::tuple("fatal", &fatal),
  };

  constexpr auto log_file = "test_mizar.log";
}  // namespace

struct LogLevelsTest: testing::TestWithParam<decltype(log_levels)::value_type> {};

INSTANTIATE_TEST_SUITE_P(
  Logging,
  LogLevelsTest,
  testing::ValuesIn(log_levels),
  [](const auto &info) {
    return std::string(std::get<0>(info.param));
  }
);

TEST_P(LogLevelsTest, PutMessage) {
  auto [label, plogger] = GetParam();
  ASSERT_TRUE(plogger);
  auto &logger = *plogger;

  std::random_device rand_dev;
  std::mt19937_64 rand_gen(rand_dev());
  auto test_message = std::format("{}{}", rand_gen(), rand_gen());
  BOOST_LOG(logger) << test_message;

  ASSERT_TRUE(log_checker::line_contains(log_file, test_message));
}

namespace {
  std::string read_text(const std::filesystem::path &file) {
    std::ifstream in(file, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
  }

  struct LogFileTest: testing::Test {
    void SetUp() override {
      dir = std::filesystem::temp_directory_path() / std::format("mizar_log_{}", std::random_device {}());
      std::filesystem::create_directories(dir);
      file = dir / "mizar.log";
    }

    void TearDown() override {
      std::filesystem::remove_all(dir);
    }

    std::filesystem::path numbered(int n) const {
      return dir / std::format("mizar.log.{}", n);
    }

    std::filesystem::path dir;
    std::filesystem::path file;
  };
}  // namespace

TEST_F(LogFileTest, KeepsEarlierRunsAcrossRestarts) {
  for (int run = 1; run <= logging::kept_logs + 2; ++run) {
    logging::rotating_file_t log(file, 1024);
    log << "run " << run << '\n' << std::flush;
  }
  EXPECT_EQ(read_text(file), std::format("run {}\n", logging::kept_logs + 2));
  for (int n = 1; n <= logging::kept_logs; ++n) {
    EXPECT_EQ(read_text(numbered(n)), std::format("run {}\n", logging::kept_logs + 2 - n));
  }
  EXPECT_FALSE(std::filesystem::exists(numbered(logging::kept_logs + 1)));
}

TEST_F(LogFileTest, StartsANewFileBetweenRecordsOnceFull) {
  const std::string record(39, 'x');
  logging::rotating_file_t log(file, 100);
  for (int i = 0; i < 4; ++i) {
    log << record << '\n' << std::flush;
  }
  EXPECT_EQ(read_text(numbered(1)).size(), 120u);
  EXPECT_EQ(read_text(file), record + '\n');
  using std::filesystem::perms;
  for (const auto &path : {file, numbered(1)}) {
    EXPECT_EQ(std::filesystem::status(path).permissions(), perms::owner_read | perms::owner_write);
  }
}

TEST_F(LogFileTest, IgnoresEmptyLogsWhenRotating) {
  { logging::rotating_file_t log(file, 100); }
  { logging::rotating_file_t log(file, 100); }
  EXPECT_FALSE(std::filesystem::exists(numbered(1)));
}
