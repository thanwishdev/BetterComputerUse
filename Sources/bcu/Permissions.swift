import AppKit
import ApplicationServices

/// Asks macOS for the two permissions, once each per start. Screen Recording only counts for a freshly started program, so the helper leaves a moment later and the next call starts it anew.
enum Permissions {
    nonisolated(unsafe) private static var asked = false
    static func ask() {
        guard !asked else { return }; asked = true
        let seen = CGPreflightScreenCaptureAccess(), acts = AXIsProcessTrusted()
        if seen, acts { return }
        if !acts { AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
        if !seen { CGRequestScreenCaptureAccess() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { kill(getpid(), SIGTERM) }
    }
}
