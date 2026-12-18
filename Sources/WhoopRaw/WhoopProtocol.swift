import Foundation
import CoreBluetooth

// MARK: - Known UUIDs (from community reverse-engineering of WHOOP 4.0)
//
// Sources cross-referenced: bWanShiTong's "reverse-engineering-whoop-post" writeup,
// the OpenStrap protocol docs, and the NOOP wiki. None of this is official WHOOP
// documentation — treat every offset below as "best effort, verify against your
// own capture" rather than ground truth.

enum WhoopUUID {
    static let customService = CBUUID(string: "61080001-8D6D-82B8-614A-1C8CB0F8DCC6")

    // Custom service characteristics (direction noted). Exact handle numbers vary
    // by firmware revision — always discover characteristics rather than hardcoding
    // handles, and log whatever you find so you can diff against these.
    static let cmdToStrap = CBUUID(string: "61080002-8D6D-82B8-614A-1C8CB0F8DCC6")   // app -> strap, write
    static let dataFromStrap = CBUUID(string: "61080003-8D6D-82B8-614A-1C8CB0F8DCC6") // strap -> app, notify

    // Standard BLE services — these are NOT reverse-engineered, they're the
    // official Bluetooth SIG Heart Rate and Battery services, and WHOOP exposes
    // them unbonded.
    static let heartRateService = CBUUID(string: "180D")
    static let heartRateMeasurement = CBUUID(string: "2A37")
    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
}

// MARK: - Packet type tags seen on the custom data characteristic
// (community naming, not official)

enum WhoopPacketType: UInt8 {
    case realtimeRawData = 43   // ~2 Hz flood: PPG + IMU interleaved, ~1.9KB frames
    case historicalData = 47    // on-band store, up to ~14 days, pulled on sync
    case event = 48
    case unknown = 0xFF

    init(byte: UInt8) {
        self = WhoopPacketType(rawValue: byte) ?? .unknown
    }
}

// MARK: - CRC-32 (community-documented variant used for frame checksums)
//
// Polynomial 0x04C11DB7, initial value 0xFFFFFFFF. This matches the standard
// CRC-32/MPEG-2-style table-driven implementation. Verify this against a known
// good frame from your own btsnoop capture before trusting it — if your writes
// are silently ignored by the strap, checksum mismatch is the first thing to check.
enum CRC32 {
    private static let table: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        let poly: UInt32 = 0x04C11DB7
        for i in 0..<256 {
            var c = UInt32(i) << 24
            for _ in 0..<8 {
                c = (c & 0x80000000) != 0 ? (c << 1) ^ poly : (c << 1)
            }
            table[i] = c
        }
        return table
    }()

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes {
            let idx = Int((crc >> 24) ^ UInt32(b)) & 0xFF
            crc = (crc << 8) ^ table[idx]
        }
        return crc
    }
}

// MARK: - Frame building / parsing
//
// Observed frame shape (community docs): a short header, a packet-type byte,
// a payload, then a trailing checksum. The exact header layout differs slightly
// between write-direction (command) and notify-direction (data) frames, and
// this implementation follows the simplified form documented publicly — treat
// the header constant `0xAA` and lengths below as a starting point to validate
// against your own capture, not as confirmed fact.
struct WhoopFrame {
    let packetType: WhoopPacketType
    let payload: [UInt8]

    /// Builds an outgoing command frame: [0xAA][len][type][payload...][crc32 LE]
    static func buildCommand(type: UInt8, payload: [UInt8] = []) -> Data {
        var body: [UInt8] = [type]
        body.append(contentsOf: payload)
        var framed: [UInt8] = [0xAA, UInt8(body.count)]
        framed.append(contentsOf: body)
        let crc = CRC32.checksum(framed)
        var out = framed
        withUnsafeBytes(of: crc.littleEndian) { out.append(contentsOf: $0) }
        return Data(out)
    }

    /// Parses an incoming notify frame. Returns nil if it doesn't look like a
    /// recognizable WHOOP frame (wrong header byte, too short, etc.) — callers
    /// should log raw bytes regardless of parse success (see RawFrameStore).
    static func parse(_ data: Data) -> WhoopFrame? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xAA else { return nil }
        let len = Int(bytes[1])
        guard bytes.count >= 2 + len else { return nil }
        let typeByte = bytes[2]
        let payload = Array(bytes[3..<(2 + len)])
        return WhoopFrame(packetType: WhoopPacketType(byte: typeByte), payload: payload)
    }
}

// MARK: - Known commands
// These byte sequences are reproduced from community protocol notes as *facts
// about the protocol* (command IDs), not copied source code. Re-derive and
// confirm them yourself from a capture before relying on them — firmware
// updates can and do change command numbers.
enum WhoopCommand {
    /// Ask the strap to start pushing its on-band historical store (type 47 frames).
    static func requestHistoricalSync() -> Data {
        WhoopFrame.buildCommand(type: 0x0E, payload: [0x01])
    }

    /// Ask the strap to stop the realtime raw flood (type 43). Per community notes,
    /// this is the one control that persists across reconnects.
    static func stopRealtimeRaw() -> Data {
        WhoopFrame.buildCommand(type: 0x3F, payload: [0x00]) // 63 decimal = 0x3F
    }

    /// Ask the strap to start the realtime raw flood.
    static func startRealtimeRaw() -> Data {
        WhoopFrame.buildCommand(type: 0x3F, payload: [0x01])
    }
}
