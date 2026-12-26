/**
 * @file src/local_auth_token.cpp
 * @brief Per-process 0600 credential file and constant-time matcher for loopback Web UI auth.
 */
#include "local_auth_token.h"

#include <cerrno>
#include <cstdlib>
#include <filesystem>
#include <mutex>
#include <string>
#include <vector>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <openssl/crypto.h>
#include <openssl/rand.h>

#include "src/config.h"
#ifdef __APPLE__
  #include "src/local_control.h"
#endif
#include "src/logging.h"
#include "src/platform/common.h"
#include "src/utility.h"

using namespace std::literals;

namespace confighttp::local_auth_token {
  namespace {
    constexpr auto kTokenFileName = "local-auth.token";
    constexpr std::size_t kTokenBytes = 32;

    std::mutex g_token_mutex;
    std::string g_current_token;
    std::filesystem::path g_published_path;
    bool g_owns_file = false;
    std::uint64_t g_token_generation = 0;

    void cleanse_token_locked() {
      if (!g_current_token.empty()) {
        OPENSSL_cleanse(g_current_token.data(), g_current_token.size());
        g_current_token.clear();
      }
    }

    std::string hex_encode_lower(const unsigned char *data, std::size_t size) {
      static constexpr char kHex[] = "0123456789abcdef";
      std::string out;
      out.reserve(size * 2);
      for (std::size_t i = 0; i < size; ++i) {
        out.push_back(kHex[(data[i] >> 4) & 0x0F]);
        out.push_back(kHex[data[i] & 0x0F]);
      }
      return out;
    }

    std::filesystem::path temporary_path_for(const std::filesystem::path &path) {
      std::array<unsigned char, 16> suffix_bytes {};
      if (RAND_bytes(suffix_bytes.data(), static_cast<int>(suffix_bytes.size())) != 1) {
        return {};
      }
      const auto suffix = hex_encode_lower(suffix_bytes.data(), suffix_bytes.size());
      return path.parent_path() / (path.filename().string() + ".tmp-" + suffix);
    }

    bool write_token_file_atomic(const std::filesystem::path &path, const std::string &token) {
      const auto temporary = temporary_path_for(path);
      if (temporary.empty()) {
        return false;
      }

      const mode_t old_umask = ::umask(0177);
      const int fd = ::open(
        temporary.c_str(),
        O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW,
        S_IRUSR | S_IWUSR
      );
      ::umask(old_umask);
      if (fd < 0) {
        return false;
      }

      bool ok = (::fchmod(fd, S_IRUSR | S_IWUSR) == 0);
      std::size_t offset = 0;
      while (ok && offset < token.size()) {
        const ssize_t written = ::write(fd, token.data() + offset, token.size() - offset);
        if (written < 0 && errno == EINTR) {
          continue;
        }
        if (written <= 0) {
          ok = false;
          break;
        }
        offset += static_cast<std::size_t>(written);
      }

      if (ok && ::fsync(fd) != 0) {
        ok = false;
      }
      if (::close(fd) != 0) {
        ok = false;
      }

      if (!ok || offset != token.size()) {
        std::error_code ignored;
        std::filesystem::remove(temporary, ignored);
        return false;
      }

      std::error_code rename_error;
      std::filesystem::rename(temporary, path, rename_error);
      if (rename_error) {
        std::error_code ignored;
        std::filesystem::remove(temporary, ignored);
        return false;
      }
      return true;
    }

    void remove_file_if_owned_locked() {
      if (g_owns_file && !g_published_path.empty()) {
        std::error_code ignored;
        std::filesystem::remove(g_published_path, ignored);
      }
      g_published_path.clear();
      g_owns_file = false;
    }
  }  // namespace

  std::filesystem::path token_path() {
    if (const char *override_path = std::getenv("MIZAR_LOCAL_TOKEN_FILE");
        override_path != nullptr && override_path[0] != '\0') {
      return std::filesystem::path {override_path};
    }
    if (!config::sunshine.config_file.empty()) {
      const std::filesystem::path configured {config::sunshine.config_file};
      if (configured.has_parent_path() && !configured.parent_path().empty()) {
        return configured.parent_path() / kTokenFileName;
      }
    }
    const auto appdata = platf::appdata();
    if (!appdata.empty()) {
      return appdata / kTokenFileName;
    }
    return std::filesystem::current_path() / kTokenFileName;
  }

  bool initialize() {
    bool ok = false;
    {
      std::lock_guard lock(g_token_mutex);

      const auto prev_path = g_owns_file ? g_published_path : std::filesystem::path {};
      cleanse_token_locked();

      std::array<unsigned char, kTokenBytes> random_bytes {};
      if (RAND_bytes(random_bytes.data(), static_cast<int>(random_bytes.size())) != 1) {
        OPENSSL_cleanse(random_bytes.data(), random_bytes.size());
        remove_file_if_owned_locked();
        BOOST_LOG(error) << "Could not generate the local Web UI authentication token"sv;
      } else {
        std::string token = hex_encode_lower(random_bytes.data(), random_bytes.size());
        OPENSSL_cleanse(random_bytes.data(), random_bytes.size());

        const auto path = token_path();
        const auto parent = path.parent_path();
        std::error_code dir_error;
        if (!parent.empty()) {
          std::filesystem::create_directories(parent, dir_error);
        }
        if (dir_error || !write_token_file_atomic(path, token)) {
          OPENSSL_cleanse(token.data(), token.size());
          remove_file_if_owned_locked();
          BOOST_LOG(error) << "Could not publish the local Web UI authentication token file"sv;
        } else {
          if (!prev_path.empty() && prev_path != path) {
            std::error_code ignored;
            std::filesystem::remove(prev_path, ignored);
          }

          g_current_token = std::move(token);
          g_published_path = path;
          g_owns_file = true;
          ++g_token_generation;
          ok = true;
        }
      }
    }
#ifdef __APPLE__
    local_control::notify_state_changed();
#endif
    return ok;
  }

  bool is_initialized() {
    std::lock_guard lock(g_token_mutex);
    return !g_current_token.empty();
  }

  std::uint64_t generation() {
    std::lock_guard lock(g_token_mutex);
    return g_token_generation;
  }

  std::string current_path() {
    std::lock_guard lock(g_token_mutex);
    if (!g_owns_file || g_published_path.empty()) {
      return {};
    }
    return g_published_path.string();
  }

  bool matches(const std::string_view candidate) {
    std::lock_guard lock(g_token_mutex);
    if (g_current_token.empty() || candidate.size() != g_current_token.size()) {
      return false;
    }
    return CRYPTO_memcmp(candidate.data(), g_current_token.data(), g_current_token.size()) == 0;
  }

  std::string redact(const std::string_view text) {
    std::string token_copy;
    {
      std::lock_guard lock(g_token_mutex);
      token_copy = g_current_token;
    }
    if (token_copy.empty() || text.find(token_copy) == std::string_view::npos) {
      return std::string {text};
    }

    std::string out;
    out.reserve(text.size());
    std::size_t pos = 0;
    while (pos < text.size()) {
      const auto found = text.find(token_copy, pos);
      if (found == std::string_view::npos) {
        out.append(text.substr(pos));
        break;
      }
      out.append(text.substr(pos, found - pos));
      out.append("[REDACTED]"sv);
      pos = found + token_copy.size();
    }
    OPENSSL_cleanse(token_copy.data(), token_copy.size());
    return out;
  }

  void cleanup() {
    {
      std::lock_guard lock(g_token_mutex);
      cleanse_token_locked();
      remove_file_if_owned_locked();
    }
#ifdef __APPLE__
    local_control::notify_state_changed();
#endif
  }
}  // namespace confighttp::local_auth_token
