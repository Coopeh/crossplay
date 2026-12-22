import Observation
import ServiceManagement

/// Whether Crossplay opens at login, through the system's Login Items (`SMAppService.mainApp`).
/// The user can change it in System Settings too, so the state is read again whenever Settings opens.
@MainActor @Observable
final class LaunchAtLogin {
    private(set) var isEnabled = false
    /// macOS registered the app but waits for the user to allow it in Login Items.
    private(set) var needsApproval = false
    private(set) var errorText: String?

    init() { refresh() }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }

    func set(_ enabled: Bool) {
        errorText = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            DiagnosticsLog.log("launch at login: \(enabled ? "registered" : "unregistered")")
        } catch {
            errorText = error.localizedDescription
            DiagnosticsLog.log("launch at login: \(enabled ? "register" : "unregister") failed: \(error)")
        }
        refresh()
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
