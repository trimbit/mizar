import Combine
import Foundation
import MizarCore
import UserNotifications

@MainActor
final class HostNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    private static let key = "mizar.notificationCategories"
    @Published private(set) var enabled = Set(
        (UserDefaults.standard.stringArray(forKey: HostNotifications.key) ?? []).compactMap(HostNoticeCategory.init(rawValue:))
    )
    @Published private(set) var requesting = false
    @Published private(set) var problem: String?

    func set(_ category: HostNoticeCategory, enabled value: Bool) {
        guard !requesting else { return }
        problem = nil
        if !value {
            enabled.remove(category)
            persist()
            return
        }
        requesting = true
        Task {
            defer { requesting = false }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            do {
                let granted: Bool
                if settings.authorizationStatus == .notDetermined {
                    granted = try await center.requestAuthorization(options: [.alert])
                } else {
                    granted = [.authorized, .provisional].contains(settings.authorizationStatus)
                }
                if granted {
                    enabled.insert(category)
                    persist()
                } else {
                    problem = MizarStrings.text("Allow Mizar in System Settings → Notifications.")
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func persist() {
        UserDefaults.standard.set(enabled.map(\.rawValue).sorted(), forKey: Self.key)
    }

    func deliver(_ notice: HostNotice) {
        guard enabled.contains(notice.category) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Mizar"
        func device(_ name: String) -> String {
            name.isEmpty ? MizarStrings.text("Unnamed device") : String(name.prefix(80))
        }
        switch notice {
        case .pairingRequested:
            content.body = MizarStrings.text("Pairing requested. Enter the PIN from the menu bar.")
        case .paired(let name):
            content.body = MizarStrings.text("Paired with %@", device(name))
        case .started(let name):
            content.body = MizarStrings.text("Streaming to %@", device(name))
        case .ended(let name):
            content.body = MizarStrings.text("Stream ended for %@", device(name))
        case .interrupted(let name):
            content.body = MizarStrings.text("Stream interrupted for %@", device(name))
        case .recovered:
            content.body = MizarStrings.text("Streaming core recovered after an unexpected exit.")
        }
        // Keep only the latest banner in each category. Never include addresses,
        // authorization details or a PIN in a notification.
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let request = UNNotificationRequest(identifier: "mizar." + notice.category.rawValue, content: content, trigger: nil)
        Task {
            do { try await center.add(request) }
            catch { problem = error.localizedDescription }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }
}
