#include "session_history.h"

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <mutex>

#include <nlohmann/json.hpp>

#include "config.h"
#include "file_handler.h"
#include "logging.h"
#include "platform/common.h"

namespace session_history {
  using json = nlohmann::json;

  namespace {
    constexpr std::size_t max_entries = 500;
    constexpr std::int64_t day_ms = 86400000;
    std::mutex history_mutex;

    std::int64_t now_ms() {
      return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
    }

    // Keep history and its retention policy in one owner-only atomic file.
    // A damaged file must never be silently overwritten with empty defaults.
    struct journal_t {
      std::filesystem::path path;
      bool enabled = true;
      int days = 7;
      std::int64_t since = 0;
      json entries = json::array();

      journal_t() {
        auto root = std::filesystem::path(config::sunshine.config_file).parent_path();
        if (root.empty()) root = platf::appdata().string();
        path = root / "session-history.json";
        if (!std::filesystem::exists(path)) return;
        std::ifstream input(path);
        const auto data = json::parse(input);
        enabled = data.at("enabled").get<bool>();
        days = data.at("retentionDays").get<int>();
        since = data.at("since").get<std::int64_t>();
        const auto &saved = data.at("entries");
        if (!saved.is_array() || days < 1 || days > 90) throw std::runtime_error("Invalid history");
        for (const auto &e : saved) {
          // Only return fields written by this version, never arbitrary JSON from disk.
          if (!e.at("averageKbps").is_null() && !e.at("averageKbps").is_number()) throw std::runtime_error("Invalid rate");
          entries.push_back({
            {"id", e.at("id").get<std::string>()}, {"deviceId", e.at("deviceId").get<std::string>()},
            {"name", e.at("name").get<std::string>()}, {"transport", e.at("transport").get<std::string>()},
            {"startedAt", e.at("startedAt").get<std::int64_t>()}, {"endedAt", e.at("endedAt").get<std::int64_t>()},
            {"durationMs", e.at("durationMs").get<std::int64_t>()}, {"width", e.at("width").get<int>()},
            {"height", e.at("height").get<int>()}, {"averageKbps", e.at("averageKbps")},
            {"reason", e.at("reason").get<std::string>()},
          });
        }
      }

      bool prune() {
        const auto count = entries.size();
        const auto cutoff = now_ms() - day_ms * days;
        auto &rows = entries.get_ref<json::array_t &>();
        std::erase_if(rows, [&](const json &e) { return !enabled || e.at("endedAt") < cutoff; });
        if (rows.size() > max_entries) rows.resize(max_entries);
        return count != entries.size();
      }

      json response() const {
        return {{"enabled", enabled}, {"retentionDays", days}, {"entries", entries}};
      }

      void save() const {
        auto data = response();
        data["since"] = since;
        file_handler::write_file_atomic(path.string(), data.dump(-1, ' ', false, json::error_handler_t::replace));
      }
    };
  }  // namespace

  const char *reason_name(end_reason reason) {
    switch (reason) {
      case end_reason::administrator: return "administrator";
      case end_reason::peer: return "peer";
      case end_reason::timeout: return "timeout";
      case end_reason::transport: return "transport";
      case end_reason::protocol: return "protocol";
      default: return "ended";
    }
  }

  void record(const record_t &entry) noexcept {
    // History must not prevent session teardown or block the media threads.
    try {
      std::lock_guard lock(history_mutex);
      journal_t journal;
      if (!journal.enabled || entry.started_ms < journal.since || entry.id.empty()) return;
      const auto ms = std::max<std::int64_t>(0, entry.duration_ms);
      const auto average = ms > 0 && entry.video_bytes ? json(8.0 * entry.video_bytes / ms) : json(nullptr);
      const json row = {
        {"id", entry.id}, {"deviceId", entry.device_id}, {"name", entry.name},
        {"transport", entry.transport}, {"startedAt", entry.started_ms}, {"endedAt", entry.started_ms + ms},
        {"durationMs", ms}, {"width", entry.width}, {"height", entry.height},
        {"averageKbps", average}, {"reason", reason_name(entry.reason)},
      };
      journal.entries.insert(journal.entries.begin(), row);
      journal.prune();
      journal.save();
    } catch (const std::exception &) {
      BOOST_LOG(warning) << "Could not write session history";
    }
  }

  json list() {
    std::lock_guard lock(history_mutex);
    journal_t journal;
    if (journal.prune()) journal.save();
    return journal.response();
  }

  json configure(bool enabled, int days) {
    if (days < 1 || days > 90) throw std::invalid_argument("Invalid retention period");
    std::lock_guard lock(history_mutex);
    journal_t journal;
    if (enabled != journal.enabled) journal.since = now_ms();
    journal.enabled = enabled;
    journal.days = days;
    journal.prune();
    journal.save();
    return journal.response();
  }
}  // namespace session_history
