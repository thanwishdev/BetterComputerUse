import AppKit

/// One shared helper owns all window pictures. When installed it lives inside an app, so permissions are given to one app only. macOS stops a stream when a second copy of the same program takes pictures, so every session asks this one.
public enum Engine {
    /// Called when a session needs a permission that is missing.
    public static var onMissing: () -> Void = {}
    public private(set) static var lastUsed = now()
    public static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BetterComputerUse")
    static let path = ProcessInfo.processInfo.environment["BCU_SOCKET"] ?? folder.appendingPathComponent("engine.sock").path
    static let bundle = Bundle.main.bundleURL      // the .app this program sits in, when it is packaged

    static func address<T>(_ f: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { b in let u = Array(path.utf8.prefix(b.count - 1)); b.copyBytes(from: u) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    static func connect() -> Int32? {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        if address({ Darwin.connect(s, $0, $1) }) == 0 { return s }
        close(s); return nil
    }
    static func readAll(_ s: Int32, untilNewline: Bool) -> Data {
        var d = Data(), b = [UInt8](repeating: 0, count: 1 << 16)
        while true { let n = read(s, &b, b.count); if n <= 0 { break }; d.append(contentsOf: b[0..<n]); if untilNewline, b[n - 1] == 10 { break } }
        return d
    }
    static func writeAll(_ s: Int32, _ d: Data) { d.withUnsafeBytes { p in var o = 0; while o < d.count { let n = write(s, p.baseAddress! + o, d.count - o); if n <= 0 { return }; o += n } } }

    static func start() throws {
        let p = Process()
        if ProcessInfo.processInfo.environment["BCU_SOCKET"] == nil, bundle.pathExtension == "app" {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", "-j", bundle.path, "--args", "--background"]
        } else { p.executableURL = Bundle.main.executableURL; p.arguments = ["engine"] }
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
    }
    public static func ask(_ name: String, _ a: [String: Any]) async throws -> Reply {
        var s = connect()
        if s == nil { try start(); let t = now(); while s == nil, now() - t < 8 { try await Task.sleep(nanoseconds: 50_000_000); s = connect() } }
        guard let s else { throw BCUError("The Mac app helper did not start.") }
        return try await withCheckedThrowingContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { close(s) }
                var d = try! JSONSerialization.data(withJSONObject: ["name": name, "args": a, "session": "\(getpid())"]); d.append(10)
                writeAll(s, d)
                guard let o = (try? JSONSerialization.jsonObject(with: readAll(s, untilNewline: false))) as? [String: Any] else { c.resume(throwing: BCUError("The Mac app helper stopped while working. Try again.")); return }
                var r = Reply(); r.content = o["content"] as? [[String: Any]] ?? []; r.failed = o["failed"] as? Bool ?? false; r.times = (o["times"] as? [NSNumber] ?? []).map(\.intValue)
                c.resume(returning: r)
            }
        }
    }

    // MARK: the helper itself

    static let apps = MacApps()
    nonisolated(unsafe) private static var listening: Int32 = -1, mine: ino_t = 0
    /// Which file lies at the path now; 0 when there is none.
    private static func mark() -> ino_t { var b = stat(); return lstat(path, &b) == 0 ? b.st_ino : 0 }
    private static func openDoor() -> Bool {
        unlink(path)
        let l = socket(AF_UNIX, SOCK_STREAM, 0)
        guard address({ bind(l, $0, $1) }) == 0, listen(l, 16) == 0 else { return false }
        chmod(path, 0o600); if listening >= 0 { shutdown(listening, SHUT_RDWR); close(listening) }; listening = l; mine = mark()
        let door = Thread {
            while true {
                let s = accept(l, nil, nil); if s < 0 { if errno == EBADF || errno == EINVAL { return }; continue }
                lastUsed = now()
                Task.detached(priority: .userInitiated) { let busy = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "answering"); defer { ProcessInfo.processInfo.endActivity(busy) }; let r = await answer(readAll(s, untilNewline: true)); writeAll(s, r); close(s); lastUsed = now() }
            }
        }
        door.qualityOfService = .userInitiated; door.start()
        return true
    }
    /// Another copy that ended may have taken our door with it. Without this the helper runs on and nobody can reach it.
    private static func keepDoor() { if mine != 0, mark() != mine { if let s = connect() { close(s) } else { _ = openDoor() } } }
    /// Answer other sessions from inside this process. False when another copy already does.
    public static func host() -> Bool {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let s = connect() { close(s); return false }
        guard openDoor() else { return false }
        Seen.warm()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in keepDoor() }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in Task { idle = await apps.closeIdle() == 0 && now() - lastUsed > 600 } }
        return true
    }
    /// Nothing asked for 10 minutes and no picture stream open.
    public private(set) static var idle = false
    public static func leave() { if mine != 0, mark() == mine { unlink(path) } }
    /// The helper on its own (used while developing and by the app).
    public static func serve() {
        guard host() else { exit(0) }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in if idle { Task { await apps.stopAll(); leave(); exit(0) } } }
        // stopped from outside: close the picture streams first, or macOS is left to clear them away
        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN); let src = DispatchSource.makeSignalSource(signal: s, queue: .global())
            src.setEventHandler { Task { await apps.stopAll(); leave(); exit(0) }; DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { exit(0) } }
            src.resume(); ending.append(src)
        }
        Eye.learn()
        let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.run()
    }
    nonisolated(unsafe) private static var ending: [DispatchSourceSignal] = []
    static func answer(_ d: Data) async -> Data {
        var r = Reply(); defer { Eye.learn() }
        do {
            guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let n = o["name"] as? String else { throw BCUError("bad request") }
            let a = o["args"] as? [String: Any] ?? [:]
            func s(_ k: String) -> String? { a[k] as? String }
            if n != "status", n != "stage", !(CGPreflightScreenCaptureAccess() && AXIsProcessTrusted()) { onMissing() }
            switch n {
            case "status": r.text("screen recording: \(CGPreflightScreenCaptureAccess()), accessibility: \(AXIsProcessTrusted()), pid \(getpid())")
            case "stage": await stage(a)
            case "app_list": r = try await apps.list()
            case "app_look": r = try await apps.look(app: s("app") ?? "", title: s("window"), zoom: (a["zoom"] as? [NSNumber])?.map(\.doubleValue), replay: (a["replay"] as? NSNumber)?.doubleValue, elements: a["elements"] as? Bool ?? false, saveTo: s("save_to"), session: o["session"] as? String ?? "")
            case "app_do": r = try await apps.act(app: s("app") ?? "", title: s("window"), steps: a["steps"] as? [[String: Any]] ?? [], picture: s("picture") ?? "changed", saveTo: s("save_to"), session: o["session"] as? String ?? "", show: a["show"] as? Bool ?? false)
            default: throw BCUError("unknown request")
            }
        } catch { r.failed = true; r.text("\(error)") }
        return (try? JSONSerialization.data(withJSONObject: ["content": r.content, "failed": r.failed, "times": r.times])) ?? Data("{}".utf8)
    }
}
