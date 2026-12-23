#if DEBUG
import Foundation
import CoreGraphics
import os

/// DEBUG-only per-symbol recognition log for manual testing (absent from Release).
/// Writes to os.Logger (category "MathRecognition") and appends one JSON object per
/// committed symbol to ~/Library/Logs/Scratchpad/math-recognition.jsonl.
enum MathRecognitionLog {
    struct Revision { let index: Int; let old: String?; let new: String }

    static var isEnabled = !CanvasRuntime.isHeadless
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Scratchpad",
                                       category: "MathRecognition")
    private static let queue = DispatchQueue(label: "MathRecognitionLog", qos: .utility)
    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Scratchpad/math-recognition.jsonl")

    static func record(strokeCount: Int, extent: CGRect, likelihoods: [String: Double],
                       decodedBest: String?, displayed: String?, role: String,
                       revisions: [Revision], extra: [String: Any] = [:]) {
        guard isEnabled else { return }
        var object: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "strokes": strokeCount,
            "extent": ["x": Double(extent.minX), "y": Double(extent.minY),
                       "w": Double(extent.width), "h": Double(extent.height)],
            "top5": top5(likelihoods),
            "decodedBest": decodedBest as Any? ?? NSNull(),
            "displayed": displayed as Any? ?? NSNull(),
            "ink": displayed == nil,
            "role": role,
            "event": "symbol",
            "revisions": revisions.map { ["index": $0.index, "old": $0.old as Any? ?? NSNull(), "new": $0.new] },
        ]
        object.merge(extra) { _, new in new }
        write(object)
    }

    static func top5(_ likelihoods: [String: Double]) -> [[String: Any]] {
        likelihoods.sorted { $0.value > $1.value }.prefix(5)
            .map { ["label": $0.key, "p": ($0.value * 1e4).rounded() / 1e4] }
    }

    /// Structural events: `fraction_create` and `delete`.
    static func record(event: String, fields: [String: Any]) {
        guard isEnabled else { return }
        var object = fields
        object["t"] = ISO8601DateFormatter().string(from: Date())
        object["event"] = event
        write(object)
    }

    private static func write(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        logger.debug("\(line, privacy: .public)")
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: fileURL.path) { fm.createFile(atPath: fileURL.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((line + "\n").utf8))
        }
    }
}

/// DEBUG-only trackpad log: one line per touch sequence (every contact's path, what it was taken
/// for) and per command, in ~/Library/Logs/Scratchpad/trackpad.jsonl. Main thread only.
enum TrackpadLog {
    static let fileURL = MathRecognitionLog.fileURL.deletingLastPathComponent().appendingPathComponent("trackpad.jsonl")
    private static let queue = DispatchQueue(label: "TrackpadLog", qos: .utility)
    private static var samples: [[Any]] = []
    private static var ids: [AnyHashable] = []
    private static var device = CGSize.zero
    private static var start: TimeInterval = 0
    private static var drew = false, wasMulti = false, isOpen = false
    /// Long strokes keep only their beginning.
    private static let limit = 300

    static func touches(_ touching: [TouchSample], timestamp: TimeInterval) {
        guard MathRecognitionLog.isEnabled, isOpen || !touching.isEmpty else { return }
        if !isOpen { isOpen = true; start = timestamp }
        for t in touching where !ids.contains(t.id) { ids.append(t.id); device = t.deviceSize }
        guard samples.count < limit || touching.isEmpty else { return }
        // [ms, [finger, x, y, resting], ...]
        samples.append([Int((timestamp - start) * 1000)] + touching.map {
            [ids.firstIndex(of: $0.id)!, $0.normalized.x.rounded4, $0.normalized.y.rounded4, $0.isResting ? 1 : 0] as [Any]
        })
    }

    /// The outcome after each event; the sequence is written once every finger has lifted.
    static func state(fingers: Int, drawing: Bool, multi: Bool) {
        guard isOpen else { return }
        drew = drew || drawing
        wasMulti = wasMulti || multi
        guard samples.last?.count == 1 else { return }
        write(["event": "touches", "contacts": ids.count, "start": start, "drew": drew, "multi": wasMulti, "dotsLeft": fingers,
               "device": [Double(device.width), Double(device.height)], "samples": samples])
        samples = []; ids = []; drew = false; wasMulti = false; isOpen = false
    }

    static func write(_ fields: [String: Any]) {
        guard MathRecognitionLog.isEnabled else { return }
        var object = fields
        object["t"] = ISO8601DateFormatter().string(from: Date())
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: fileURL.path) { fm.createFile(atPath: fileURL.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data + Data("\n".utf8))
        }
    }
}

extension CGFloat {
    var rounded4: Double { (Double(self) * 1e4).rounded() / 1e4 }
}
#endif
