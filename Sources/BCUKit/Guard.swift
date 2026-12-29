import Foundation

/// Fixed rules about what needs the person's yes. Rules decide, not the model.
public enum Guard {
    /// Never opened, read or typed into.
    public static let blockedApps: Set<String> = ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.Dashlane",
        "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent", "com.apple.universalAccessAuthWarn", "com.apple.UserNotificationCenter"]
    /// In these apps Return usually sends.
    public static let sendingApps: Set<String> = ["com.apple.MobileSMS", "jp.naver.line.mac", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.facebook.archon", "com.microsoft.teams2", "us.zoom.xos", "com.apple.mail", "com.microsoft.Outlook"]
    static let thai = ["ส่ง", "ลบ", "ซื้อ", "ชำระ", "จ่าย", "โอน", "ยืนยัน", "สั่งซื้อ", "โพสต์", "เผยแพร่", "ถอน", "สมัคร", "ยกเลิกการสมัคร", "ล้างข้อมูล", "ล้างถังขยะ", "ติดตั้ง", "อนุญาต", "ออกจากระบบ", "แชร์", "ตกลงซื้อ", "รีเซ็ต", "ยอมรับ"]
    static let english = ["send", "delete", "remove", "erase", "buy", "purchase", "pay", "order", "checkout", "transfer", "withdraw", "confirm", "submit", "post", "publish", "tweet", "share", "subscribe", "unsubscribe", "empty trash", "empty bin", "install", "uninstall", "allow", "authorize", "grant", "sign out", "log out", "reset", "discard", "overwrite", "replace", "merge", "deploy", "accept", "agree", "don't save", "move to trash", "move to bin", "shut down", "restart"]
    /// The word that makes a control risky, or nil.
    public static func risk(_ label: String) -> String? {
        let l = AXNode.norm(label)
        if l.isEmpty || l.count > 120 { return nil }
        for w in thai where l.contains(w) { return w }
        for w in english where l.range(of: "(^|[^a-z])\(NSRegularExpression.escapedPattern(for: w))([^a-z]|$)", options: .regularExpression) != nil { return w }
        return nil
    }
    /// cmd+q hits the app in front at that instant, which may no longer be the one that was meant.
    public static func quits(_ combo: String) -> Bool {
        let p = Set(combo.lowercased().replacingOccurrences(of: "⌘", with: "cmd+").split { "+- ".contains($0) }.map(String.init))
        return p.contains("q") && !p.isDisjoint(with: ["cmd", "command", "meta", "super"]) && !p.contains("shift") && !p.contains("ctrl") && !p.contains("control")
    }
    public static func riskyKey(_ combo: String, app: String, defaultButton: String?) -> String? {
        let k = combo.lowercased().replacingOccurrences(of: " ", with: "")
        let enter = k.hasSuffix("return") || k.hasSuffix("enter")
        if enter, sendingApps.contains(app) { return "Return sends in this app" }
        if enter, let d = defaultButton, let r = risk(d) { return "Return presses \"\(d)\" (\(r))" }
        if ["cmd+delete", "cmd+backspace", "cmd+shift+delete", "cmd+shift+backspace", "cmd+option+backspace", "cmd+shift+q", "cmd+enter", "cmd+return", "cmd+shift+d"].contains(k) { return "this shortcut can send, delete or sign out" }
        return nil
    }
}
