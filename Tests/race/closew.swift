// closew <pid> <regex>: closes the windows of one app whose title matches, by their own close button.   build: swiftc -O closew.swift -o closew
import AppKit
let a = CommandLine.arguments; guard a.count == 3, let pid = pid_t(a[1]) else { print("closew <pid> <regex>"); exit(2) }
func g(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
for w in (g(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
    guard let t = g(w, kAXTitleAttribute) as? String, t.range(of: a[2], options: .regularExpression) != nil else { continue }
    guard let b = g(w, kAXCloseButtonAttribute) else { print("no close button: \(t)"); continue }
    print("close", t, AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString).rawValue)
}
