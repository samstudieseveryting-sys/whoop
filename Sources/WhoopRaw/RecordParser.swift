import Foundation

/// One decoded sample from the realtime raw stream (packet type 43).
///
/// Field confidence varies a lot. `hr` and `rrIntervalsMs` are checked against
/// the standard Heart Rate service as ground truth. The PPG/SpO2/ambient/IMU
/// fields come from community byte-offset guesses and are NOT independently
/// verified here — log the raw frame alongside the decode so you can re-derive
/// these later if an offset turns out to be wrong.
struct WhoopRawSample: Codable {
    let timestamp: Date
    let counter: Int
    let hr: Int?                 // nil means off-wrist, per community notes
    let rrIntervalsMs: [Int]
    let ppgGreenRaw: Int?        // raw green-LED PPG ADC counts
    let spo2IrRaw: Int?          // raw IR-channel ADC counts, used for SpO2
    let ambientRaw: Int?         // raw ambient-light ADC counts
    let accelX: Int16?
    let accelY: Int16?
    let accelZ: Int16?
    let rawHex: String           // always keep the original bytes
}

enum RecordParser {
    /// Attempts to decode a realtime raw payload. Byte offsets below follow the
    /// community-documented R24-style layout. If your captures don't match,
    /// the TODO markers show where to re-check against your own btsnoop log.
    static func parseRealtimeSample(_ payload: [UInt8]) -> WhoopRawSample? {
        guard payload.count >= 32 else { return nil }

        let counter = Int(payload[3]) | (Int(payload[4]) << 8) |
                      (Int(payload[5]) << 16) | (Int(payload[6]) << 24)

        let hrByte = payload.count > 17 ? payload[17] : 0
        let hr: Int? = hrByte == 0 ? nil : Int(hrByte)

        // TODO: rr-interval count + values — community notes put a count byte
        // near the HR byte with up to 4 beat-to-beat intervals following, but
        // the exact offset needs confirming against your own capture.
        let rrIntervalsMs: [Int] = []

        let ppgGreenRaw: Int? = payload.count > 29 ? Int(payload[29]) : nil

        // TODO: this is documented as a deprecated/likely-wrong offset in
        // community sources — verify before trusting it.
        let spo2IrRaw: Int? = payload.count > 66 ? Int(payload[66]) : nil

        let ambientRaw: Int? = payload.count > 70 ? Int(payload[70]) : nil

        // TODO: IMU (accelerometer) byte offsets are not well-documented in the
        // sources used for this project. Placeholder reads nothing until you've
        // confirmed where in the frame the 3-axis data actually lives — compare
        // "device still" vs "device shaken" captures to find it, the same way
        // the GoWhoop project validated theirs.
        let accelX: Int16? = nil
        let accelY: Int16? = nil
        let accelZ: Int16? = nil

        let rawHex = payload.map { String(format: "%02x", $0) }.joined()

        return WhoopRawSample(
            timestamp: Date(),
            counter: counter,
            hr: hr,
            rrIntervalsMs: rrIntervalsMs,
            ppgGreenRaw: ppgGreenRaw,
            spo2IrRaw: spo2IrRaw,
            ambientRaw: ambientRaw,
            accelX: accelX,
            accelY: accelY,
            accelZ: accelZ,
            rawHex: rawHex
        )
    }
}

/// Standard Bluetooth SIG Heart Rate Measurement (0x2A37) parser.
/// This part IS fully specified by the public Bluetooth spec, not reverse-engineered.
enum StandardHeartRate {
    struct Reading {
        let bpm: Int
        let rrIntervalsMs: [Int]
    }

    static func parse(_ data: Data) -> Reading? {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { return nil }
        let flags = bytes[0]
        var offset = 1
        let hrFormatIsUInt16 = (flags & 0x01) != 0

        let bpm: Int
        if hrFormatIsUInt16 {
            guard bytes.count >= offset + 2 else { return nil }
            bpm = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            offset += 2
        } else {
            guard bytes.count >= offset + 1 else { return nil }
            bpm = Int(bytes[offset])
            offset += 1
        }

        // Skip energy expended field if present (bit 3)
        if (flags & 0x08) != 0 {
            offset += 2
        }

        var rrIntervals: [Int] = []
        // RR-interval values present (bit 4), each a uint16 in 1/1024 second units
        if (flags & 0x10) != 0 {
            while offset + 1 < bytes.count {
                let raw = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
                rrIntervals.append(Int((Double(raw) / 1024.0) * 1000.0))
                offset += 2
            }
        }

        return Reading(bpm: bpm, rrIntervalsMs: rrIntervals)
    }
}
