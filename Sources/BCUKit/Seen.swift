import CoreGraphics
import CoreText
import Foundation
import Vision

/// The two conditions a step can have where macOS cannot read the controls, as in games: words that must be seen, and an area that must change or must not have changed.
enum Seen {
    struct Word { let text: String, sure: Float, box: CGRect; var part: (String) -> CGRect? = { _ in nil } }      // box in pixels of the picture that was read, from the top left
    /// Words in a picture. One at a time: two readings at once only make both slow.
    static func read(_ i: CGImage) async -> [Word] {
        await withCheckedContinuation { c in
            line.async {
                let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.recognitionLanguages = ["th-TH", "en-US"]; r.usesLanguageCorrection = false
                try? VNImageRequestHandler(cgImage: i).perform([r])
                let w = Double(i.width), h = Double(i.height)
                func px(_ b: CGRect) -> CGRect { CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h) }
                c.resume(returning: (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { t in
                    Word(text: t.string, sure: t.confidence, box: px(o.boundingBox)) { k in t.string.range(of: k, options: [.caseInsensitive, .widthInsensitive]).flatMap { try? t.boundingBox(for: $0) }.map { px($0.boundingBox) } }
                } })
            }
        }
    }
    private static let line = DispatchQueue(label: "bcu.read", qos: .userInitiated)

    /// macOS prepares its reader for every new build of a program, which takes about 20 s the first time. Do that once, quietly, before anyone waits for it.
    static func warm() {
        guard let exe = Bundle.main.executableURL, let m = (try? FileManager.default.attributesOfItem(atPath: exe.path))?[.modificationDate] as? Date else { return }
        let mark = Engine.folder.appendingPathComponent("reader-ready"), this = "\(exe.path) \(m.timeIntervalSince1970)"
        if (try? String(contentsOf: mark, encoding: .utf8)) == this { return }
        Task.detached(priority: .utility) {
            guard let c = CGContext(data: nil, width: 400, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 80))
            let words = NSAttributedString(string: "Ready พร้อม 1", attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 36, nil)])
            c.textPosition = CGPoint(x: 20, y: 24); CTLineDraw(CTLineCreateWithAttributedString(words), c)
            guard let i = c.makeImage(), await !read(i).isEmpty else { return }
            try? FileManager.default.createDirectory(at: Engine.folder, withIntermediateDirectories: true)
            try? this.write(to: mark, atomically: true, encoding: .utf8)
        }
    }

    /// "1" is not in "12", and "Level 1" is not in "Level 10". Thai has no spaces between words, so only Latin letters and digits are held to this.
    static func has(_ text: String, _ want: String) -> Bool {
        let t = AXNode.norm(text), k = AXNode.norm(want); if k.isEmpty { return false }
        func solid(_ c: Character?) -> Bool { c.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
        var from = t.startIndex
        while let r = t.range(of: k, range: from..<t.endIndex) {
            let l = r.lowerBound == t.startIndex ? nil : t[t.index(before: r.lowerBound)], n = r.upperBound == t.endIndex ? nil : t[r.upperBound]
            if !(solid(l) && solid(k.first)), !(solid(n) && solid(k.last)) { return true }
            from = t.index(after: r.lowerBound)
        }
        return false
    }
    static func find(_ want: String, in words: [Word]) -> Word? {
        if let w = words.first(where: { has($0.text, want) }) { return Word(text: w.text, sure: w.sure, box: w.part(want) ?? w.box) }      // several words can be read as one line
        // a line may be read in pieces
        let all = words.map(\.text).joined(separator: " ")
        return has(all, want) ? words.first { AXNode.norm(want).hasPrefix(AXNode.norm($0.text)) } ?? words.first : nil
    }
}
