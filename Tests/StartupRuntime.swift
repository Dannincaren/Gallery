import Combine
import Foundation
import GalleryCore

// Observe startup decisions without linking the native cursor bridge or
// registering resources in the user's WindowServer session.
@MainActor final class CursorRuntime: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var status = "Isolated startup check"
    let statusDisplay = RuntimeStatus("Isolated startup check")
    @Published var error: String?
    var unsupportedRoles: [String: String] { [:] }
    var hasRecovery = false
    private(set) var starts: [String] = []
    private(set) var shakeEnabled = false
    private(set) var fastClickFeedback = false
    var diagnostics: String { status }
    func start(_ theme: GalleryTheme) { starts.append(theme.name); enabled = true }
    @discardableResult func stop() -> Bool { enabled = false; return true }
    func recover() {}
    func requestInputAccess() {}
    func setShakeEnabled(_ value: Bool) { shakeEnabled = value }
    func setFastClickFeedback(_ value: Bool) { fastClickFeedback = value }
    func setRoleIdleDelay(_ value: Double?, for identifier: String) {}
}
