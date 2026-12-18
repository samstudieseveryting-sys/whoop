import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var ble: WhoopBluetoothManager
    @State private var showShareSheet = false
    @State private var filesToShare: [URL] = []

    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                statusCard

                HStack(spacing: 16) {
                    Button(ble.isConnected ? "Connected" : "Connect to Band") {
                        ble.startScan()
                    }
                    .disabled(ble.isConnected)
                    .buttonStyle(.borderedProminent)

                    Button("Sync Now") {
                        ble.syncNow()
                    }
                    .disabled(!ble.isConnected)
                    .buttonStyle(.bordered)
                }

                Button("Export Today's Raw Data") {
                    filesToShare = RawFrameStore.shared.todaysFiles()
                    showShareSheet = true
                }
                .buttonStyle(.bordered)
                .disabled(RawFrameStore.shared.todaysFiles().isEmpty)

                Spacer()

                Text("Files land in Files app → On My iPhone → WhoopRaw → WhoopRawData")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding()
            .navigationTitle("WHOOP Raw")
        }
        .sheet(isPresented: $showShareSheet) {
            ShareSheet(items: filesToShare)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ble.state)
                .font(.headline)
            HStack {
                Label("\(ble.lastHR.map(String.init) ?? "--") bpm", systemImage: "heart.fill")
                Spacer()
                Label("\(ble.batteryPercent.map { "\($0)%" } ?? "--")", systemImage: "battery.100")
            }
            Text("\(ble.framesCapturedToday) raw frames captured today")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.ultraThinMaterial)
        .cornerRadius(12)
    }
}

/// Thin wrapper around UIActivityViewController so the Files/AirDrop/Save-to-Files
/// share sheet works for exporting the JSONL files.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
