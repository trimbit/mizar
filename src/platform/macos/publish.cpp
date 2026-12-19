/**
 * @file src/platform/macos/publish.cpp
 * @brief Definitions for publishing services on macOS.
 */
// platform includes
#include <dispatch/dispatch.h>
#include <dns_sd.h>

// local includes
#include "src/logging.h"
#include "src/network.h"
#include "src/nvhttp.h"
#include "src/platform/common.h"

using namespace std::literals;

namespace platf::publish {
  namespace {
    /** @brief Manages an mDNS DNSServiceRef scheduled on a dedicated serial GCD queue. */
    class deinit_t: public ::platf::deinit_t {
    public:
      deinit_t(DNSServiceRef serviceRef, dispatch_queue_t queue):
          _serviceRef(serviceRef),
          _queue(queue) {
      }

      /** @brief Deallocate the DNSServiceRef on its assigned dispatch queue per dns_sd.h contract. */
      ~deinit_t() override {
        if (_queue) {
          dispatch_sync_f(_queue, this, &deinit_t::deallocate_on_queue);
          dispatch_release(_queue);
          _queue = nullptr;
        } else if (_serviceRef) {
          DNSServiceRefDeallocate(_serviceRef);
          _serviceRef = nullptr;
          BOOST_LOG(info) << "Deregistered DNS service."sv;
        }
      }

      deinit_t(const deinit_t &) = delete;
      deinit_t &operator=(const deinit_t &) = delete;

    private:
      static void deallocate_on_queue(void *ctx) {
        auto *self = static_cast<deinit_t *>(ctx);
        if (self->_serviceRef) {
          DNSServiceRefDeallocate(self->_serviceRef);
          self->_serviceRef = nullptr;
          BOOST_LOG(info) << "Deregistered DNS service."sv;
        }
      }

      DNSServiceRef _serviceRef {nullptr};
      dispatch_queue_t _queue {nullptr};
    };

    /** @brief Callback that will be invoked when the mDNS service finishes registering our service.
     *  @param errorCode Describes whether the registration was successful.
     */
    void registrationCallback(DNSServiceRef /*serviceRef*/, DNSServiceFlags /*flags*/, DNSServiceErrorType errorCode, const char * /*name*/, const char * /*regtype*/, const char * /*domain*/, void * /*context*/) {
      if (errorCode != kDNSServiceErr_NoError) {
        BOOST_LOG(error) << "Failed to register DNS service: Error "sv << errorCode;
        return;
      }
      BOOST_LOG(info) << "Successfully registered DNS service."sv;
    }
  }  // anonymous namespace

  /**
   * @brief Main entry point for publication of our service on macOS.
   *
   * This function initiates a connection to the macOS mDNS service and schedules event delivery
   * on a dedicated serial dispatch queue via DNSServiceSetDispatchQueue().
   *
   * @return Either `nullptr` (if registration or queue scheduling fails) or a `unique_ptr<deinit_t>`
   *         that deregisters the service synchronously on destruction.
   */
  [[nodiscard]] std::unique_ptr<::platf::deinit_t> start() {
    auto serviceRef = DNSServiceRef {};
    const auto status = DNSServiceRegister(
      &serviceRef,
      0,  // flags
      0,  // interfaceIndex
      nullptr,  // name
      SERVICE_TYPE,
      nullptr,  // domain
      nullptr,  // host
      htons(net::map_port(nvhttp::PORT_HTTP)),
      0,  // txtLen
      nullptr,  // txtRecord
      registrationCallback,
      nullptr  // context
    );
    if (status != kDNSServiceErr_NoError) {
      BOOST_LOG(error) << "Failed immediately to register DNS service: Error "sv << status;
      return nullptr;
    }

    dispatch_queue_t queue = dispatch_queue_create("io.github.trimbit.lumen.publish.mdns", DISPATCH_QUEUE_SERIAL);
    if (!queue) {
      DNSServiceRefDeallocate(serviceRef);
      BOOST_LOG(error) << "Failed to create dispatch queue for DNS service."sv;
      return nullptr;
    }

    const auto queue_status = DNSServiceSetDispatchQueue(serviceRef, queue);
    if (queue_status != kDNSServiceErr_NoError) {
      DNSServiceRefDeallocate(serviceRef);
      dispatch_release(queue);
      BOOST_LOG(error) << "Failed to schedule DNS service on dispatch queue: Error "sv << queue_status;
      return nullptr;
    }

    return std::make_unique<deinit_t>(serviceRef, queue);
  }
}  // namespace platf::publish
