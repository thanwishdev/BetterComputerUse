import Foundation

/// Small client for Chrome's own debugging connection.
final class CDP: NSObject, URLSessionWebSocketDelegate {
    private var ws: URLSessionWebSocketTask!
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private let lock = NSLock()
    private var next = 0
    private var closed = false
    var onEvent: ((String, [String: Any], String?) -> Void)?

    func connect(_ url: URL) {
        ws = URLSession(configuration: .ephemeral).webSocketTask(with: url)
        ws.maximumMessageSize = 256 << 20
        ws.resume()
        read()
    }
    private func read() {
        ws.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .failure(let e): self.fail(e)
            case .success(let m):
                var d: Data?
                switch m { case .string(let s): d = s.data(using: .utf8); case .data(let x): d = x; @unknown default: break }
                if let d, let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { self.handle(o) }
                self.read()
            }
        }
    }
    private func handle(_ o: [String: Any]) {
        if let id = o["id"] as? Int {
            lock.lock(); let c = waiting.removeValue(forKey: id); lock.unlock()
            if let e = o["error"] as? [String: Any] { c?.resume(throwing: BCUError("Chrome: \(e["message"] ?? "error")")) }
            else { c?.resume(returning: o["result"] as? [String: Any] ?? [:]) }
        } else if let m = o["method"] as? String {
            onEvent?(m, o["params"] as? [String: Any] ?? [:], o["sessionId"] as? String)
        }
    }
    private func fail(_ e: Error) {
        lock.lock(); closed = true; let all = waiting; waiting = [:]; lock.unlock()
        for c in all.values { c.resume(throwing: BCUError("The hidden browser closed (\(e.localizedDescription)). Call web_open again.")) }
    }
    var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    @discardableResult
    func send(_ method: String, _ params: [String: Any] = [:], session: String? = nil, timeout: Double = 20) async throws -> [String: Any] {
        let (id, dead) = lock.withLock { next += 1; return (next, closed) }
        if dead { throw BCUError("The hidden browser closed. Call web_open again.") }
        var m: [String: Any] = ["id": id, "method": method, "params": params]
        if let session { m["sessionId"] = session }
        let s = String(data: try JSONSerialization.data(withJSONObject: m), encoding: .utf8)!
        return try await withCheckedThrowingContinuation { c in
            lock.withLock { waiting[id] = c }
            ws.send(.string(s)) { [weak self] e in if let e { self?.expire(id, "Chrome: \(e.localizedDescription)") } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.expire(id, "Chrome did not answer \(method) in \(Int(timeout)) s") }
        }
    }
    private func expire(_ id: Int, _ why: String) {
        lock.lock(); let c = waiting.removeValue(forKey: id); lock.unlock()
        c?.resume(throwing: BCUError(why))
    }
    func close() { ws?.cancel(with: .goingAway, reason: nil) }
}
