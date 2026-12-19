import Foundation

/// Writes every frame that comes off the band to disk before anything else
/// happens to it, decoded or not. If a parser offset turns out to be wrong,
/// you still have the ground truth to re-decode later — same approach as
/// the OpenStrap "edge" app's raw_records table, just JSONL instead of SQLite
/// to keep this single-file-friendly.
final class RawFrameStore {
    static let shared = RawFrameStore()

    private let queue = DispatchQueue(label: "whoopraw.store", qos: .utility)
    private lazy var directory: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("WhoopRawData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private func fileURL(for date: Date, suffix: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        return directory.appendingPathComponent("\(day)_\(suffix).jsonl")
    }

    /// Appends one raw, undecoded frame (hex string + timestamp + source characteristic).
    func appendRawFrame(hex: String, source: String) {
        queue.async {
            let record: [String: Any] = [
                "ts": ISO8601DateFormatter().string(from: Date()),
                "source": source,
                "hex": hex
            ]
            self.append(record, to: self.fileURL(for: Date(), suffix: "raw"))
        }
    }

    /// Appends one decoded sample.
    func appendSample(_ sample: WhoopRawSample) {
        queue.async {
            guard let data = try? JSONEncoder().encode(sample),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            self.append(dict, to: self.fileURL(for: Date(), suffix: "decoded"))
        }
    }

    /// Logs every service/characteristic actually discovered on the connected
    /// peripheral, whether or not it matched one of our known UUIDs — so we can
    /// diagnose "the custom service never showed up" without guessing blind.
    func appendDiscovery(serviceUUID: String, characteristicUUID: String, properties: String, matched: String) {
        queue.async {
            let record: [String: Any] = [
                "ts": ISO8601DateFormatter().string(from: Date()),
                "service": serviceUUID,
                "characteristic": characteristicUUID,
                "properties": properties,
                "matched": matched
            ]
            self.append(record, to: self.fileURL(for: Date(), suffix: "discovery"))
        }
    }

    func appendHeartRate(bpm: Int, rr: [Int]) {
        queue.async {
            let record: [String: Any] = [
                "ts": ISO8601DateFormatter().string(from: Date()),
                "bpm": bpm,
                "rr_ms": rr
            ]
            self.append(record, to: self.fileURL(for: Date(), suffix: "hr"))
        }
    }

    private func append(_ record: [String: Any], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: record) else { return }
        var line = data
        line.append(0x0A) // newline
        if FileManager.default.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line)
                try? handle.close()
            }
        } else {
            try? line.write(to: url)
        }
    }

    /// All files written so far, newest first — used by the export/share screen.
    func allFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func todaysFiles() -> [URL] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        return allFiles().filter { $0.lastPathComponent.hasPrefix(today) }
    }
}
