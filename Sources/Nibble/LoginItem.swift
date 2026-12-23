import AppKit
import Observation
import ServiceManagement

/// Settings → Open at Login. The state lives with macOS (SMAppService), not in Nibble's defaults,
/// so it always matches System Settings → General → Login Items.
@MainActor @Observable
final class LoginItem {
    private(set) var isEnabled = false
    /// Registered, but the user must allow it in System Settings → Login Items.
    private(set) var needsApproval = false
    private(set) var error: String?

    init() { refresh() }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }

    func setEnabled(_ on: Bool) {
        error = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = error.localizedDescription
        }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// True when macOS launched Nibble as a login item (then it starts in the menu bar only).
    static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
