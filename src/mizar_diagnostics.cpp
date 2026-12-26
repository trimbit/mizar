/**
 * @file src/mizar_diagnostics.cpp
 * @brief Mizar-specific non-realtime diagnostics, endpoint discovery, log redaction,
 *        and host health checks.
 */

// standard includes
#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <deque>
#include <filesystem>
#include <format>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <mutex>
#include <optional>
#include <regex>
#include <set>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

#ifndef _WIN32
  #include <arpa/inet.h>
  #include <ifaddrs.h>
  #include <net/if.h>
  #include <netinet/in.h>
  #include <sys/socket.h>
  #include <sys/stat.h>
  #include <unistd.h>
#endif

#ifdef __APPLE__
  #include <libproc.h>
  #include <mach-o/dyld.h>
  #include <sys/proc_info.h>
#endif

// lib includes
#include <boost/algorithm/string.hpp>
#include <boost/asio/ip/address.hpp>

// local includes
#include "config.h"
#include "confighttp.h"
#include "file_handler.h"
#include "httpcommon.h"
#include "local_auth_token.h"
#include "mizar_build_version.h"
#include "mizar_diagnostics.h"
#include "network.h"
#include "nvhttp.h"
#include "platform/common.h"
#ifdef __APPLE__
  #include "platform/macos/misc.h"
#endif
#include "rtsp.h"
#include "stream.h"
#include "utility.h"
#include "video.h"
#include "webrtc/webrtc_protocol.h"
#include "webrtc_transport.h"

namespace fs = std::filesystem;
using namespace std::literals;

namespace mizar_diagnostics {
  namespace {
    std::string format_url_host(const std::string &address) {
      return address.find(':') == std::string::npos ? address : '[' + address + ']';
    }

    nlohmann::json make_endpoint_entry(
      std::string name,
      std::string kind,
      std::string address,
      std::uint16_t web_port,
      bool is_primary
    ) {
      const std::string host = format_url_host(address);
      const std::string base = std::format("https://{}:{}", host, web_port);
      return nlohmann::json {
        {"name", std::move(name)},
        {"kind", std::move(kind)},
        {"address", std::move(address)},
        {"adminUrl", base + "/"},
        {"playUrl", base + "/play"},
        {"isPrimary", is_primary},
      };
    }

    bool is_tailscale_ipv4(const boost::asio::ip::address_v4::bytes_type &bytes) {
      // CGNAT 100.64.0.0/10 used by Tailscale.
      return bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;
    }

    bool is_vpn_interface_name(std::string_view ifname) {
      for (const auto prefix : {"utun"sv, "tun"sv, "tap"sv, "ppp"sv, "wg"sv, "ipsec"sv}) {
        if (ifname.starts_with(prefix)) {
          return true;
        }
      }
      return false;
    }

    bool is_regular_readable_file(const std::string &path) {
      if (path.empty()) {
        return false;
      }
      std::error_code ec;
      const fs::path p(path);
      if (!fs::exists(p, ec) || ec || !fs::is_regular_file(p, ec) || ec) {
        return false;
      }
      return ::access(path.c_str(), R_OK) == 0;
    }

    std::optional<fs::path> find_sibling_vd_helper() {
#ifdef __APPLE__
      uint32_t size = 0;
      _NSGetExecutablePath(nullptr, &size);
      if (size == 0) {
        return std::nullopt;
      }
      std::string buf(size, '\0');
      if (_NSGetExecutablePath(buf.data(), &size) != 0) {
        return std::nullopt;
      }
      std::error_code ec;
      const auto exe_path = fs::weakly_canonical(fs::path(buf.c_str()), ec);
      if (ec) {
        return std::nullopt;
      }
      const auto helper_path = exe_path.parent_path() / "vd_helper";
      if (fs::exists(helper_path, ec) && !ec && ::access(helper_path.c_str(), X_OK) == 0) {
        return helper_path;
      }
#endif
      return std::nullopt;
    }

    nlohmann::json make_doctor_check(
      std::string id,
      std::string category,
      std::string status,
      std::string title,
      std::string detail,
      std::string remediation = {}
    ) {
      return nlohmann::json {
        {"id", std::move(id)},
        {"category", std::move(category)},
        {"status", std::move(status)},
        {"title", std::move(title)},
        {"detail", std::move(detail)},
        {"remediation", std::move(remediation)},
      };
    }

    // Only inspect this process's descriptors. A bound socket says nothing about
    // a client's route, firewall, NAT or ability to authenticate.
    using listener_map_t = std::map<std::pair<int, std::uint16_t>, std::set<std::string>>;

    std::optional<listener_map_t> local_listeners() {
#ifdef __APPLE__
      const auto pid = ::getpid();
      const int bytes = ::proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nullptr, 0);
      if (bytes <= 0) return std::nullopt;
      std::vector<proc_fdinfo> fds(bytes / sizeof(proc_fdinfo) + 32);
      const int used = ::proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds.data(), static_cast<int>(fds.size() * sizeof(proc_fdinfo)));
      if (used <= 0 || static_cast<std::size_t>(used) >= fds.size() * sizeof(proc_fdinfo)) return std::nullopt;
      fds.resize(used / sizeof(proc_fdinfo));
      listener_map_t sockets;
      for (const auto &fd : fds) {
        if (fd.proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        // Darwin exposes the listen state via libproc. SO_ACCEPTCONN may return ENOPROTOOPT.
        socket_fdinfo info {};
        if (::proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info)) != sizeof(info)) continue;
        const int type = info.psi.soi_type;
        if (type == SOCK_STREAM) {
          if (info.psi.soi_kind != SOCKINFO_TCP || info.psi.soi_proto.pri_tcp.tcpsi_state != TSI_S_LISTEN) continue;
        } else if (type != SOCK_DGRAM) {
          continue;
        }
        sockaddr_storage address {};
        socklen_t size = sizeof(address);
        if (::getsockname(fd.proc_fd, reinterpret_cast<sockaddr *>(&address), &size)) continue;
        const bool ipv4 = address.ss_family == AF_INET;
        if (!ipv4 && address.ss_family != AF_INET6) continue;
        const auto *v4 = reinterpret_cast<const sockaddr_in *>(&address);
        const auto *v6 = reinterpret_cast<const sockaddr_in6 *>(&address);
        const auto port = ntohs(ipv4 ? v4->sin_port : v6->sin6_port);
        char host[INET6_ADDRSTRLEN];
        const void *ip = ipv4 ? static_cast<const void *>(&v4->sin_addr) : static_cast<const void *>(&v6->sin6_addr);
        if (port && ::inet_ntop(address.ss_family, ip, host, sizeof(host))) sockets[{type, port}].insert(host);
      }
      return sockets;
#else
      return std::nullopt;
#endif
    }

    nlohmann::json doctor_network(nlohmann::json &checks, const nlohmann::json &endpoints, const std::string &bind) {
      const auto sockets = local_listeners();
      auto listeners = nlohmann::json::array();
      int missing = 0;
      const auto add = [&](const char *service, int type, std::uint16_t port) {
        const auto key = std::make_pair(type, port);
        const auto addresses = sockets && sockets->contains(key) ? sockets->at(key) : std::set<std::string> {};
        const bool tcp = type == SOCK_STREAM;
        if (sockets && tcp && addresses.empty()) ++missing;
        listeners.push_back({
          {"service", service}, {"transport", tcp ? "TCP" : "UDP"}, {"port", port}, {"addresses", addresses},
          {"state", !sockets ? "unknown" : !addresses.empty() ? "bound" : tcp ? "missing" : "idle"},
        });
      };
      add("web", SOCK_STREAM, net::map_port(confighttp::PORT_HTTPS));
      add("moonlight", SOCK_STREAM, net::map_port(nvhttp::PORT_HTTP));
      add("moonlightTls", SOCK_STREAM, net::map_port(nvhttp::PORT_HTTPS));
      add("rtsp", SOCK_STREAM, net::map_port(rtsp_stream::RTSP_SETUP_PORT));
      add("video", SOCK_DGRAM, net::map_port(stream::VIDEO_STREAM_PORT));
      add("control", SOCK_DGRAM, net::map_port(stream::CONTROL_PORT));
      add("audio", SOCK_DGRAM, net::map_port(stream::AUDIO_STREAM_PORT));
      add("microphone", SOCK_DGRAM, net::map_port(stream::MIC_STREAM_PORT));
      checks.push_back(make_doctor_check(
        "network.listeners", "network", !sockets || missing ? "warn" : "pass", "Local TCP listeners",
        !sockets ? "Listener state is unavailable." : std::format("Missing TCP listeners: {}", missing),
        "Check the bind address and port conflicts. UDP ports can stay idle until streaming starts."
      ));

      int stun = 0, turn = 0, authenticated = 0;
      for (const auto &server : webrtc::configured_ice_servers()) {
        if (server.is_turn) {
          ++turn;
          if (!server.username.empty() && !server.credential.empty()) ++authenticated;
        } else {
          ++stun;
        }
      }
      const auto &range = config::stream.webrtc_port_range;
      const auto parsed = webrtc::parse_port_range(range);
      const bool invalid = (!range.empty() && !parsed) || (!config::stream.webrtc_ice_servers.empty() && !stun && !turn);
      checks.push_back(make_doctor_check(
        "network.ice", "network", invalid ? "warn" : "pass", "WebRTC ICE configuration",
        std::format("STUN={}, TURN={}, authenticated={}", stun, turn, authenticated),
        "Check the ICE server URLs and UDP port range in network settings."
      ));
      return {
        {"bind", bind}, {"interfaces", endpoints}, {"listeners", std::move(listeners)},
        {"ice", {
          {"stun", stun}, {"turn", turn}, {"authenticated", authenticated},
          {"udpRange", parsed ? std::format("{}-{}", parsed->begin, parsed->end) : range.empty() ? "auto" : "invalid"},
        }},
      };
    }
  }  // namespace

  nlohmann::json discover_endpoints(std::uint16_t web_port) {
    nlohmann::json endpoints = nlohmann::json::array();
    endpoints.push_back(make_endpoint_entry("localhost", "loopback", "127.0.0.1", web_port, false));

#ifndef _WIN32
    std::set<std::string> seen {"127.0.0.1", "::1"};
    struct ifaddrs *raw_ifaddrs = nullptr;
    if (::getifaddrs(&raw_ifaddrs) == 0 && raw_ifaddrs != nullptr) {
      auto guard = util::fail_guard([raw_ifaddrs]() {
        ::freeifaddrs(raw_ifaddrs);
      });
      for (struct ifaddrs *ifa = raw_ifaddrs; ifa != nullptr; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || !ifa->ifa_name) {
          continue;
        }
        if ((ifa->ifa_flags & IFF_UP) == 0 || (ifa->ifa_flags & IFF_LOOPBACK) != 0) {
          continue;
        }
        const int family = ifa->ifa_addr->sa_family;
        if (family != AF_INET && family != AF_INET6) {
          continue;
        }
        char buf[INET6_ADDRSTRLEN] = {};
        const void *src = family == AF_INET ?
                            static_cast<const void *>(&reinterpret_cast<struct sockaddr_in *>(ifa->ifa_addr)->sin_addr) :
                            static_cast<const void *>(&reinterpret_cast<struct sockaddr_in6 *>(ifa->ifa_addr)->sin6_addr);
        if (!::inet_ntop(family, src, buf, sizeof(buf))) {
          continue;
        }
        const std::string addr_str(buf);
        if (addr_str.empty() || seen.contains(addr_str)) {
          continue;
        }
        boost::system::error_code ec;
        const auto addr = boost::asio::ip::make_address(addr_str, ec);
        if (ec) {
          continue;
        }
        const std::string ifname(ifa->ifa_name);
        std::string kind;
        if (addr.is_v4()) {
          const auto bytes = addr.to_v4().to_bytes();
          if (bytes[0] == 169 && bytes[1] == 254) {
            continue;  // link-local
          }
          if (is_tailscale_ipv4(bytes)) {
            kind = "tailscale";
          } else if (is_vpn_interface_name(ifname)) {
            kind = "vpn";
          } else {
            kind = "lan";
          }
        } else {
          const auto v6 = addr.to_v6();
          if (v6.is_link_local() || v6.is_multicast() || v6.is_unspecified()) {
            continue;
          }
          std::string lower_addr = addr_str;
          boost::algorithm::to_lower(lower_addr);
          if (lower_addr.starts_with("fd7a:115c:a1e0:"sv)) {
            kind = "tailscale";
          } else if (is_vpn_interface_name(ifname)) {
            kind = "vpn";
          } else {
            kind = "ipv6";
          }
        }
        seen.insert(addr_str);
        endpoints.push_back(make_endpoint_entry(ifname, std::move(kind), addr_str, web_port, false));
      }
    }
#endif

    // Prefer primary en* LAN IPv4, then any LAN IPv4, then Tailscale, then VPN, then loopback.
    int primary_idx = 0;
    int best_score = 0;
    for (std::size_t i = 0; i < endpoints.size(); ++i) {
      const auto &ep = endpoints[i];
      const std::string kind = ep.value("kind", std::string {});
      const std::string name = ep.value("name", std::string {});
      const std::string address = ep.value("address", std::string {});
      const bool is_v4 = address.find(':') == std::string::npos;
      int score = 0;
      if (kind == "lan" && is_v4 && name.starts_with("en")) {
        score = 50;
      } else if (kind == "lan" && is_v4) {
        score = 40;
      } else if (kind == "tailscale" && is_v4) {
        score = 30;
      } else if (kind == "vpn" && is_v4) {
        score = 20;
      } else if (kind == "loopback") {
        score = 10;
      }
      if (score > best_score) {
        best_score = score;
        primary_idx = static_cast<int>(i);
      }
    }
    if (!endpoints.empty()) {
      endpoints[static_cast<std::size_t>(primary_idx)]["isPrimary"] = true;
    }
    return endpoints;
  }

  std::vector<std::string> read_log_lines_tail(const std::string &path, std::size_t max_lines) {
    std::vector<std::string> out;
    if (path.empty() || max_lines == 0) {
      return out;
    }
    std::ifstream file(path, std::ios::binary);
    if (!file) {
      return out;
    }
    std::deque<std::string> ring;
    std::string line;
    while (std::getline(file, line)) {
      if (!line.empty() && line.back() == '\r') {
        line.pop_back();
      }
      ring.push_back(std::move(line));
      if (ring.size() > max_lines) {
        ring.pop_front();
      }
    }
    out.assign(std::make_move_iterator(ring.begin()), std::make_move_iterator(ring.end()));
    return out;
  }

  std::vector<std::string> read_log_lines_between(const std::string &path, std::int64_t from_ms, std::int64_t until_ms, std::size_t max_lines) {
    // Log lines start with "[2026-12-31 23:59:59.999]" in local time, which sorts as text.
    const auto stamp = [](std::int64_t ms) {
      const auto seconds = static_cast<std::time_t>(ms / 1000);
      std::tm local {};
      localtime_r(&seconds, &local);
      char text[32] {};
      std::strftime(text, sizeof(text), "%Y-%m-%d %H:%M:%S", &local);
      // Not the array itself: the libc++ of Xcode 16 would also print the zero bytes after the text.
      return std::format("{}.{:03}", std::string_view {text}, ms % 1000);
    };
    if (from_ms < 0 || until_ms < from_ms || max_lines < 3) {
      return {};
    }
    const auto from = stamp(from_ms);
    const auto until = stamp(until_ms);
    // How a stream started and how it ended matter most, so a long one loses its middle.
    const std::size_t head_size = max_lines / 2;
    const std::size_t tail_size = max_lines - head_size - 1;
    std::vector<std::string> out;
    std::deque<std::string> tail;
    std::size_t omitted = 0;
    std::ifstream file(path, std::ios::binary);
    std::string line;
    bool inside = false;
    while (std::getline(file, line)) {
      if (line.size() > 24 && line[0] == '[' && line[24] == ']') {
        const auto time = std::string_view(line).substr(1, 23);
        inside = time >= from && time <= until;
      }
      if (!inside) {
        continue;
      }
      if (line.ends_with('\r')) {
        line.pop_back();
      }
      if (out.size() < head_size) {
        out.push_back(std::move(line));
        continue;
      }
      tail.push_back(std::move(line));
      if (tail.size() > tail_size) {
        tail.pop_front();
        ++omitted;
      }
    }
    if (omitted) {
      out.push_back(std::format("... {} lines left out ...", omitted));
    }
    out.insert(out.end(), std::make_move_iterator(tail.begin()), std::make_move_iterator(tail.end()));
    return out;
  }

  std::filesystem::path crash_report_dir() {
#ifdef __APPLE__
    if (const char *home = std::getenv("HOME"); home != nullptr && *home != '\0') {
      return std::filesystem::path(home) / "Library/Logs/DiagnosticReports";
    }
#endif
    return {};
  }

  nlohmann::json recent_crashes(const std::filesystem::path &directory, std::size_t max_reports) {
    namespace fs = std::filesystem;
    constexpr std::size_t max_frames = 16;

    std::error_code ec;
    std::vector<std::pair<fs::file_time_type, fs::path>> reports;
    for (const auto &entry : fs::directory_iterator(directory, ec)) {
      const auto name = entry.path().filename().string();
      const bool ours = name.starts_with("mizar-core-") || name.starts_with("Mizar-") || name.starts_with("vd_helper-");
      if (ours && name.ends_with(".ips")) {
        reports.emplace_back(entry.last_write_time(ec), entry.path());
      }
    }
    std::ranges::sort(reports, std::greater {});

    auto out = nlohmann::json::array();
    for (const auto &[written, path] : reports) {
      if (out.size() >= max_reports) {
        break;
      }
      try {
        // An .ips file is one line of JSON metadata followed by the JSON report.
        std::ifstream file(path, std::ios::binary);
        std::string header_line;
        std::getline(file, header_line);
        const auto header = nlohmann::json::parse(header_line);
        const auto report = nlohmann::json::parse(file);
        const auto &exception = report.at("exception");

        auto frames = nlohmann::json::array();
        for (const auto &frame : report.at("threads").at(report.at("faultingThread").get<std::size_t>()).at("frames")) {
          if (frames.size() >= max_frames) {
            break;
          }
          frames.push_back(frame.value("symbol", std::format("+0x{:x}", frame.at("imageOffset").get<std::uint64_t>())));
        }

        const auto age = std::chrono::duration_cast<std::chrono::seconds>(fs::file_time_type::clock::now() - written);
        out.push_back({
          {"file", path.filename().string()},
          {"process", header.at("app_name").get<std::string>()},
          {"version", header.value("app_version", "")},
          {"timestamp", header.at("timestamp").get<std::string>()},
          {"ageSeconds", age.count()},
          {"exception", exception.value("type", "")},
          {"signal", exception.value("signal", "")},
          {"detail", exception.value("subtype", "")},
          {"frames", std::move(frames)},
        });
      } catch (const nlohmann::json::exception &) {
        // Half-written or in an unknown format; the other reports are still useful.
      }
    }
    return out;
  }

  std::string redact_home_path(std::string_view text) {
    std::string out(text);
    if (const char *home = std::getenv("HOME"); home != nullptr && std::strlen(home) > 1) {
      const std::string_view home_sv(home);
      std::size_t pos = 0;
      while ((pos = out.find(home_sv, pos)) != std::string::npos) {
        out.replace(pos, home_sv.size(), "~");
        pos += 1;
      }
    }
    return out;
  }

  std::string redact_diagnostic_text(std::string_view text) {
    std::string out = confighttp::local_auth_token::redact(text);
    out = redact_home_path(out);
    // Keep the useful prefix, but never guess where a quoted value or header ends.
    static const std::regex secret(
      R"((password|passwd|secret|token|authorization|cookie|credential|api[_-]?key|pkey|private[_-]?key|salt|mizar_session|webrtc_ice_servers)["']?\s*[:=]|\bbearer\s+|\b(https?://|(?:stun|turn)s?:)[^\s/]*@)",
      std::regex::ECMAScript | std::regex::icase
    );
    std::smatch match;
    if (std::regex_search(out, match, secret)) {
      out.replace(match.position(), std::string::npos, "[REDACTED]");
    }
    return out;
  }

  bool is_sensitive_diagnostic_config_key(std::string_view key) {
    std::string lower(key);
    boost::algorithm::to_lower(lower);
    for (const auto needle : {"password"sv, "passwd"sv, "salt"sv, "secret"sv, "token"sv, "pkey"sv, "private_key"sv,
                              "cookie"sv, "credential"sv, "auth"sv, "api_key"sv, "apikey"sv, "webrtc_ice_servers"sv}) {
      if (lower.find(needle) != std::string::npos) {
        return true;
      }
    }
    return false;
  }

  nlohmann::json redact_config_for_diagnostics(std::string_view secret_mask) {
    nlohmann::json out = nlohmann::json::object();
    std::unordered_map<std::string, std::string> vars;
    {
      std::lock_guard<std::mutex> lock(config::config_file_mutex());
      vars = config::parse_config(file_handler::read_file(config::sunshine.config_file.c_str()));
    }
    for (const auto &[k, v] : vars) {
      if (is_sensitive_diagnostic_config_key(k)) {
        out[k] = std::string(secret_mask);
      } else {
        out[k] = redact_diagnostic_text(v);
      }
    }
    return out;
  }

  nlohmann::json build_doctor_report(
    std::int64_t uptime_sec,
    std::string generated_at_iso,
    bool has_loopback_companion
  ) {
    nlohmann::json checks = nlohmann::json::array();

    const bool creds_ok = !http::get_user_creds().username.empty();
    checks.push_back(make_doctor_check(
      "security.credentials",
      "security",
      creds_ok ? "pass" : "warn",
      "Remote administrator credentials",
      creds_ok
        ? "Remote administrator credentials are configured for browser login and /play."
        : "Local console is protected by local-auth.token; remote browser access is disabled until remote credentials are configured.",
      creds_ok ? "" : "Configure remote administrator credentials in Settings -> Security to enable LAN or remote browser access."
    ));

    const std::string token_file = confighttp::local_auth_token::current_path();
    if (!confighttp::local_auth_token::is_initialized() || token_file.empty()) {
      checks.push_back(make_doctor_check(
        "security.local_token",
        "security",
        "warn",
        "Local loopback auth token",
        "Local authentication token is not currently active.",
        "Ensure Mizar can write local-auth.token inside its configuration directory."
      ));
    } else {
#ifndef _WIN32
      struct stat st {};
      const bool stat_ok = (::stat(token_file.c_str(), &st) == 0);
      const mode_t mode = stat_ok ? (st.st_mode & 0777) : 0;
      const bool mode_ok = stat_ok && S_ISREG(st.st_mode) && mode == 0600;
      checks.push_back(make_doctor_check(
        "security.local_token",
        "security",
        mode_ok ? "pass" : "fail",
        "Local loopback auth token",
        mode_ok ? "Active with owner-only permissions (0600)." : "Token file permissions are not 0600 or file is missing.",
        mode_ok ? "" : "Restart Mizar so it can regenerate local-auth.token with 0600 permissions."
      ));
#else
      checks.push_back(make_doctor_check("security.local_token", "security", "pass", "Local loopback auth token", "Active.", ""));
#endif
    }

    const bool wan_ui = (http::origin_web_ui_allowed == net::WAN);
    checks.push_back(make_doctor_check(
      "security.origin_policy",
      "security",
      wan_ui ? "warn" : "pass",
      "Web UI origin access policy",
      std::string("origin_web_ui_allowed is set to '") + std::string(net::to_enum_string(http::origin_web_ui_allowed)) + "'.",
      wan_ui ? "Restrict origin_web_ui_allowed to 'lan' or 'pc' unless remote HTTPS access is intentionally required." : ""
    ));

    const bool custom_tls_configured = !config::nvhttp.web_cert.empty() || !config::nvhttp.web_pkey.empty();
    if (custom_tls_configured) {
      const bool custom_tls_ok = is_regular_readable_file(config::nvhttp.web_cert) && is_regular_readable_file(config::nvhttp.web_pkey);
      checks.push_back(make_doctor_check(
        "security.tls_cert",
        "security",
        custom_tls_ok ? "pass" : "warn",
        "Custom Web UI TLS certificate",
        custom_tls_ok ? "Custom SNI certificate and private key are readable." : "Custom web_cert or web_pkey is missing or unreadable; falling back to default self-signed cert.",
        custom_tls_ok ? "" : "Verify web_cert and web_pkey paths in settings."
      ));
    } else {
      const bool default_tls_ok = is_regular_readable_file(config::nvhttp.cert) && is_regular_readable_file(config::nvhttp.pkey);
      checks.push_back(make_doctor_check(
        "security.tls_cert",
        "security",
        default_tls_ok ? "pass" : "fail",
        "Host TLS certificate",
        default_tls_ok ? "Default TLS certificate and key are present." : "Default TLS certificate or key is missing.",
        default_tls_ok ? "" : "Restart Mizar to regenerate TLS credentials."
      ));
    }

#ifdef __APPLE__
    const bool screen_ok = platf::is_screen_capture_allowed();
    checks.push_back(make_doctor_check(
      "permissions.screen_recording",
      "permissions",
      screen_ok ? "pass" : "fail",
      "Screen Recording permission",
      screen_ok ? "Screen Recording permission is granted." : "Screen Recording permission is not granted.",
      screen_ok ? "" : "Enable Mizar in System Settings -> Privacy & Security -> Screen Recording and restart."
    ));
#endif

    const auto displays = platf::display_names(platf::mem_type_e::unknown);
    checks.push_back(make_doctor_check(
      "capture.displays",
      "capture",
      displays.empty() ? "warn" : "pass",
      "Display enumeration",
      displays.empty() ? "No active displays detected." : std::format("{} display(s) detected.", displays.size()),
      displays.empty() ? "Connect a display or enable virtual display support." : ""
    ));

    const auto vd_helper = find_sibling_vd_helper();
    checks.push_back(make_doctor_check(
      "vdd.helper",
      "capture",
      vd_helper.has_value() ? "pass" : "warn",
      "Virtual display helper",
      vd_helper.has_value() ? "vd_helper binary is present and executable." : "vd_helper was not found beside the running executable.",
      vd_helper.has_value() ? "" : "Rebuild or reinstall Mizar.app so vd_helper is bundled alongside mizar-core."
    ));

    const auto encoder = video::encoder_status();
    const bool ready = encoder.state == "ready";
    checks.push_back(make_doctor_check(
      "encoder.hardware",
      "encoder",
      ready ? "pass" : encoder.state == "pending" ? "warn" : "fail",
      "Video encoder capabilities",
      ready ? std::format("encoder={}, H.264=available, HEVC={}, AV1={}", encoder.name,
                          encoder.hevc_mode >= 2 ? "enabled" : "disabled", encoder.av1_mode >= 2 ? "enabled" : "disabled") :
      encoder.state == "display" ? "No active display." :
      encoder.state == "pending" ? "Encoder probe pending." : "No usable display or encoder.",
      ready ? "" : "Check for an active display and Screen Recording access, then check the encoder settings."
    ));

    checks.push_back(make_doctor_check(
      "audio.streaming",
      "audio",
      config::audio.stream ? "pass" : "warn",
      "Audio streaming",
      std::format(
        "system_audio={}, microphone_redirect={}",
        config::audio.stream ? "enabled" : "disabled",
        config::audio.stream_mic ? "enabled" : "disabled"
      ),
      config::audio.stream ? "" : "Enable audio streaming in settings if remote audio is desired."
    ));

    const std::uint16_t web_port = net::map_port(confighttp::PORT_HTTPS);
    const std::uint16_t https_port = net::map_port(nvhttp::PORT_HTTPS);
    const std::uint16_t rtsp_port = net::map_port(rtsp_stream::RTSP_SETUP_PORT);
    const bool ports_ok = web_port >= 1024 && https_port >= 1024 && rtsp_port >= 1024;
    const std::string bind_addr = net::get_bind_address(net::af_from_enum_string(config::sunshine.address_family));
    checks.push_back(make_doctor_check(
      "network.ports",
      "network",
      ports_ok ? "pass" : "warn",
      "Streaming and Web UI ports",
      std::format(
        "web={}, nvhttp_https={}, rtsp={}, bind={}{}",
        web_port,
        https_port,
        rtsp_port,
        bind_addr,
        has_loopback_companion ? " (+ loopback 127.0.0.1 companion)" : ""
      ),
      ports_ok ? "" : "Choose a base port >= 1029 so all mapped ports remain above 1023."
    ));

    const auto endpoints = discover_endpoints(web_port);
    auto network = doctor_network(checks, endpoints, bind_addr);
    const bool has_non_loopback = std::any_of(endpoints.begin(), endpoints.end(), [](const nlohmann::json &ep) {
      return ep.value("kind", std::string {}) != "loopback";
    });
    checks.push_back(make_doctor_check(
      "network.endpoints",
      "network",
      has_non_loopback ? "pass" : "warn",
      "Reachable network interfaces",
      std::format("{} endpoint(s) discovered.", endpoints.size()),
      has_non_loopback ? "" : "Connect to Wi-Fi, Ethernet, or Tailscale to stream from other devices."
    ));

    const bool wan_unencrypted = config::stream.wan_encryption_mode == config::ENCRYPTION_MODE_NEVER;
    checks.push_back(make_doctor_check(
      "network.encryption",
      "network",
      wan_unencrypted ? "warn" : "pass",
      "Stream encryption",
      std::format("lan_encryption_mode={}, wan_encryption_mode={}", config::stream.lan_encryption_mode, config::stream.wan_encryption_mode),
      wan_unencrypted ? "Set wan_encryption_mode to opportunistic or mandatory for safer remote streaming. Not needed if your remote connection already uses an encrypted tunnel (e.g., Tailscale, WireGuard, or VPN)." : ""
    ));

    const fs::path config_dir = !config::sunshine.config_file.empty() && fs::path(config::sunshine.config_file).has_parent_path() ?
                                  fs::path(config::sunshine.config_file).parent_path() :
                                  platf::appdata();
    std::error_code ec;
    const auto space = fs::space(config_dir, ec);
    const bool dir_writable = !config_dir.empty() && ::access(config_dir.c_str(), W_OK) == 0;
    if (!dir_writable) {
      checks.push_back(make_doctor_check(
        "storage.config_dir",
        "storage",
        "fail",
        "Configuration directory storage",
        "Configuration directory is not writable.",
        "Check filesystem ownership and permissions on the Mizar config directory."
      ));
    } else if (!ec) {
      constexpr std::uint64_t kMiB = 1024ULL * 1024ULL;
      const std::uint64_t free_mb = space.available / kMiB;
      const std::string st = free_mb < 256 ? "fail" : (free_mb < 1024 ? "warn" : "pass");
      checks.push_back(make_doctor_check(
        "storage.config_dir",
        "storage",
        st,
        "Configuration directory storage",
        std::format("{} MiB free and writable.", free_mb),
        st == "pass" ? "" : "Free up disk space to avoid config or log write failures."
      ));
    } else {
      checks.push_back(make_doctor_check(
        "storage.config_dir",
        "storage",
        "pass",
        "Configuration directory storage",
        "Configuration directory is writable.",
        ""
      ));
    }

    const auto log_tail = read_log_lines_tail(config::sunshine.log_file, 200);
    int fatal_count = 0;
    for (const auto &line : log_tail) {
      if (line.find("Fatal:") != std::string::npos) {
        ++fatal_count;
      }
    }
    checks.push_back(make_doctor_check(
      "storage.log_file",
      "storage",
      fatal_count > 0 ? "warn" : "pass",
      "Runtime log health",
      config::sunshine.log_file.empty() ?
        "File logging is disabled." :
        std::format("{} recent line(s) checked, {} fatal entry/entries.", log_tail.size(), fatal_count),
      fatal_count > 0 ? "Inspect recent errors in the Logs view." : ""
    ));

    const auto crashes = recent_crashes(crash_report_dir(), 1);
    const bool crashed_today = !crashes.empty() && crashes[0].at("ageSeconds").get<std::int64_t>() < 24 * 60 * 60;
    checks.push_back(make_doctor_check(
      "host.recent_crash",
      "host",
      crashed_today ? "warn" : "pass",
      "Recent crashes",
      crashed_today ?
        std::format("{} crashed at {}.", crashes[0].at("process").get<std::string>(), crashes[0].at("timestamp").get<std::string>().substr(0, 19)) :
        "No crash in the last 24 hours.",
      crashed_today ? "Export diagnostics; the file includes the crash summary and the previous log." : ""
    ));

    const bool apps_ok = is_regular_readable_file(config::stream.file_apps);
    checks.push_back(make_doctor_check(
      "host.config_files",
      "host",
      apps_ok ? "pass" : "warn",
      "Application catalog",
      apps_ok ? "apps.json is present and readable." : "apps.json could not be read.",
      apps_ok ? "" : "Open Apps or restart Mizar to initialize apps.json."
    ));

    const auto paired = nvhttp::get_all_clients();
    const std::size_t paired_count = paired.is_array() ? paired.size() : 0;
    checks.push_back(make_doctor_check(
      "host.runtime",
      "host",
      "pass",
      "Host runtime summary",
      std::format(
        "Mizar {}, uptime {}s, {} paired device(s), {} active session(s).",
        PROJECT_VERSION,
        uptime_sec,
        paired_count,
        stream::total_active_session_count()
      ),
      ""
    ));

    const bool ok = std::none_of(checks.begin(), checks.end(), [](const nlohmann::json &item) {
      return item.value("status", std::string {}) == "fail";
    });
    return nlohmann::json {
      {"ok", ok},
      {"generatedAt", std::move(generated_at_iso)},
      {"checks", std::move(checks)},
      {"network", std::move(network)},
    };
  }
}  // namespace mizar_diagnostics
