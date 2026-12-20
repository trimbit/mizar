/**
 * @file tests/unit/test_local_auth_token.cpp
 * @brief Unit tests for the per-process loopback Web UI authentication token.
 */
#include "../tests_common.h"

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>

#include <sys/stat.h>
#include <unistd.h>

#include <src/local_auth_token.h>

namespace {
  class ScopedLocalTokenEnv {
  public:
    explicit ScopedLocalTokenEnv(const std::filesystem::path &path) {
      if (const char *prev = std::getenv("MIZAR_LOCAL_TOKEN_FILE")) {
        had_prev_ = true;
        prev_ = prev;
      }
      ::setenv("MIZAR_LOCAL_TOKEN_FILE", path.c_str(), 1);
    }

    ~ScopedLocalTokenEnv() {
      confighttp::local_auth_token::cleanup();
      if (had_prev_) {
        ::setenv("MIZAR_LOCAL_TOKEN_FILE", prev_.c_str(), 1);
      } else {
        ::unsetenv("MIZAR_LOCAL_TOKEN_FILE");
      }
    }

  private:
    bool had_prev_ = false;
    std::string prev_;
  };

  std::string read_all(const std::filesystem::path &path) {
    std::ifstream in(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
  }
}  // namespace

TEST(LocalAuthTokenTest, InitializesAtomic0600FileMatchesAndCleansUp) {
  char dir_tpl[] = "/tmp/mizar-token-test.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::filesystem::path token_file = dir_path / "local-auth.token";

  {
    ScopedLocalTokenEnv env(token_file);
    EXPECT_EQ(confighttp::local_auth_token::token_path(), token_file);
    ASSERT_TRUE(confighttp::local_auth_token::initialize());
    EXPECT_TRUE(confighttp::local_auth_token::is_initialized());
    EXPECT_EQ(confighttp::local_auth_token::current_path(), token_file.string());

    struct stat st {};
    ASSERT_EQ(::lstat(token_file.c_str(), &st), 0);
    EXPECT_TRUE(S_ISREG(st.st_mode));
    EXPECT_EQ(st.st_mode & 0777, 0600);

    const std::string token = read_all(token_file);
    ASSERT_EQ(token.size(), 64u);
    for (char ch : token) {
      const bool is_hex = (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
      EXPECT_TRUE(is_hex);
    }

    EXPECT_TRUE(confighttp::local_auth_token::matches(token));
    EXPECT_FALSE(confighttp::local_auth_token::matches(""));
    EXPECT_FALSE(confighttp::local_auth_token::matches(token.substr(0, 63)));
    std::string flipped = token;
    flipped[0] = (flipped[0] == 'a') ? 'b' : 'a';
    EXPECT_FALSE(confighttp::local_auth_token::matches(flipped));

    const std::string leaked = "header X-Mizar-Local-Token: " + token + " end";
    const std::string redacted = confighttp::local_auth_token::redact(leaked);
    EXPECT_EQ(redacted.find(token), std::string::npos);
    EXPECT_NE(redacted.find("[REDACTED]"), std::string::npos);

    // Re-initialize rotates the credential and invalidates the old one.
    ASSERT_TRUE(confighttp::local_auth_token::initialize());
    const std::string rotated = read_all(token_file);
    ASSERT_EQ(rotated.size(), 64u);
    EXPECT_NE(rotated, token);
    EXPECT_FALSE(confighttp::local_auth_token::matches(token));
    EXPECT_TRUE(confighttp::local_auth_token::matches(rotated));

    confighttp::local_auth_token::cleanup();
    EXPECT_FALSE(confighttp::local_auth_token::is_initialized());
    EXPECT_TRUE(confighttp::local_auth_token::current_path().empty());
    EXPECT_FALSE(std::filesystem::exists(token_file));
    EXPECT_FALSE(confighttp::local_auth_token::matches(rotated));
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

TEST(LocalAuthTokenTest, ReplacesExistingSymlinkWithoutFollowingTarget) {
  char dir_tpl[] = "/tmp/mizar-token-sym.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::filesystem::path target_file = dir_path / "target.txt";
  const std::filesystem::path token_file = dir_path / "local-auth.token";

  {
    std::ofstream out(target_file);
    out << "preserve-me";
  }
  ASSERT_EQ(::symlink(target_file.c_str(), token_file.c_str()), 0);

  {
    ScopedLocalTokenEnv env(token_file);
    ASSERT_TRUE(confighttp::local_auth_token::initialize());

    struct stat st {};
    ASSERT_EQ(::lstat(token_file.c_str(), &st), 0);
    EXPECT_TRUE(S_ISREG(st.st_mode));
    EXPECT_FALSE(S_ISLNK(st.st_mode));
    EXPECT_EQ(st.st_mode & 0777, 0600);
    EXPECT_EQ(read_all(target_file), "preserve-me");
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}
