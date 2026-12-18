# WhoopRaw

A small iOS app that connects to your own WHOOP 4.0 band over Bluetooth and
writes raw sensor data to a file on your phone — heart rate (via the standard
BLE Heart Rate service), plus best-effort decoding of PPG, SpO2, ambient
light, and the on-band historical store (via WHOOP's custom, reverse-engineered
service). It talks directly to the band, not to WHOOP's app or servers.

**Scope**: this is an interoperability tool for data your own hardware already
has. It does not touch your WHOOP account, subscription, or app in any way.

## What's solid vs. what's a best guess

- **Heart rate + RR intervals**: solid. These come from the standard Bluetooth
  SIG Heart Rate service (0x180D / 0x2A37), which is publicly specified, not
  reverse-engineered.
- **Battery**: solid, same reason (0x180F / 0x2A19).
- **PPG / SpO2 / ambient light / historical sync command**: best-effort, from
  public community write-ups (see `WhoopProtocol.swift` and `RecordParser.swift`
  comments for sources and caveats). Byte offsets may be wrong or may have
  changed with firmware updates — the app always writes the raw hex frame to
  disk *before* attempting to decode it, so nothing is lost if a decoder offset
  turns out to be wrong; you can re-parse later.
- **Accelerometer (IMU)**: not decoded yet — stubbed with TODOs. You'll need to
  capture frames while moving the band in known ways (still vs. shaking, the
  same validation approach the GoWhoop project used) and find the offsets
  yourself, or wire in offsets from a protocol doc you trust.

## Important limitation: no silent background capture

iOS does not allow a third-party app to maintain a Bluetooth connection, send
custom commands, and write files while fully backgrounded/killed, the way
WHOOP's own app can with its special entitlements. In practice "takes out raw
data at the end of the day" means:

- Keep the app open (screen on or phone unlocked, app foregrounded) during the
  period you want raw PPG/IMU captured, **or**
- Rely on the standard Heart Rate service, which iOS *can* keep streaming in
  the background (`bluetooth-central` background mode, already enabled in
  `project.yml`), **or**
- Open the app once at the end of the day, tap **Sync Now**, and pull the
  on-band historical store, which the strap keeps buffered internally
  regardless of whether your phone was connected during the day.

The historical-sync route is the most realistic match for "once at the end of
the day."

## Building it (no Mac required)

This repo builds on GitHub's free macOS CI runners, so you don't need Xcode or
a Mac to produce the `.ipa`.

1. Push this folder to a GitHub repo.
2. Go to the **Actions** tab → "Build WhoopRaw IPA" → **Run workflow**.
3. When it finishes, download the `WhoopRaw-ipa` artifact — it's a zip
   containing `WhoopRaw-unsigned.ipa`.

## Installing on your iPhone (Windows or Mac, no Xcode)

Use **Sideloadly** (https://sideloadly.io/), which re-signs and installs an
`.ipa` using nothing but a free Apple ID:

1. Install Sideloadly and iTunes/Apple Mobile Device Support on your PC.
2. Plug in your iPhone, open Sideloadly.
3. Drag `WhoopRaw-unsigned.ipa` onto Sideloadly, enter your Apple ID when
   prompted (used only locally to sign the app — Apple's side just issues a
   free developer certificate), and hit Start.
4. On your iPhone: Settings → General → VPN & Device Management → trust your
   Apple ID's developer profile.
5. A free Apple ID signature expires after **7 days** — Sideloadly can
   re-sideload in a couple of clicks when that happens. A $99/year Apple
   Developer account removes that limit if this becomes a daily-driver app.

## Using the app

1. Open it, tap **Connect to Band** (make sure the official WHOOP app isn't
   actively connected — the strap generally serves one phone connection at a
   time).
2. Leave it foregrounded while you want PPG/IMU captured, or just use it
   end-of-day:
3. Tap **Sync Now** to request the historical store.
4. Tap **Export Today's Raw Data** to get a share sheet — send the `.jsonl`
   files to Files app, AirDrop, email, whatever you want.

Each day gets its own files: `YYYY-MM-DD_raw.jsonl` (every frame, undecoded),
`YYYY-MM-DD_decoded.jsonl` (parsed realtime samples), `YYYY-MM-DD_hr.jsonl`
(standard heart rate stream).

## Project layout

```
project.yml                        XcodeGen spec (generates the .xcodeproj)
Sources/WhoopRaw/
  WhoopRawApp.swift                App entry point
  ContentView.swift                UI: connect, sync, export
  WhoopBluetoothManager.swift      CoreBluetooth: scan/connect/subscribe/write
  WhoopProtocol.swift              UUIDs, CRC32, frame build/parse, commands
  RecordParser.swift               Decodes realtime + standard HR payloads
  RawFrameStore.swift              Writes raw + decoded JSONL to disk
.github/workflows/build.yml        CI build → unsigned .ipa artifact
```

## Extending the decoder

If you capture your own traffic (Android `btsnoop_hci.log` + Wireshark
filtered on `btatt`, or a BLE sniffer), cross-check it against
`RecordParser.swift`'s TODOs and adjust offsets. Keep the raw-frame-first
design — decode as a second pass over stored bytes, never as the only copy.
