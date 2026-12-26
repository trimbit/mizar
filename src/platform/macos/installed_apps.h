/**
 * @file src/platform/macos/installed_apps.h
 * @brief Applications installed on this Mac, for adding them to the app list.
 */
#pragma once

// standard includes
#include <string>
#include <vector>

namespace platf {
  struct installed_app_t {
    std::string name;  ///< As shown in the Finder
    std::string path;  ///< The .app bundle
    bool system;  ///< Comes with macOS
  };

  /**
   * @brief List the applications in the usual folders, those the user installed first.
   */
  std::vector<installed_app_t> installed_apps();

  /**
   * @brief Icon of an application from installed_apps().
   * @return PNG data, empty for any other path.
   */
  std::string installed_app_icon(const std::string &path);
}  // namespace platf
