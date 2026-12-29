import AppKit

/// Keeps the person's app in front while something is done in the background. A file that is opened, or a program that is started, likes to come forward and would take the keys the person is typing.
final class Front: @unchecked Sendable {
    private let was = NSWorkspace.shared.frontmostApplication, began = now(), lock = NSLock()
    private var token: NSObjectProtocol?, name: String?
    private let app: pid_t, opens: Bool
    /// Only the app that is worked on is sent back, and, when a file may be opened from the Finder, the app that opens it. Any other app that comes forward is the person's or another program's business.
    init(_ app: pid_t, opens: Bool) {
        self.app = app; self.opens = opens
        token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.came(a) }
        }
    }
    /// The person has used the mouse or a shortcut around that time, so it may be their own doing. When in doubt nothing is moved.
    private var byPerson: Bool {
        let since = now() - began + 2      // a switch made just before may arrive only now
        return [CGEventType.leftMouseDown, .rightMouseDown, .flagsChanged].contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < since }
    }
    private func came(_ a: NSRunningApplication) {
        // system windows such as a password prompt are left where they are
        guard let was, !was.isTerminated, a.processIdentifier != was.processIdentifier, a.activationPolicy == .regular, a.processIdentifier == app || opens, !byPerson else { return }
        was.activate(); lock.withLock { name = a.localizedName ?? "Another app" }
    }
    /// Ends the watch; what is started by the last step may still come up, so go on a little while on its own. Gives the app that was sent back, if any.
    func stop() -> String? {
        if let a = NSWorkspace.shared.frontmostApplication { came(a) }
        let t = lock.withLock { () -> NSObjectProtocol? in defer { token = nil }; return token }
        if let t { DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) { [self] in NSWorkspace.shared.notificationCenter.removeObserver(t); _ = self } }
        return lock.withLock { defer { name = nil }; return name }
    }
}
