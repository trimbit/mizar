/**
 * @file file_handler.cpp
 * @brief Definitions for file handling functions.
 */

// standard includes
#include <cerrno>
#include <cstdio>
#include <filesystem>
#include <unistd.h>
#include <fstream>

// local includes
#include "file_handler.h"
#include "logging.h"
#include "utility.h"

namespace file_handler {
  std::string get_parent_directory(const std::string &path) {
    // remove any trailing path separators
    std::string trimmed_path = path;
    while (!trimmed_path.empty() && trimmed_path.back() == '/') {
      trimmed_path.pop_back();
    }

    std::filesystem::path p(trimmed_path);
    return p.parent_path().string();
  }

  bool make_directory(const std::string &path) {
    // first, check if the directory already exists
    if (std::filesystem::exists(path)) {
      return true;
    }

    return std::filesystem::create_directories(path);
  }

  std::string read_file(const char *path) {
    if (!std::filesystem::exists(path)) {
      BOOST_LOG(debug) << "Missing file: " << path;
      return {};
    }

    std::ifstream in(path);
    return std::string {(std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>()};
  }

  int write_file(const char *path, const std::string_view &contents) {
    std::ofstream out(path);

    if (!out.is_open()) {
      return -1;
    }

    out << contents;
    out.close();
    return out ? 0 : -1;
  }

  void write_file_atomic(const std::string &path, std::string_view contents) {
    std::string temp = path + ".XXXXXX";
    const int fd = ::mkstemp(temp.data());
    if (fd < 0) {
      throw std::system_error(errno, std::generic_category(), "Create temporary file");
    }
    auto cleanup = util::fail_guard([&] { ::unlink(temp.c_str()); });
    auto *out = ::fdopen(fd, "wb");
    if (!out) {
      const auto error = errno;
      ::close(fd);
      throw std::system_error(error, std::generic_category(), "Open temporary file");
    }
    const auto written = std::fwrite(contents.data(), 1, contents.size(), out);
    if (written != contents.size()) {
      const auto error = errno ? errno : EIO;
      std::fclose(out);
      throw std::system_error(error, std::generic_category(), "Write temporary file");
    }
    if (std::fflush(out) != 0 || ::fsync(::fileno(out)) != 0) {
      const auto error = errno ? errno : EIO;
      std::fclose(out);
      throw std::system_error(error, std::generic_category(), "Flush temporary file");
    }
    if (std::fclose(out) != 0) {
      throw std::system_error(errno ? errno : EIO, std::generic_category(), "Close temporary file");
    }
    std::filesystem::rename(temp, path);
    cleanup.disable();
  }
}  // namespace file_handler
