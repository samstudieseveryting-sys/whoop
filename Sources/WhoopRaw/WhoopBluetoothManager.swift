import Foundation
import CoreBluetooth
import Combine

final class WhoopBluetoothManager: NSObject, ObservableObject {
    @Published var state: String = "Idle"
    @Published var isConnected = false
    @Published var lastHR: Int?
    @Published var batteryPercent: Int?
    @Published var framesCapturedToday = 0

    private var central: CBCentralManager!
    private var strap: CBPeripheral?

    private var hrChar: CBCharacteristic?
    private var batteryChar: CBCharacteristic?
    private var cmdChar: CBCharacteristic?
    private var dataChar: CBCharacteristic?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: - Public controls

    func startScan() {
        guard central.state == .poweredOn else {
            state = "Bluetooth not ready"
            return
        }
        state = "Scanning…"
        // Scan for all peripherals advertising the standard Heart Rate service —
        // WHOOP straps advertise this even though most of the interesting data
        // lives behind the custom service.
        central.scanForPeripherals(withServices: [WhoopUUID.heartRateService], options: nil)
    }

    /// Kick off a full end-of-day sync: pull historical store, read HR/battery,
    /// and tell the strap to stop any realtime flood so it isn't draining the
    /// battery once we disconnect.
    func syncNow() {
        guard let strap else { return }
        guard let cmdChar else {
            state = "Can't sync — custom command characteristic not found (check discovery log)"
            return
        }
        state = "Requesting historical sync…"
        strap.writeValue(WhoopCommand.requestHistoricalSync(), for: cmdChar, type: .withResponse)
    }

    func disconnect() {
        if let strap { central.cancelPeripheralConnection(strap) }
    }
}

// MARK: - CBCentralManagerDelegate

extension WhoopBluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: state = "Ready"
        case .poweredOff: state = "Bluetooth is off"
        case .unauthorized: state = "Bluetooth permission denied"
        default: state = "Bluetooth unavailable"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                         advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // Grab the first match and stop scanning. If you own more than one
        // WHOOP-like device you'll want to filter on name/RSSI here instead.
        central.stopScan()
        strap = peripheral
        peripheral.delegate = self
        state = "Connecting to \(peripheral.name ?? "device")…"
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        state = "Discovering services…"
        peripheral.discoverServices([
            WhoopUUID.heartRateService,
            WhoopUUID.batteryService,
            WhoopUUID.customService
        ])
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        state = "Disconnected"
    }
}

// MARK: - CBPeripheralDelegate

extension WhoopBluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for char in chars {
            let matched: String
            switch char.uuid {
            case WhoopUUID.heartRateMeasurement:
                hrChar = char
                peripheral.setNotifyValue(true, for: char)
                matched = "heartRateMeasurement"
            case WhoopUUID.batteryLevel:
                batteryChar = char
                peripheral.setNotifyValue(true, for: char)
                peripheral.readValue(for: char)
                matched = "batteryLevel"
            case WhoopUUID.cmdToStrap:
                cmdChar = char
                matched = "cmdToStrap"
            case WhoopUUID.dataFromStrap:
                dataChar = char
                peripheral.setNotifyValue(true, for: char)
                matched = "dataFromStrap"
            default:
                matched = "unknown"
            }
            // Log every characteristic we see, matched or not — this is the
            // ground truth for whether our custom-service UUID guesses are
            // actually right on this band/firmware.
            RawFrameStore.shared.appendDiscovery(
                serviceUUID: service.uuid.uuidString,
                characteristicUUID: char.uuid.uuidString,
                properties: "\(char.properties.rawValue)",
                matched: matched
            )
        }
        if hrChar != nil && dataChar != nil {
            state = "Connected"
        } else if hrChar != nil {
            state = "Connected (HR only — custom service not found, see discovery log)"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }

        switch characteristic.uuid {
        case WhoopUUID.heartRateMeasurement:
            if let reading = StandardHeartRate.parse(data), reading.bpm > 0 {
                // A real heart rate is never 0 bpm. In practice the strap (or the
                // BLE stack) follows every genuine reading with a second,
                // all-zero notification — observed consistently in captured data
                // as a bpm:0 / all-zero-RR entry at nearly the same timestamp as
                // the real one. Discard those rather than logging them as readings.
                lastHR = reading.bpm
                RawFrameStore.shared.appendHeartRate(bpm: reading.bpm, rr: reading.rrIntervalsMs)
            }

        case WhoopUUID.batteryLevel:
            batteryPercent = data.first.map(Int.init)

        case WhoopUUID.dataFromStrap:
            let hex = data.map { String(format: "%02x", $0) }.joined()
            RawFrameStore.shared.appendRawFrame(hex: hex, source: "custom")
            framesCapturedToday += 1

            if let frame = WhoopFrame.parse(data) {
                switch frame.packetType {
                case .realtimeRawData:
                    if let sample = RecordParser.parseRealtimeSample(frame.payload) {
                        RawFrameStore.shared.appendSample(sample)
                    }
                case .historicalData:
                    // Historical frames are stored raw (above) regardless of
                    // decode support — the format for bulk history differs from
                    // the realtime record layout and isn't modeled yet here.
                    break
                default:
                    break
                }
            }

        default:
            break
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            state = "Write failed: \(error.localizedDescription)"
        }
    }
}
