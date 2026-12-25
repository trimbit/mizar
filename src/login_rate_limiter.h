/**
 * @file src/login_rate_limiter.h
 * @brief Slows down password guessing per network address.
 */
#pragma once

// standard includes
#include <algorithm>
#include <chrono>
#include <mutex>
#include <string>
#include <unordered_map>

// lib includes
#include <boost/asio/ip/address.hpp>

/**
 * @brief After ten failures an address waits one minute, and twice as long after each further failure, up to 15 minutes.
 * A successful login, or a day without failures, clears the count.
 */
class login_rate_limiter_t {
public:
  using clock = std::chrono::steady_clock;

  static constexpr int free_failures = 10;
  static constexpr std::chrono::seconds first_wait {60};
  static constexpr std::chrono::seconds longest_wait {15 * 60};
  static constexpr std::chrono::hours forget_after {24};
  static constexpr std::size_t max_tracked = 256;

  /// One home or attacker usually holds a whole IPv6 /64, so its addresses share a count.
  static std::string group(const std::string &address) {
    boost::system::error_code ec;
    const auto parsed = boost::asio::ip::make_address(address, ec);
    if (ec || !parsed.is_v6() || parsed.is_loopback() || parsed.to_v6().is_link_local() || parsed.to_v6().is_v4_mapped()) {
      return address;
    }
    auto bytes = parsed.to_v6().to_bytes();
    std::fill(bytes.begin() + 8, bytes.end(), 0);
    return boost::asio::ip::address_v6(bytes).to_string() + "/64";
  }

  /// How long this address still has to wait; zero when it may try now.
  std::chrono::seconds retry_after(const std::string &address, clock::time_point now = clock::now()) {
    std::lock_guard lock(mutex_);
    const auto it = entries_.find(group(address));
    if (it == entries_.end() || it->second.blocked_until <= now) {
      return std::chrono::seconds::zero();
    }
    return std::chrono::ceil<std::chrono::seconds>(it->second.blocked_until - now);
  }

  void record_failure(const std::string &address, clock::time_point now = clock::now()) {
    std::lock_guard lock(mutex_);
    std::erase_if(entries_, [&](const auto &item) {
      return now - item.second.last_failure >= forget_after;
    });
    const auto key = group(address);
    if (entries_.size() >= max_tracked && !entries_.contains(key)) {
      entries_.erase(std::ranges::min_element(entries_, {}, [](const auto &item) {
        return item.second.last_failure;
      }));
    }
    auto &entry = entries_[key];
    entry.last_failure = now;
    if (++entry.failures >= free_failures) {
      const int doublings = std::min(entry.failures - free_failures, 8);
      entry.blocked_until = now + std::min(first_wait * (1 << doublings), longest_wait);
    }
  }

  void record_success(const std::string &address) {
    std::lock_guard lock(mutex_);
    entries_.erase(group(address));
  }

  void reset() {
    std::lock_guard lock(mutex_);
    entries_.clear();
  }

private:
  struct entry_t {
    int failures = 0;
    clock::time_point last_failure;
    clock::time_point blocked_until;
  };

  std::mutex mutex_;
  std::unordered_map<std::string, entry_t> entries_;
};
