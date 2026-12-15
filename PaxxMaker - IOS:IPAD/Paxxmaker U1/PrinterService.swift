import SwiftUI
import WebKit
import Combine
import Darwin
import CoreNFC
import UserNotifications
import WidgetKit
import ActivityKit
import StoreKit
import WatchConnectivity
import AVKit
import AVFoundation
import Security
#if canImport(CSSH)
import CSSH
#endif

// MARK: - Models
struct PrinterFile: Identifiable {
    let id = UUID()
    let filename: String
    let size: Int
    let modified: Double
    var displayName: String { filename.replacingOccurrences(of: ".gcode", with: "") }
    var formattedSize: String {
        let kb = Double(size) / 1024
        return kb > 1024 ? String(format: "%.1f MB", kb/1024) : String(format: "%.0f KB", kb)
    }
    var formattedDate: String {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: modified))
    }
}

// Codable mirror of PrinterWidgetEntry — keeps widget data in sync without importing the widget target
struct PrinterWidgetEntryData: Codable {
    var id: String; var name: String; var printState: String; var filename: String
    var progress: Double; var extruderTemp: Double; var bedTemp: Double
    var timeElapsed: Int; var themeHex: String
    var spoolSlots: [SlotMirror]?
    var motorTempX: Double?
    var motorTempY: Double?
    var chamberTemp: Double?
    var extruderTemps: [Double]?

    // Mirrors SpoolSlotData from PaxxMakerShared (same JSON keys)
    struct SlotMirror: Codable {
        var colorHex: String; var material: String; var detected: Bool
    }
}

// MARK: - Live Activity Attributes (must match PaxxMakerShared.swift in widget target)
nonisolated struct PaxxMakerWidgetAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        var printState: String
        var progress: Double
        var extruderTemp: Double
        var bedTemp: Double
        var timeElapsed: Int
        /// Position in the file, sent alongside the slicer estimate by the
        /// printer bridge. Optional: pushes from an older bridge still decode.
        var progressFile: Double? = nil
        /// The file being printed (must match the widget's copy).
        var filename: String? = nil

        /// What to display. Follows the user's choice in Settings → Extra
        /// Features; falls back to the slicer value when an older bridge
        /// doesn't send the file position.
        var shownProgress: Double {
            let useFile = UserDefaults(suiteName: "group.paxxmaker.u1")?
                .bool(forKey: "progress_use_file") ?? false
            return useFile ? (progressFile ?? progress) : progress
        }
    }
    var printerName: String
    var filename: String

    /// Where the app leaves the current print's thumbnail (LiveActivityThumb).
    nonisolated static func thumbnailURL(printer: String) -> URL? {
        let safe = String(printer.map { $0.isLetter || $0.isNumber ? $0 : "_" })
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.paxxmaker.u1")?
            .appendingPathComponent("la_thumb_\(safe).png")
    }

    /// Last known file name per printer, for the Live Activity (read by the widget).
    nonisolated static func rememberFile(_ name: String, printer: String) {
        guard !name.isEmpty else { return }
        UserDefaults(suiteName: "group.paxxmaker.u1")?.set(name, forKey: "la_file_\(printer)")
    }
}

struct FilamentSlot: Identifiable {
    let id: Int
    var color: Color
    var colorHex: String
    var material: String
    var detected: Bool
}

// Codable snapshot of a slot for the per-printer offline cache (Color itself
// isn't Codable — colorHex is enough to rebuild it).
struct SlotCache: Codable {
    let id: Int
    let colorHex: String
    let material: String
    let detected: Bool
}

// MARK: - Color Extensions
extension Color {
    init?(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard h.count == 6, let val = UInt64(h, radix: 16) else { return nil }
        self.init(red: Double((val >> 16) & 0xFF)/255,
                  green: Double((val >> 8) & 0xFF)/255,
                  blue: Double(val & 0xFF)/255)
    }

    func toHex() -> String? {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "%02X%02X%02X", Int(r*255), Int(g*255), Int(b*255))
    }
    var hexString: String { toHex() ?? "888888" }
}

// MARK: - Array Safe Subscript
extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - PrinterService
class PrinterService: ObservableObject {
    @Published var baseURL: String
    let name: String
    @Published var extruderCount: Int

    @Published var printState: String = "unknown"
    @Published var filename: String = ""
    @Published var progress: Double = 0.0
    @Published var extruderTemps: [Double] = [0.0, 0.0, 0.0, 0.0]
    @Published var extruderTargets: [Double] = [0.0, 0.0, 0.0, 0.0]
    @Published var bedTemp: Double = 0.0
    @Published var bedTarget: Double = 0.0
    @Published var chamberTemp: Double = 0.0
    @Published var hasChamber: Bool = false
    @Published var lastGCodeError: String? = nil
    /// U1: faults the printer reports right now (exception_manager), most serious first.
    @Published var faults: [PrinterFault] = []
    /// U1: what it is busy with (machine_state_manager) — shown in the
    /// progress tile while heating, checking the plate, loading filament …
    @Published var machineMainState = 0
    @Published var machineActionCode = 0
    var machineActivity: String? {
        guard isOnline, !isViaLiveActivity else { return nil }
        return MachineActivity.text(main: machineMainState, action: machineActionCode)
    }
    @Published var fanSpeed: Double = 0.0
    @Published var cavityFanSpeed: Double = 0.0
    @Published var chamberLedOn: Bool = false
    @Published var isGCodeRunning: Bool = false   // idle_timeout.state == "Printing" outside of an actual file print
    @Published var speedFactor: Double = 1.0
    @Published var extrudeFactor: Double = 1.0
    @Published var motorTempX: Double? = nil
    @Published var motorTempY: Double? = nil
    @Published var mcuTemp: Double? = nil
    @Published var piTemp: Double? = nil
    @Published var currentDraw: Double = 0
    @Published var purifierDetected: Bool = false
    @Published var purifierExhaustSpeed: Double = 0
    @Published var purifierInnerSpeed: Double = 0
    @Published var purifierInnerRPM: Double = 0
    @Published var printTimeElapsed: Int = 0
    @Published var isLoading: Bool = false
    @Published var files: [PrinterFile] = []
    @Published var isLoadingFiles: Bool = false
    @Published var fileError: String? = nil
    @Published var fileThumbnails: [String: URL] = [:]
    @Published var filamentSlots: [FilamentSlot] = (0..<4).map {
        FilamentSlot(id: $0, color: .gray, colorHex: "888888", material: "–", detected: false)
    } {
        // Cache the slots so the "Spools" tile keeps its last content offline /
        // at launch (fetches never reset on failure, only on real responses).
        didSet {
            let cache = filamentSlots.map { SlotCache(id: $0.id, colorHex: $0.colorHex, material: $0.material, detected: $0.detected) }
            if let data = try? JSONEncoder().encode(cache) { UserDefaults.standard.set(data, forKey: "slots_\(name)") }
        }
    }
    @Published var nozzleDiameters: [Double] = [0.4, 0.4, 0.4, 0.4]
    @Published var nozzleDiametersLoaded: [Bool] = [false, false, false, false]
    @Published var switchCounts: [Int] = [0, 0, 0, 0]
    @Published var activeExtruderIndex: Int = -1
    // Temperature of the nozzle currently in use. Falls back to the first nozzle
    // (or the hottest, if none is flagged active) so widget/Live Activity never
    // show a cold idle nozzle while another one is doing the printing.
    var activeExtruderTemp: Double {
        if activeExtruderIndex >= 0, let t = extruderTemps[safe: activeExtruderIndex] { return t }
        return extruderTemps.max() ?? extruderTemps.first ?? 0
    }
    @Published var isOnline: Bool = false
    // True when the shown status comes from the Live Activity push (printer LAN
    // unreachable), not a live LAN connection — used to hide the "LIVE" badge.
    @Published var isViaLiveActivity: Bool = false
    /// Input lock: the dashboard's control tiles ignore touches (the printer
    /// screen keeps mirroring). Kept per printer across launches.
    @Published var inputLocked: Bool = false { didSet { UserDefaults.standard.set(inputLocked, forKey: "input_lock_\(name)") } }
    // Spoolman (via Moonraker) — set when the printer's Moonraker has the
    // [spoolman] component connected; activeSpoolId is the spool it deducts from.
    // Cached per printer: once Spoolman has been seen, the tile keeps showing
    // (even offline / at launch). It only hides again when a live connection
    // reports no Spoolman (a 404), never on a mere network failure.
    // paxx12 >= 1.5.x owns the spool assignment itself (Moonraker component
    // "spoollink"): it exposes print_task_config.filament_spool_id per slot and
    // deliberately clears Moonraker's single active spool right after it is set.
    // Detected by FEATURE, not version, so it also holds for future builds.
    @Published var fwSpoolLink: Bool = false {
        didSet { UserDefaults.standard.set(fwSpoolLink, forKey: "fw_spoollink_\(name)") }
    }
    @Published var fwSlotSpoolIds: [Int] = [0, 0, 0, 0]   // 0 = unassigned
    // paxx12's own "Filament Manager" page (/filament/). Its presence is what
    // unlocks the Spoollink screen in the app.
    @Published var spoollinkAvailable: Bool = false {
        didSet {
            UserDefaults.standard.set(spoollinkAvailable, forKey: "spoollink_avail_\(name)")
        }
    }
    // False only when the printer's command list was read and SET_SPOOL_ID is
    // missing (filament tag detection switched off in the firmware config).
    @Published var spoollinkCommandsReady: Bool = true
    /// True only once the printer's command list was read and has SET_SPOOL_ID.
    /// Automatic (not user-triggered) commands wait for this — an unknown
    /// command shows up as a GCode error on the U1's screen.
    var spoollinkCommandsConfirmed = false
    @Published var slotCardUIDs: [String] = ["", "", "", ""]   // RFID card UID per channel
    // Cached like the spool tile, so painting and the G-code preview show the
    // last loaded colours while the printer is off.
    @Published var slotMaterials: [String] = ["", "", "", ""] { didSet { cacheChannelInfo() } }
    @Published var slotVendors: [String] = ["", "", "", ""] { didSet { cacheChannelInfo() } }
    @Published var slotColorHexes: [String] = ["", "", "", ""] { didSet { cacheChannelInfo() } }   // RRGGBB per channel
    @Published var slotSubtypes: [String] = ["", "", "", ""]
    // What the RFID tag itself reports (may differ from the loaded config).
    @Published var tagVendors: [String] = ["", "", "", ""]
    @Published var tagTypes: [String] = ["", "", "", ""]
    @Published var tagSubtypes: [String] = ["", "", "", ""]
    @Published var tagColorHexes: [String] = ["", "", "", ""]
    @Published var tagTempMin: [Int] = [0, 0, 0, 0]
    @Published var tagTempMax: [Int] = [0, 0, 0, 0]
    // card UID -> Spoolman spool id. The UID travels with the physical spool, so
    // this is what lets an assignment follow when spools/tags are swapped. Kept
    // in the service (not a view) so tracking stays correct with the UI closed.
    private var spoolCardIndex: [String: Int] = [:]

    func refreshSpoolCardIndex() {
        let host = UserDefaults.standard.string(forKey: "spoolman_url") ?? ""
        guard !host.isEmpty, let svc = SpoolmanService(rawHost: host) else { return }
        Task { [weak self] in
            guard let list = try? await svc.spools(includeArchived: false) else { return }
            var map: [String: Int] = [:]
            for sp in list { for uid in sp.cardUIDs { map[uid] = sp.id } }
            await MainActor.run {
                guard let self else { return }
                self.spoolCardIndex = map
                self.resolveSlotAssignments()
            }
        }
    }

    /// A choice the USER made — from the nozzle list or from Spoollink. Besides
    /// the mapping it moves the nozzle's RFID tag onto the chosen spool, so the
    /// tag can't point at the old one and silently revert the change on the next
    /// resolve. That makes both screens overwrite each other symmetrically.
    func assignSpoolManually(channel ch: Int, spoolId: Int?) {
        assignSpool(channel: ch, spoolId: spoolId)
        let uid = (slotCardUIDs[safe: ch] ?? "").uppercased()
        guard !uid.isEmpty else { return }
        relinkCardUID(uid, to: spoolId, channel: ch)
    }

    /// A tag read with the PHONE (no printer involved): give its UID to the
    /// chosen spool in Spoolman. If that tag currently sits in one of the
    /// printer's channels, that channel follows right away.
    func linkCardUID(_ uid: String, to spoolId: Int) {
        let u = uid.uppercased()
        if let ch = slotCardUIDs.firstIndex(where: { $0.uppercased() == u }) {
            assignSpool(channel: ch, spoolId: spoolId)
        }
        relinkCardUID(u, to: spoolId, channel: nil)
    }

    /// spoollink keeps a copy of the resolved spool per card UID in
    /// extended/spoollink/<UID>.json and reads THAT instead of asking Spoolman
    /// again. Without rewriting it, a re-assignment stays invisible to the
    /// printer — which is why a tag could only be pointed at one spool.
    func syncSpoollinkCache(uid: String, spoolId: Int?) async {
        let name = uid.uppercased() + ".json"
        guard let spoolId else {
            _ = await deleteConfigFile(path: "extended/spoollink", filename: name)
            return
        }
        var host = UserDefaults.standard.string(forKey: "spoolman_url") ?? ""
        guard !host.isEmpty else { return }
        if !host.hasPrefix("http") { host = "http://" + host }
        guard let url = URL(string: "\(host)/api/v1/spool/\(spoolId)"),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        _ = await uploadConfigFile(path: "extended/spoollink", filename: name, data: data)
    }

    private func uploadConfigFile(path: String, filename: String, data: Data) async -> Bool {
        guard let url = URL(string: "\(baseURL)/server/files/upload") else { return false }
        let boundary = "----paxx\(UUID().uuidString)"
        var req = URLRequest(url: url, timeoutInterval: 25); req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        var body = Data()
        func field(_ n: String, _ v: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(n)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(v)\r\n".data(using: .utf8)!)
        }
        field("root", "config")
        field("path", path)
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/json\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return code == 200 || code == 201
    }

    private func deleteConfigFile(path: String, filename: String) async -> Bool {
        guard let url = URL(string: "\(baseURL)/server/files/config/\(path)/\(filename)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 12); req.httpMethod = "DELETE"
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return code == 200 || code == 204
    }

    /// Make `uid` belong to exactly one spool: remove it everywhere else, add it
    /// to the target. Keeps other UIDs on those spools intact.
    private func relinkCardUID(_ uid: String, to spoolId: Int?, channel: Int? = nil) {
        let host = UserDefaults.standard.string(forKey: "spoolman_url") ?? ""
        guard !host.isEmpty, let svc = SpoolmanService(rawHost: host) else { return }
        Task { [weak self] in
            guard let list = try? await svc.spools(includeArchived: false) else { return }
            func store(_ id: Int, _ uids: [String]) async {
                _ = try? await svc.updateSpool(id, ["extra": ["card_uids": "\"\(uids.joined(separator: ","))\""]])
            }
            for sp in list where sp.cardUIDs.contains(uid) && sp.id != spoolId {
                await store(sp.id, sp.cardUIDs.filter { $0 != uid })
            }
            if let target = spoolId, let sp = list.first(where: { $0.id == target }),
               !sp.cardUIDs.contains(uid) {
                await store(target, sp.cardUIDs + [uid])
            }
            // Rewrite the printer's own cache for this UID, otherwise it keeps
            // resolving the tag to the previous spool.
            await self?.syncSpoollinkCache(uid: uid, spoolId: spoolId)
            await MainActor.run {
                self?.refreshSpoolCardIndex()
                // Rewriting the tag link and the cache is not enough on its own:
                // SpoolLink only writes Klipper's filament_spool_id when it
                // resolves a tag, so ask it to read that channel's tag again.
                // Otherwise Klipper keeps reporting "no spool" while the app
                // already shows the new one. Skipped mid-print — re-reading the
                // tags is not something to do while the printer is running.
                if let self, let ch = channel, self.printState != "printing" {
                    self.spoollinkReadTags(channel: ch)
                }
            }
        }
    }

    /// Single source of truth for "which spool sits on which nozzle":
    ///  1. the spool its RFID tag belongs to — the tag travels with the spool,
    ///  2. otherwise the firmware's own assignment,
    ///  3. otherwise whatever was set by hand.
    /// The result is written to BOTH our hook mapping and the firmware, so the
    /// two can't drift apart and end up deducting from the wrong spool.
    func resolveSlotAssignments() {
        for ch in 0..<4 {
            let uid = (slotCardUIDs[safe: ch] ?? "").uppercased()
            var want: Int? = nil
            if !uid.isEmpty, let byTag = spoolCardIndex[uid] {
                want = byTag
            } else if let fw = fwSlotSpoolIds[safe: ch], fw > 0 {
                want = fw
            }
            guard let want else { continue }
            if (mcSlotSpools[safe: ch] ?? -1) != want { setSlotSpool(ch, want) }
            if spoollinkCommandsConfirmed, (fwSlotSpoolIds[safe: ch] ?? 0) != want {
                spoollinkAssign(channel: ch, spoolId: want)
            }
        }
    }

    /// True when a tag was read for that channel and it disagrees with what the
    /// printer currently has loaded (vendor / type / subtype / colour).
    func tagMismatch(_ i: Int) -> Bool {
        guard let t = tagTypes[safe: i], let v = tagVendors[safe: i],
              !(t.isEmpty && v.isEmpty) else { return false }
        func differs(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b, !a.isEmpty, !b.isEmpty else { return false }
            return a.caseInsensitiveCompare(b) != .orderedSame
        }
        return differs(v, slotVendors[safe: i])
            || differs(t, slotMaterials[safe: i])
            || differs(tagSubtypes[safe: i], slotSubtypes[safe: i])
            || differs(tagColorHexes[safe: i], slotColorHexes[safe: i])
    }

    /// Remembers which tag state was already pushed per channel, so a tag the
    /// printer refuses to take over is applied ONCE and not on every poll.
    private var autoAppliedTagSig = ["", "", "", ""]

    /// A tag that disagrees with the printer's loaded filament is applied by
    /// itself — the same thing the "Apply tag to printer" button does. Skipped
    /// while printing: rewriting the loaded filament config mid-job is not safe.
    private func autoApplyTagMismatches() {
        guard fwSpoolLink, printState != "printing" else { return }
        for ch in 0..<4 {
            let sig = [tagVendors[safe: ch] ?? "", tagTypes[safe: ch] ?? "",
                       tagSubtypes[safe: ch] ?? "", tagColorHexes[safe: ch] ?? ""]
                        .joined(separator: "|")
            guard tagMismatch(ch) else {
                // In sync again — forget it, so a later mismatch is applied too.
                autoAppliedTagSig[ch] = ""
                continue
            }
            guard autoAppliedTagSig[ch] != sig else { continue }
            autoAppliedTagSig[ch] = sig
            applyTagToPrinter(channel: ch)
        }
    }

    /// Push the tag's own values into the printer's loaded configuration —
    /// the app-side equivalent of the web UI's "Apply RFID to Printer".
    func applyTagToPrinter(channel i: Int) {
        guard (0..<4).contains(i) else { return }
        let vendor = (tagVendors[safe: i] ?? "").isEmpty ? "Generic" : tagVendors[i]
        let type = tagTypes[safe: i] ?? ""
        guard !type.isEmpty else { return }
        let sub = tagSubtypes[safe: i] ?? ""
        let color = tagColorHexes[safe: i] ?? ""
        var parts = ["SET_PRINT_FILAMENT_CONFIG",
                     "CONFIG_EXTRUDER=\(i)",
                     "VENDOR=\"\(vendor)\"",
                     "FILAMENT_TYPE=\(type)",
                     "FILAMENT_SUBTYPE=\"\(sub)\""]
        parts.append("COLOR_NUMS=\(color.isEmpty ? 0 : 1)")
        parts.append("COLORS=\(color)")
        parts.append(contentsOf: ["MULTI_MODE=0", "ALPHA=255", "FORCE=1"])
        sendGCode(parts.joined(separator: " "), quiet: true)
        scheduleSpoollinkRefresh()
    }

    // What the "Active Spool" tile should show.
    // Old firmware: Moonraker's active spool. New firmware: the spool of the
    // currently active nozzle — the firmware's own assignment if it has one
    // (RFID-tagged spools), otherwise our per-nozzle mapping.
    // The one place that decides which spool sits on a nozzle. Every view has to
    // go through this — a second, differently ordered lookup elsewhere is what
    // made the colours flip back and forth between polls.
    // resolveSlotAssignments() already weighed tag > firmware > manual and wrote
    // the answer into mcSlotSpools, so that is the truth; the firmware value is
    // only a fallback, otherwise its stale entry resurfaces after a re-link.
    func resolvedSpoolId(forChannel ch: Int) -> Int? {
        if let own = mcSlotSpools[safe: ch], own > 0 { return own }
        if let fw = fwSlotSpoolIds[safe: ch], fw > 0 { return fw }
        return nil
    }

    var effectiveActiveSpoolId: Int? {
        guard fwSpoolLink else { return activeSpoolId }
        return resolvedSpoolId(forChannel: max(0, activeExtruderIndex))
    }

    @Published var spoolmanConnected: Bool = false {
        didSet { UserDefaults.standard.set(spoolmanConnected, forKey: "spoolman_connected_\(name)") }
    }
    /// Moonraker HAS a [spoolman] component — independent of whether its link
    /// to the Spoolman server is up right now. The "Active Spool" tile is
    /// gated on this: `spoolmanConnected` flaps with a weak Wi-Fi link to the
    /// Spoolman host, and a tile that comes and goes shifts every tile after
    /// it — the dashboard then no longer matches the edit-mode layout.
    @Published var spoolmanAvailable: Bool = false {
        didSet { UserDefaults.standard.set(spoolmanAvailable, forKey: "spoolman_available_\(name)") }
    }
    @Published var activeSpoolId: Int? = nil
    // 4-color Spoolman auto-tracking hook (U1 / multi-nozzle only). The hook is
    // a Klipper delayed_gcode watcher (extended/klipper/spoolman_multicolor.cfg)
    // that switches the active Spoolman spool to match the active nozzle.
    @Published var mcHookInstalled: Bool = false   // _SPOOLMAN_MAP macro present
    @Published var mcAutoTracking: Bool = false    // watcher enabled flag
    @Published var mcSlotSpools: [Int] = [-1, -1, -1, -1]  // spool id per nozzle
    @Published var mcBusy: Bool = false            // install/remove in progress
    @Published var mcStatusMsg: String? = nil      // last install/remove message
    @Published var lastSeenDate: Date? = nil
    @Published var printTimeRemaining: Int = 0
    @Published var extruderTempHistories: [[Double]] = Array(repeating: [], count: 4)
    @Published var bedTempHistory: [Double] = []
    var apiKey: String = ""
    var themeHex: String = "0A84FF"
    var printerType: PrinterConfig.PrinterType = .snapmakerU1
    @Published var singleNozzleFilamentColorHex: String = "FF8800"
    // Single nozzle (Klipper): live Z offset (gcode_move.homing_origin), whether
    // a probe is fitted, the printer's macros (lowercased) and the bed mesh.
    @Published var zOffset: Double = 0
    @Published var hasProbe = false
    @Published var klipperMacros: Set<String> = []
    private var catalogTick = 0
    /// Moonraker answered that it has no [spoolman] while the printer was online.
    private var spoolmanMissingConfirmed = false
    private var spoolman404Streak = 0
    /// Klipper holds changes (e.g. an applied Z offset) for SAVE_CONFIG.
    @Published var configSavePending = false
    /// Phone in landscape: the dashboard's bar buttons sit in the page's side
    /// rail (PrintControlView) — edit mode and the emergency stop's question
    /// are passed through here.
    @Published var dashEditing = false
    @Published var emergencyRequest = 0
    @Published var bedMesh: BedMesh? = nil
    // Persisted like spoolmanConnected: the tile keeps its last known visibility
    // while the printer is unreachable, and only a live answer changes it.
    @Published var webcamConfigured: Bool = true {
        didSet { UserDefaults.standard.set(webcamConfigured, forKey: "tilevis_cam_\(name)") }
    }
    @Published var webcamStreamURL: URL?
    @Published var webcamRotation: Int = 0
    @Published var webcamMirrorH: Bool = false
    @Published var webcamMirrorV: Bool = false
    @Published var webcam2StreamURL: URL? {
        didSet {
            let k = "tilevis_cam2_\(name)"
            if let u = webcam2StreamURL { UserDefaults.standard.set(u.absoluteString, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }
    @Published var webcam2Rotation: Int = 0
    @Published var webcam2MirrorH: Bool = false
    @Published var webcam2MirrorV: Bool = false
    private var webcamConfigLoaded = false
    @Published var totalJobs: Int = 0
    @Published var totalPrintTime: Double = 0
    @Published var totalFilamentUsedMm: Double = 0
    @Published var longestPrintTime: Double = 0

    var pushMode: PrinterConfig.PushMode = .off
    var cloudflareNotifySecret: String = ""
    var smartPlugType: PrinterConfig.SmartPlugType = .tuya
    var smartPlugIP: String = ""
    var smartPlugDeviceID: String = ""
    var smartPlugLocalKey: String = ""
    var energyTrackingEnabled: Bool = false

    // Manual camera rotation: preferably stored ON THE PRINTER via Moonraker's
    // webcam API (then Fluidd/Mainsail show it the same way). Webcams sourced
    // from a config file (e.g. the U1's) are read-only there — those fall back
    // to a local per-app rotation. Both are applied on top of each other.
    @Published var webcamUserRotation: Int = 0
    @Published var webcam2UserRotation: Int = 0
    var webcamName = ""
    var webcam2Name = ""

    func loadUserCamRotations() {
        // Manual rotation is a single-nozzle feature — clear any leftover
        // value on the U1 so its stream always shows unrotated.
        guard printerType == .singleNozzle else {
            webcamUserRotation = 0; webcam2UserRotation = 0
            UserDefaults.standard.removeObject(forKey: "camUserRot1_\(name)")
            UserDefaults.standard.removeObject(forKey: "camUserRot2_\(name)")
            return
        }
        webcamUserRotation  = UserDefaults.standard.integer(forKey: "camUserRot1_\(name)")
        webcam2UserRotation = UserDefaults.standard.integer(forKey: "camUserRot2_\(name)")
    }

    func rotateCamera(_ cam: Int) {
        let camName = cam == 2 ? webcam2Name : webcamName
        let mrRot   = cam == 2 ? webcam2Rotation : webcamRotation
        let usrRot  = cam == 2 ? webcam2UserRotation : webcamUserRotation
        let newRot  = (mrRot + usrRot + 90) % 360

        // Local fallback: for read-only (config-sourced) webcams that reject
        // writes. Adds 90° on top of whatever the printer reports, per printer.
        func fallbackLocal() {
            DispatchQueue.main.async {
                if cam == 2 {
                    self.webcam2UserRotation = (self.webcam2UserRotation + 90) % 360
                    UserDefaults.standard.set(self.webcam2UserRotation, forKey: "camUserRot2_\(self.name)")
                } else {
                    self.webcamUserRotation = (self.webcamUserRotation + 90) % 360
                    UserDefaults.standard.set(self.webcamUserRotation, forKey: "camUserRot1_\(self.name)")
                }
            }
        }

        // Adopt an authoritative server value and clear the local offset, so the
        // two can never stack into a wrong (e.g. upside-down) angle.
        func adoptServer(_ rot: Int) {
            DispatchQueue.main.async {
                if cam == 2 {
                    self.webcam2Rotation = rot
                    self.webcam2UserRotation = 0
                    UserDefaults.standard.set(0, forKey: "camUserRot2_\(self.name)")
                } else {
                    self.webcamRotation = rot
                    self.webcamUserRotation = 0
                    UserDefaults.standard.set(0, forKey: "camUserRot1_\(self.name)")
                }
            }
        }

        // Ambiguous result (timeout / no HTTP / 5xx): the printer may or may not
        // have applied the write. Re-read the list and trust the printer — adopt
        // its value if it took the change, else a single local step. This is what
        // prevents the double-apply that flipped the image upside down.
        func reconcile() {
            guard let listURL = URL(string: "\(baseURL)/server/webcams/list") else { fallbackLocal(); return }
            var greq = URLRequest(url: listURL, timeoutInterval: 8)
            if !apiKey.isEmpty { greq.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
            URLSession.shared.dataTask(with: greq) { [weak self] data, _, _ in
                guard self != nil else { return }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let result = json["result"] as? [String: Any],
                      let cams = result["webcams"] as? [[String: Any]],
                      let entry = cams.first(where: { ($0["name"] as? String) == camName }),
                      let serverRot = entry["rotation"] as? Int else {
                    fallbackLocal(); return
                }
                if serverRot == newRot { adoptServer(serverRot) } else { fallbackLocal() }
            }.resume()
        }

        guard !isDemoMode, !camName.isEmpty,
              let url = URL(string: "\(baseURL)/server/webcams/item") else { fallbackLocal(); return }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": camName, "rotation": newRot])
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, err in
            guard self != nil else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode
            if err == nil, code == 200 {
                adoptServer(newRot)                       // stored on the printer
            } else if let code, (400..<500).contains(code) {
                fallbackLocal()                           // definitively rejected → read-only cam
            } else {
                reconcile()                               // timeout / 5xx / no HTTP → verify, don't double
            }
        }.resume()
    }

    private var timer: Timer?
    // Independent from the adaptive status `timer` (which gets replaced whenever
    // the poll interval changes) so a Spoolman spool change made externally
    // (Fluidd/Klipper) always auto-refreshes at a steady ~3 s.
    private var spoolTimer: Timer?
    private var laObserverTask: Task<Void, Never>?
    private var laObserverActivityID: String?
    private var filamentPollTick: Int = 0
    private var spoolmanRecheckTick: Int = 0
    private var mcHookPollTick: Int = 0
    private var previousPrintState: String = "unknown"
    private var previousFilamentDetected: Bool? = nil
    private var currentPollInterval: TimeInterval = 3.0
    // Byte range of the ACTUAL print gcode, from Moonraker's file metadata.
    // The printer's own display measures progress across this range, not across
    // the whole file — start gcode (heating, levelling) and end gcode sit
    // outside it. Cached per filename; one fetch per print.
    /// Channels seen holding filament at ANY point during the current print.
    /// Needed because a runout wipes everything about that channel — type,
    /// vendor, spool id all go to NONE/0 — so a single sample cannot tell a
    /// channel that ran out from one that was never loaded. Accumulating over
    /// the print also survives the sensor blip while loading, which is what
    /// made a snapshot taken at print start useless.
    private var everOccupied = [Bool](repeating: false, count: 4)

    private var metaFilename = ""
    private var gcodeStartByte: Double?
    private var gcodeEndByte: Double?

    private var currentActivity: Activity<PaxxMakerWidgetAttributes>?
    private var activityTokenTask: Task<Void, Never>?

    init(baseURL: String, name: String, extruderCount: Int = 4, printerType: PrinterConfig.PrinterType = .snapmakerU1, apiKey: String = "") {
        self.baseURL = baseURL
        self.name = name
        self.extruderCount = extruderCount
        self.printerType = printerType
        self.apiKey = apiKey
        self.singleNozzleFilamentColorHex = UserDefaults.standard.string(forKey: "sn_filament_\(name)") ?? "FF8800"
        // Restore last known Spoolman availability so the tile survives offline
        // starts; a live 404 will clear it again.
        self.spoolmanConnected = UserDefaults.standard.bool(forKey: "spoolman_connected_\(name)")
        self.spoolmanAvailable = UserDefaults.standard.object(forKey: "spoolman_available_\(name)") as? Bool ?? self.spoolmanConnected
        // A tag linked from the Spoolman window (no printer chosen there):
        // every printer takes it over — its channel and its spoollink cache.
        NotificationCenter.default.addObserver(forName: .paxxCardUIDLinked, object: nil, queue: .main) { [weak self] n in
            guard let self, let uid = n.userInfo?["uid"] as? String, let sid = n.userInfo?["spool"] as? Int else { return }
            self.linkCardUID(uid, to: sid)
        }
        self.fwSpoolLink = UserDefaults.standard.bool(forKey: "fw_spoollink_\(name)")
        self.spoollinkAvailable = UserDefaults.standard.bool(forKey: "spoollink_avail_\(name)")
        // Same for the other conditionally-visible tiles, so the dashboard keeps
        // its shape until the printer answers again.
        if let camVis = UserDefaults.standard.object(forKey: "tilevis_cam_\(name)") as? Bool {
            self.webcamConfigured = camVis
        }
        if let cam2 = UserDefaults.standard.string(forKey: "tilevis_cam2_\(name)") {
            self.webcam2StreamURL = URL(string: cam2)
        }
        // Restore cached statistics + filament slots so those tiles show the last
        // known values offline / at launch instead of "no data" / empty slots.
        let ud = UserDefaults.standard
        self.totalJobs = ud.integer(forKey: "stats_jobs_\(name)")
        self.totalPrintTime = ud.double(forKey: "stats_time_\(name)")
        self.totalFilamentUsedMm = ud.double(forKey: "stats_fil_\(name)")
        self.longestPrintTime = ud.double(forKey: "stats_longest_\(name)")
        self.inputLocked = ud.bool(forKey: "input_lock_\(name)")
        if let data = ud.data(forKey: "slots_\(name)"),
           let cache = try? JSONDecoder().decode([SlotCache].self, from: data), cache.count == 4 {
            self.filamentSlots = cache.map {
                FilamentSlot(id: $0.id, color: Color(hex: $0.colorHex) ?? .gray,
                             colorHex: $0.colorHex, material: $0.material, detected: $0.detected)
            }
        }
        if let data = ud.data(forKey: "channels_\(name)"),
           let c = try? JSONDecoder().decode([String: [String]].self, from: data),
           let cols = c["cols"], let mats = c["mats"], let vends = c["vends"], cols.count == 4, mats.count == 4, vends.count == 4 {
            self.slotColorHexes = cols; self.slotMaterials = mats; self.slotVendors = vends
        }
        loadUserCamRotations()
        startPolling()
    }
    deinit { timer?.invalidate(); spoolTimer?.invalidate(); laObserverTask?.cancel() }

    private func cacheChannelInfo() {
        guard slotColorHexes.count == 4, slotMaterials.count == 4, slotVendors.count == 4,
              slotColorHexes.contains(where: { !$0.isEmpty }) || slotMaterials.contains(where: { !$0.isEmpty }) else { return }
        if let data = try? JSONEncoder().encode(["cols": slotColorHexes, "mats": slotMaterials, "vends": slotVendors]) {
            UserDefaults.standard.set(data, forKey: "channels_\(name)")
        }
    }

    var offlineSinceLabel: String {
        guard let date = lastSeenDate else {
            return lz(en: "Offline", de: "Offline", fr: "Hors ligne", es: "Sin conexión", pt: "Offline", it: "Offline", zh: "离线", tr: "Çevrimdışı", ru: "Не в сети", pl: "Offline")
        }
        let s = Int(-date.timeIntervalSinceNow)
        if s < 10 { return lz(en: "just now", de: "gerade eben", fr: "à l'instant", es: "ahora", pt: "agora mesmo", it: "proprio ora", zh: "刚刚", tr: "az önce", ru: "только что", pl: "przed chwilą") }
        if s < 60 { return "\(s)s" }
        let m = s / 60
        return m < 60 ? "\(m)m" : "\(m/60)h \(m%60)m"
    }

    var isDemoMode: Bool { baseURL == "__demo__" }

    /// True when the printer is busy and shouldn't receive new commands.
    var isBusy: Bool { printState == "printing" || isGCodeRunning }

    func startPolling() {
        timer?.invalidate()
        spoolTimer?.invalidate()
        registerInWidgetList()
        if isDemoMode {
            loadDemoData()
            return
        }
        fetchStatus()
        fetchHistoryTotals()
        fetchSpoolmanStatus()
        loadCommandCatalog()
        if printerType == .snapmakerU1 { fetchSpoollinkAvailability() }
        if printerType == .snapmakerU1 {
            fetchFilamentSlots()
            fetchU1ExtendedStatus()
        }
        if !webcamConfigLoaded {
            fetchWebcamConfig()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.fetchStatus()
            self.filamentPollTick += 1
            if self.printerType == .snapmakerU1 {
                self.fetchU1ExtendedStatus()
                if self.filamentPollTick % 10 == 0 { self.fetchFilamentSlots() }
            }
        }
        // Dedicated, steady Spoolman poll. Kept separate from `timer` because
        // fetchStatus() swaps `timer` out whenever the poll interval changes
        // (1 s printing / 8 s idle); a spool change made externally in
        // Fluidd/Klipper must still show up within ~3 s regardless.
        spoolTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.spoolmanConnected { self.fetchSpoolmanStatus() }
            else { self.spoolmanRecheckTick += 1
                   if self.spoolmanRecheckTick % 20 == 0 { self.fetchSpoolmanStatus() } }
            // 4-color hook status (U1) — infrequent; reflects external changes
            // and re-applies the saved mapping after a Klipper restart.
            self.catalogTick += 1
            if self.catalogTick % 20 == 0 { self.loadCommandCatalog() }
            if self.printerType == .snapmakerU1 {
                self.mcHookPollTick += 1
                if self.spoolmanConnected && self.mcHookPollTick % 10 == 1 { self.fetchMultiColorHook() }
                // /filament/ presence + per-channel state, checked rarely.
                if self.mcHookPollTick % 20 == 1 {
                    self.fetchSpoollinkAvailability()
                    if self.spoollinkAvailable {
                        self.fetchSpoollinkState()
                        self.refreshSpoolCardIndex()
                    }
                }
            }
        }
    }

    private func loadDemoData() {
        // Values match the demo screenshots (bracket print, extruder 1 active at 235°C)
        isOnline = true
        printState = "printing"
        filename = "support_bracket_v3.gcode"
        progress = 0.92
        extruderTemps   = [235.0, 30.0, 28.0, 27.0]
        extruderTargets = [235.0,  0.0,  0.0,  0.0]
        bedTemp = 70.0
        bedTarget = 70.0
        chamberTemp = 48.0
        hasChamber = true
        chamberLedOn = true
        fanSpeed = 0.7
        cavityFanSpeed = 0.5
        speedFactor = 1.0
        extrudeFactor = 1.0
        printTimeElapsed = 13_110   // ~3h 38m (derived: 1140s remaining / 8%)
        printTimeRemaining = 1_140  // 0h 19m
        activeExtruderIndex = 0     // extruder 1 (0-based)
        purifierDetected = true
        purifierExhaustSpeed = 0.0
        nozzleDiameters = [0.4, 0.4, 0.4, 0.8]
        switchCounts = [276, 163, 255, 208]
        totalJobs = 47
        totalPrintTime = 1_260_000
        longestPrintTime = 64_800
        totalFilamentUsedMm = 487_000
        filamentSlots = [
            FilamentSlot(id: 0, color: Color(hex: "F0F0F0") ?? .white,  colorHex: "F0F0F0", material: "Generic PETG",  detected: true),
            FilamentSlot(id: 1, color: Color(hex: "1A1A1A") ?? .black,  colorHex: "1A1A1A", material: "Generic PLA",   detected: true),
            FilamentSlot(id: 2, color: Color(hex: "D42020") ?? .red,    colorHex: "D42020", material: "PLA SnapSpeed", detected: true),
            FilamentSlot(id: 3, color: Color(hex: "F0F0F0") ?? .white,  colorHex: "F0F0F0", material: "Generic PETG",  detected: true),
        ]
        extruderTempHistories = [
            (0..<40).map { _ in Double.random(in: 233...237) },
            Array(repeating: 30.0, count: 40),
            Array(repeating: 28.0, count: 40),
            Array(repeating: 27.0, count: 40),
        ]
        bedTempHistory = (0..<40).map { _ in Double.random(in: 69.5...70.5) }
    }

    // Poll Moonraker's Spoolman component: is it connected, and which spool is
    // active. 404 = [spoolman] not configured on this printer → hide the tile.
    func fetchSpoolmanStatus() {
        guard !isDemoMode, let url = URL(string: "\(baseURL)/server/spoolman/status") else { return }
        var req = URLRequest(url: url, timeoutInterval: 6)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self else { return }
            // A 404 means Moonraker has no [spoolman] component — but proxies
            // (e.g. OctoEverywhere) also answer 404 while the printer is offline.
            // Only trust it when the normal status poll says we're connected.
            var notFound = (resp as? HTTPURLResponse)?.statusCode == 404
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "PXSimNoSpoolman") { notFound = true } // test only
            #endif
            if notFound {
                DispatchQueue.main.async {
                    if self.isOnline {
                        self.updateIfChanged(\.spoolmanConnected, false)
                        self.updateIfChanged(\.spoolmanAvailable, false)
                        // Moonraker has no Spoolman (any more): a 4-colour hook
                        // still tracking would call it on every tool change and
                        // fill the console with errors — switch it off.
                        // Twice in a row, so one odd answer changes nothing.
                        self.spoolman404Streak += 1
                        if self.spoolman404Streak >= 2, !self.spoolmanMissingConfirmed {
                            self.spoolmanMissingConfirmed = true
                            if self.printerType == .snapmakerU1 { self.fetchMultiColorHook() }
                        }
                    }
                }
                return
            }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any] else { return }
            let connected = result["spoolman_connected"] as? Bool ?? false
            let spoolId = result["spool_id"] as? Int
            DispatchQueue.main.async {
                self.spoolmanMissingConfirmed = false
                self.spoolman404Streak = 0
                self.updateIfChanged(\.spoolmanConnected, connected)
                self.updateIfChanged(\.spoolmanAvailable, true)
                self.updateIfChanged(\.activeSpoolId, spoolId)
            }
        }.resume()
    }

    // Set (or clear, with nil) the active Spoolman spool in Moonraker.
    // On paxx12 >= 1.5 the "spoollink" component wipes Moonraker's active spool
    // right after it is set, so the choice would not stick — there we also write
    // it into our own per-nozzle mapping, which is what the tile then shows.
    func setActiveSpool(_ id: Int?) {
        if fwSpoolLink {
            // Same symmetric path as the nozzle list: also moves the tag of the
            // active nozzle onto the chosen spool. Without that the tag would
            // still point at the old one and revert this on the next resolve.
            assignSpoolManually(channel: max(0, activeExtruderIndex), spoolId: id)
        }
        guard let url = URL(string: "\(baseURL)/server/spoolman/spool_id") else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        // Moonraker unsets the active spool on an EMPTY body ({}); sending
        // spool_id: null makes it try int(null) and 400. So omit the key for nil.
        let payload: [String: Any] = id.map { ["spool_id": $0] } ?? [:]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        DispatchQueue.main.async { self.updateIfChanged(\.activeSpoolId, id) }
        URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
            DispatchQueue.main.async { self?.fetchSpoolmanStatus() }
        }.resume()
    }

    // MARK: - Spoollink (paxx12 >= 1.5 "Filament Manager")

    // The firmware serves its own page at /filament/. A 200 there means the
    // feature is installed; cached so the screen stays available offline.
    func fetchSpoollinkAvailability() {
        guard printerType == .snapmakerU1, !isDemoMode,
              let url = URL(string: "\(baseURL)/filament/") else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            guard let self, let code = (resp as? HTTPURLResponse)?.statusCode else { return }
            // Reachable page = feature shown. No printer-side configuration is
            // required from the user; whether the gcodes exist is a separate
            // question answered by verifySpoollinkCommands() and only used to
            // warn inside the screen.
            DispatchQueue.main.async {
                if code == 200 {
                    self.updateIfChanged(\.spoollinkAvailable, true)
                    self.verifySpoollinkCommands()
                } else if code == 404 {
                    self.updateIfChanged(\.spoollinkAvailable, false)
                }
            }
        }.resume()
    }

    // Are the SET_SPOOL_ID / FILAMENT_DT_* gcodes actually registered? Optimistic
    // by default: only a successfully read command list that lacks them flips it
    // to false, so a flaky link never blocks the controls.
    private func verifySpoollinkCommands() {
        guard let url = URL(string: "\(baseURL)/printer/gcode/help") else { return }
        var req = URLRequest(url: url, timeoutInterval: 15)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let help = json["result"] as? [String: Any] else { return }
            let ok = help.keys.contains { $0.uppercased() == "SET_SPOOL_ID" }
            DispatchQueue.main.async {
                self.spoollinkCommandsConfirmed = ok
                self.updateIfChanged(\.spoollinkCommandsReady, ok)
            }
        }.resume()
    }

    // Per-channel state: assigned spool, RFID card UID, material, vendor.
    func fetchSpoollinkState() {
        guard printerType == .snapmakerU1, !isDemoMode,
              let url = URL(string: "\(baseURL)/printer/objects/query?print_task_config&filament_detect") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let st = (json["result"] as? [String: Any])?["status"] as? [String: Any] else { return }
            var ids = [0, 0, 0, 0], uids = ["", "", "", ""], mats = ["", "", "", ""], vends = ["", "", "", ""]
            var cols = ["", "", "", ""], subs = ["", "", "", ""]
            if let ptc = st["print_task_config"] as? [String: Any] {
                if let a = ptc["filament_spool_id"] as? [Int] { for i in 0..<4 { ids[i] = a[safe: i] ?? 0 } }
                if let a = ptc["filament_type"] as? [String] { for i in 0..<4 { mats[i] = a[safe: i] ?? "" } }
                if let a = ptc["filament_vendor"] as? [String] { for i in 0..<4 { vends[i] = a[safe: i] ?? "" } }
                if let a = ptc["filament_sub_type"] as? [String] {
                    for i in 0..<4 { let v = a[safe: i] ?? ""; subs[i] = v == "NONE" ? "" : v }
                }
                // "RRGGBBAA" — keep the RGB part.
                if let a = ptc["filament_color_rgba"] as? [String] {
                    for i in 0..<4 {
                        let v = a[safe: i] ?? ""
                        cols[i] = v.count >= 6 ? String(v.prefix(6)) : ""
                    }
                }
            }
            var tVend = ["", "", "", ""], tType = ["", "", "", ""], tSub = ["", "", "", ""]
            var tCol = ["", "", "", ""], tMin = [0, 0, 0, 0], tMax = [0, 0, 0, 0]
            if let fd = st["filament_detect"] as? [String: Any],
               let info = fd["info"] as? [[String: Any]] {
                func clean(_ v: Any?) -> String {
                    let s = (v as? String) ?? ""
                    return s == "NONE" ? "" : s
                }
                for i in 0..<4 {
                    guard let e = info[safe: i] else { continue }
                    tVend[i] = clean(e["VENDOR"])
                    tType[i] = clean(e["MAIN_TYPE"])
                    tSub[i]  = clean(e["SUB_TYPE"])
                    // ARGB_COLOR is 0xAARRGGBB — keep the RGB part.
                    if let argb = (e["ARGB_COLOR"] as? NSNumber)?.int64Value, argb != 0 {
                        tCol[i] = String(format: "%06X", argb & 0xFFFFFF)
                    }
                    tMin[i] = (e["HOTEND_MIN_TEMP"] as? NSNumber)?.intValue ?? 0
                    tMax[i] = (e["HOTEND_MAX_TEMP"] as? NSNumber)?.intValue ?? 0
                    // A tag without filament data only carries a trustworthy UID.
                    if tType[i].isEmpty && tVend[i].isEmpty { tCol[i] = "" }
                }
                for i in 0..<4 {
                    // CARD_UID comes back as a BYTE ARRAY (e.g. [4,115,100,…]),
                    // not a number — the web UI renders it as hex.
                    let raw = info[safe: i]?["CARD_UID"]
                    if let bytes = raw as? [NSNumber], bytes.contains(where: { $0.intValue != 0 }) {
                        uids[i] = bytes.map { String(format: "%02X", $0.intValue) }.joined()
                    } else if let n = (raw as? NSNumber)?.int64Value, n > 0 {
                        uids[i] = String(n, radix: 16).uppercased()
                    } else {
                        uids[i] = ""
                    }
                }
            }
            DispatchQueue.main.async {
                if self.fwSlotSpoolIds != ids { self.fwSlotSpoolIds = ids }
                if self.slotCardUIDs != uids { self.slotCardUIDs = uids }
                if self.slotMaterials != mats { self.slotMaterials = mats }
                if self.slotVendors != vends { self.slotVendors = vends }
                if self.slotColorHexes != cols { self.slotColorHexes = cols }
                if self.slotSubtypes != subs { self.slotSubtypes = subs }
                if self.tagVendors != tVend { self.tagVendors = tVend }
                if self.tagTypes != tType { self.tagTypes = tType }
                if self.tagSubtypes != tSub { self.tagSubtypes = tSub }
                if self.tagColorHexes != tCol { self.tagColorHexes = tCol }
                if self.tagTempMin != tMin { self.tagTempMin = tMin }
                if self.tagTempMax != tMax { self.tagTempMax = tMax }
                if !self.fwSpoolLink { self.fwSpoolLink = true }
                // A spool the printer recognised from its RFID tag is the truth:
                // pull it into our own per-nozzle mapping so the 4-colour tracking
                // and the nozzle list (and therefore the colours) follow along.
                self.resolveSlotAssignments()
                self.autoApplyTagMismatches()
            }
        }.resume()
    }

    /// Assign a spool to a nozzle from the Spoollink screen.
    /// Always records it in our own per-nozzle mapping (that one works on every
    /// firmware and drives the display + 4-colour tracking) and additionally
    /// pushes it to the firmware when this build has the SET_SPOOL_ID command.
    func assignSpool(channel: Int, spoolId: Int?) {
        setSlotSpool(channel, spoolId)
        if spoollinkCommandsReady { spoollinkAssign(channel: channel, spoolId: spoolId) }
    }

    /// Assign a Spoolman spool to a channel (0-based). `nil` clears it.
    func spoollinkAssign(channel: Int, spoolId: Int?) {
        guard (0..<4).contains(channel) else { return }
        sendGCode("SET_SPOOL_ID LANE=E\(channel) SPOOL_ID=\(spoolId ?? 0)", quiet: true)
        scheduleSpoollinkRefresh()
    }

    /// Re-read the RFID tags — one channel, or all four when `channel` is nil.
    func spoollinkReadTags(channel: Int? = nil) {
        let range = channel.map { [$0] } ?? Array(0..<4)
        let script = range.map { "FILAMENT_DT_CLEAR CHANNEL=\($0)" }.joined(separator: "\n")
            + "\n" + range.map { "FILAMENT_DT_UPDATE CHANNEL=\($0)" }.joined(separator: "\n")
        sendGCode(script, quiet: true)
        scheduleSpoollinkRefresh()
    }

    private func scheduleSpoollinkRefresh() {
        for d in [1.0, 3.0, 6.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.fetchSpoollinkState() }
        }
    }

    // MARK: - 4-color Spoolman hook (U1 only)

    // Klipper config uploaded to config/extended/klipper/ (auto-included by the
    // paxx12 firmware). A delayed_gcode watcher maps the active nozzle to the
    // assigned Spoolman spool — no change to the tool-change path, so it cannot
    // abort a print.
    static let multiColorHookCfg = """
    # PaxxMaker — 4-Farben-Spoolman-Tracking (U1 / Multi-Nozzle)
    # Auto-installiert/entfernt durch die App. Nicht manuell bearbeiten.
    # delayed_gcode-Watcher: beobachtet nur toolhead.extruder -> setzt Spule.

    [gcode_macro _SPOOLMAN_MAP]
    variable_spool0: -1
    variable_spool1: -1
    variable_spool2: -1
    variable_spool3: -1
    variable_enabled: 1
    variable_last: -999
    gcode:
        # (leer — reiner Variablen-Container)

    [gcode_macro SET_ACTIVE_SPOOL]
    gcode:
        {% if params.ID %}
            {action_call_remote_method("spoolman_set_active_spool", spool_id=params.ID|int)}
        {% endif %}

    [gcode_macro CLEAR_ACTIVE_SPOOL]
    gcode:
        {action_call_remote_method("spoolman_set_active_spool", spool_id=None)}

    [delayed_gcode _spoolman_tool_watch]
    initial_duration: 3
    gcode:
        {% set m = printer['gcode_macro _SPOOLMAN_MAP'] %}
        {% if m.enabled|int == 1 %}
            {% set active = printer.toolhead.extruder %}
            {% set idx = {'extruder':0,'extruder1':1,'extruder2':2,'extruder3':3}.get(active, -1) %}
            {% set want = {0:m.spool0,1:m.spool1,2:m.spool2,3:m.spool3}.get(idx, -1)|int %}
            {% if want != m.last|int %}
                {% if want >= 0 %}
                    SET_ACTIVE_SPOOL ID={want}
                {% else %}
                    CLEAR_ACTIVE_SPOOL
                {% endif %}
                SET_GCODE_VARIABLE MACRO=_SPOOLMAN_MAP VARIABLE=last VALUE={want}
            {% endif %}
        {% endif %}
        UPDATE_DELAYED_GCODE ID=_spoolman_tool_watch DURATION=2
    """

    var mcIsIdle: Bool { printState != "printing" && printState != "paused" }
    private var mcMapKey: String { "mc_map_\(name)" }
    private func mcStoredMapping() -> [Int] {
        let a = UserDefaults.standard.array(forKey: mcMapKey) as? [Int]
        return (a?.count == 4) ? a! : [-1, -1, -1, -1]
    }
    private func mcStoreMapping(_ s: [Int]) { UserDefaults.standard.set(s, forKey: mcMapKey) }

    // Poll whether the hook is installed and read its live mapping/enabled state.
    func fetchMultiColorHook() {
        guard printerType == .snapmakerU1, !isDemoMode,
              let url = URL(string: "\(baseURL)/printer/objects/query?gcode_macro%20_SPOOLMAN_MAP") else { return }
        var req = URLRequest(url: url, timeoutInterval: 6)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let status = result["status"] as? [String: Any] else { return }
            let macro = status["gcode_macro _SPOOLMAN_MAP"] as? [String: Any]
            // A removed macro still shows up as an EMPTY {} for a while, so key
            // on a real field ('enabled') rather than mere presence.
            let installed = macro?["enabled"] != nil
            var slots = [-1, -1, -1, -1]
            var enabled = false
            if let m = macro {
                for i in 0..<4 { slots[i] = (m["spool\(i)"] as? Int) ?? -1 }
                enabled = ((m["enabled"] as? Int) ?? 0) == 1
            }
            DispatchQueue.main.async {
                self.updateIfChanged(\.mcHookInstalled, installed)
                self.updateIfChanged(\.mcAutoTracking, enabled)
                guard installed else { return }
                if enabled && self.spoolmanMissingConfirmed {
                    // Tracking has nothing to talk to without Spoolman. Noted,
                    // so it comes back on by itself once Spoolman is back.
                    self.setAutoTracking(false, automatic: true)
                    return
                }
                if !enabled && !self.spoolmanMissingConfirmed && self.mcTrackingAutoOff {
                    self.setAutoTracking(true, automatic: true)
                }
                // Macro vars reset to -1 on a Klipper restart. If we have a saved
                // mapping and the printer lost it, push ours back; otherwise adopt
                // the printer's live values as source of truth.
                let stored = self.mcStoredMapping()
                if slots.allSatisfy({ $0 < 0 }) && stored.contains(where: { $0 >= 0 }) {
                    self.mcSlotSpools = stored
                    self.mcApplyMapping(stored)
                } else {
                    if self.mcSlotSpools != slots { self.mcSlotSpools = slots }
                    self.mcStoreMapping(slots)
                }
            }
        }.resume()
    }

    // Assign (or clear with nil) the Spoolman spool for a nozzle slot. Live, no
    // restart — persisted so it survives a Klipper restart.
    func setSlotSpool(_ slot: Int, _ id: Int?) {
        guard slot >= 0, slot < 4 else { return }
        let v = id ?? -1
        if mcSlotSpools.count == 4 { mcSlotSpools[slot] = v }
        mcStoreMapping(mcSlotSpools)
        // Only to a printer that has the 4-colour hook: Klipper answers a
        // variable of an unknown macro with an error, and the U1 shows that on
        // its screen (GCode error 0001-0529-…) — it happened on every app start
        // with SpoolLink firmware, whose assignment is mirrored here.
        guard mcHookInstalled else { return }
        Task { await self.mcGcode("SET_GCODE_VARIABLE MACRO=_SPOOLMAN_MAP VARIABLE=spool\(slot) VALUE=\(v)") }
    }

    /// The app switched tracking off because Spoolman was missing — not the user.
    private var mcTrackingAutoOff: Bool {
        get { UserDefaults.standard.bool(forKey: mcMapKey + "_autooff") }
        set { UserDefaults.standard.set(newValue, forKey: mcMapKey + "_autooff") }
    }

    /// `automatic`: the app's own on/off around a missing Spoolman; a switch
    /// by the user always wins and clears that note.
    func setAutoTracking(_ on: Bool, automatic: Bool = false) {
        mcTrackingAutoOff = automatic && !on
        mcAutoTracking = on
        guard mcHookInstalled else { return }
        Task { await self.mcGcode("SET_GCODE_VARIABLE MACRO=_SPOOLMAN_MAP VARIABLE=enabled VALUE=\(on ? 1 : 0)") }
    }

    func installMultiColorHook() {
        guard printerType == .snapmakerU1, !isDemoMode, !mcBusy else { return }
        guard mcIsIdle else {
            mcStatusMsg = lz(en: "Only possible while the printer is idle.", de: "Nur im Leerlauf möglich.", fr: "Possible uniquement à l'arrêt.", es: "Solo posible en reposo.", pt: "Só é possível quando ociosa.", it: "Possibile solo da ferma.", zh: "仅在空闲时可用。", tr: "Yalnızca yazıcı boştayken mümkün.", ru: "Возможно только в простое принтера.", pl: "Możliwe tylko, gdy drukarka jest bezczynna.")
            return
        }
        mcBusy = true
        mcStatusMsg = lz(en: "Setting up… printer restarts briefly.", de: "Wird eingerichtet… Drucker startet kurz neu.", fr: "Configuration… l'imprimante redémarre.", es: "Configurando… la impresora se reinicia.", pt: "Configurando… a impressora reinicia.", it: "Configurazione… la stampante si riavvia.", zh: "正在设置…打印机将短暂重启。", tr: "Kuruluyor… yazıcı kısa süre yeniden başlar.", ru: "Настройка… принтер ненадолго перезапустится.", pl: "Konfiguracja… drukarka na chwilę się zrestartuje.")
        mcFinishEvenIfClosed { await self.mcPerformInstall() }
    }

    func removeMultiColorHook() {
        guard printerType == .snapmakerU1, !isDemoMode, !mcBusy else { return }
        guard mcIsIdle else {
            mcStatusMsg = lz(en: "Only possible while the printer is idle.", de: "Nur im Leerlauf möglich.", fr: "Possible uniquement à l'arrêt.", es: "Solo posible en reposo.", pt: "Só é possível quando ociosa.", it: "Possibile solo da ferma.", zh: "仅在空闲时可用。", tr: "Yalnızca yazıcı boştayken mümkün.", ru: "Возможно только в простое принтера.", pl: "Możliwe tylko, gdy drukarka jest bezczynna.")
            return
        }
        mcBusy = true
        mcStatusMsg = lz(en: "Removing… printer restarts briefly.", de: "Wird entfernt… Drucker startet kurz neu.", fr: "Suppression… l'imprimante redémarre.", es: "Eliminando… la impresora se reinicia.", pt: "Removendo… a impressora reinicia.", it: "Rimozione… la stampante si riavvia.", zh: "正在移除…打印机将短暂重启。", tr: "Kaldırılıyor… yazıcı kısa süre yeniden başlar.", ru: "Удаление… принтер ненадолго перезапустится.", pl: "Usuwanie… drukarka na chwilę się zrestartuje.")
        mcFinishEvenIfClosed { await self.mcPerformRemove() }
    }

    /// Upload/delete + Klipper restart take up to a minute. Closing the app
    /// right after the tap used to stop it halfway (tracking off, file still
    /// there) — iOS now grants the time to finish it in the background.
    private func mcFinishEvenIfClosed(_ work: @escaping () async -> Void) {
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        id = app.beginBackgroundTask(withName: "PaxxMaker 4-colour hook") {
            app.endBackgroundTask(id); id = .invalid
        }
        Task {
            await work()
            await MainActor.run { if id != .invalid { app.endBackgroundTask(id); id = .invalid } }
        }
    }

    private func mcPerformInstall() async {
        let uploaded = await mcUploadCfg()
        guard uploaded else {
            await MainActor.run { self.mcBusy = false
                self.mcStatusMsg = lz(en: "Upload failed.", de: "Upload fehlgeschlagen.", fr: "Échec de l'envoi.", es: "Error al subir.", pt: "Falha no envio.", it: "Caricamento non riuscito.", zh: "上传失败。", tr: "Yükleme başarısız.", ru: "Загрузка не удалась.", pl: "Przesyłanie nie powiodło się.") }
            return
        }
        await mcFirmwareRestart()
        let ready = await mcWaitReady(seconds: 45)
        await MainActor.run {
            self.mcBusy = false
            if ready {
                self.mcStatusMsg = nil
                // Just installed and loaded — the macro exists now.
                self.mcHookInstalled = true
                let stored = self.mcStoredMapping()
                self.mcApplyMapping(stored)
                self.setAutoTracking(true)
                self.fetchMultiColorHook()
            } else {
                self.mcStatusMsg = lz(en: "Printer didn't come back — please check it.", de: "Drucker kam nicht zurück — bitte prüfen.", fr: "L'imprimante n'est pas revenue — vérifiez.", es: "La impresora no volvió — revísala.", pt: "A impressora não voltou — verifique.", it: "La stampante non è tornata — controlla.", zh: "打印机未恢复——请检查。", tr: "Yazıcı geri gelmedi — lütfen kontrol et.", ru: "Принтер не вернулся в работу — проверьте его.", pl: "Drukarka nie wróciła — sprawdź ją.")
            }
        }
    }

    private func mcPerformRemove() async {
        await mcGcode("SET_GCODE_VARIABLE MACRO=_SPOOLMAN_MAP VARIABLE=enabled VALUE=0")
        // Only restart when the file is really gone — otherwise Klipper loads
        // it again and the "removal" just switched tracking off.
        var deleted = await mcDeleteCfg()
        if !deleted { try? await Task.sleep(for: .seconds(2)); deleted = await mcDeleteCfg() }
        guard deleted else {
            await MainActor.run {
                self.mcBusy = false
                self.mcStatusMsg = lz(en: "The config file could not be deleted — tracking is switched off, please try again.",
                                      de: "Die Konfig-Datei ließ sich nicht löschen – das Tracking ist ausgeschaltet, bitte nochmal versuchen.",
                                      fr: "Le fichier de config n'a pas pu être supprimé — le suivi est désactivé, réessaie.",
                                      es: "No se pudo borrar el archivo de configuración; el seguimiento está desactivado, inténtalo de nuevo.",
                                      pt: "Não foi possível apagar o arquivo de config — o rastreamento está desligado, tente de novo.",
                                      it: "Impossibile eliminare il file di config — il tracciamento è disattivato, riprova.",
                                      zh: "无法删除配置文件——跟踪已关闭，请重试。", tr: "Yapılandırma dosyası silinemedi — takip kapatıldı, lütfen tekrar dene.", ru: "Не удалось удалить файл конфигурации — учёт выключен, попробуйте ещё раз.", pl: "Nie udało się usunąć pliku konfiguracji — śledzenie wyłączone, spróbuj ponownie.")
                self.fetchMultiColorHook()
            }
            return
        }
        await mcFirmwareRestart()
        let ready = await mcWaitReady(seconds: 45)
        await MainActor.run {
            self.mcBusy = false
            UserDefaults.standard.removeObject(forKey: self.mcMapKey)
            self.mcSlotSpools = [-1, -1, -1, -1]
            if ready {
                self.mcStatusMsg = nil
                self.fetchMultiColorHook()
            } else {
                self.mcStatusMsg = lz(en: "Printer didn't come back — please check it.", de: "Drucker kam nicht zurück — bitte prüfen.", fr: "L'imprimante n'est pas revenue — vérifiez.", es: "La impresora no volvió — revísala.", pt: "A impressora não voltou — verifique.", it: "La stampante non è tornata — controlla.", zh: "打印机未恢复——请检查。", tr: "Yazıcı geri gelmedi — lütfen kontrol et.", ru: "Принтер не вернулся в работу — проверьте его.", pl: "Drukarka nie wróciła — sprawdź ją.")
            }
        }
    }

    private func mcApplyMapping(_ s: [Int]) {
        guard s.count == 4, mcHookInstalled else { return }
        Task { for i in 0..<4 { await self.mcGcode("SET_GCODE_VARIABLE MACRO=_SPOOLMAN_MAP VARIABLE=spool\(i) VALUE=\(s[i])") } }
    }

    private func mcGcode(_ script: String) async {
        guard missingCommand(in: script) == nil, let enc = script.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/printer/gcode/script?script=\(enc)") else { return }
        var req = URLRequest(url: url, timeoutInterval: 12); req.httpMethod = "POST"
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        _ = try? await URLSession.shared.data(for: req)
    }

    private func mcFirmwareRestart() async {
        guard let url = URL(string: "\(baseURL)/printer/firmware_restart") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10); req.httpMethod = "POST"
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        _ = try? await URLSession.shared.data(for: req)
    }

    private func mcWaitReady(seconds: Int) async -> Bool {
        for _ in 0..<(seconds / 3) {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let url = URL(string: "\(baseURL)/printer/info") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 6)
            if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let result = json["result"] as? [String: Any],
               (result["state"] as? String) == "ready" {
                return true
            }
        }
        return false
    }

    private func mcUploadCfg() async -> Bool {
        guard let url = URL(string: "\(baseURL)/server/files/upload") else { return false }
        let boundary = "----paxx\(UUID().uuidString)"
        var req = URLRequest(url: url, timeoutInterval: 25); req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        field("root", "config")
        field("path", "extended/klipper")
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"spoolman_multicolor.cfg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(Self.multiColorHookCfg.data(using: .utf8)!)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return code == 200 || code == 201
    }

    private func mcDeleteCfg() async -> Bool {
        guard let url = URL(string: "\(baseURL)/server/files/config/extended/klipper/spoolman_multicolor.cfg") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 12); req.httpMethod = "DELETE"
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        // 404 = the file is already gone (e.g. the first try did delete it but
        // its answer got lost) — that is the goal, not a failure.
        return code == 200 || code == 204 || code == 404
    }

    func fetchWebcamConfig() {
        guard !isDemoMode, let url = URL(string: "\(baseURL)/server/webcams/list") else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        let base = self.baseURL
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let webcams = result["webcams"] as? [[String: Any]] else { return }

            func buildURL(_ entry: [String: Any]) -> URL? {
                let path = entry["stream_url"] as? String ?? ""
                guard !path.isEmpty else { return nil }
                return URL(string: path.hasPrefix("http") ? path : "\(base)\(path)")
            }

            // Filter out screen/display feeds (Snapmaker has a touchscreen feed).
            // Keep enabled cameras first, disabled cameras as fallback.
            // Use positional ordering — cam1 = index 0, cam2 = index 1 — so the result
            // matches whatever order Moonraker / Klipper exposes, independent of URL patterns.
            let filtered = webcams.filter {
                let p = ($0["stream_url"] as? String ?? "").lowercased()
                let n = ($0["name"] as? String ?? "").lowercased()
                return !p.contains("/screen") && !n.contains("screen")
            }

            guard let cam = filtered.first else {
                DispatchQueue.main.async {
                    self?.webcamConfigured = false
                    self?.webcamStreamURL = nil
                    self?.webcam2StreamURL = nil
                    self?.webcamConfigLoaded = true
                }
                return
            }

            let cam2Entry: [String: Any]? = filtered.count > 1 ? filtered[1] : nil

            DispatchQueue.main.async {
                self?.webcamConfigured = true
                self?.webcamStreamURL = buildURL(cam)
                self?.webcamName = cam["name"] as? String ?? ""
                self?.webcam2Name = cam2Entry?["name"] as? String ?? ""
                self?.webcamRotation = cam["rotation"] as? Int ?? 0
                self?.webcamMirrorH = cam["flip_horizontal"] as? Bool ?? false
                self?.webcamMirrorV = cam["flip_vertical"] as? Bool ?? false
                self?.webcam2StreamURL = cam2Entry.flatMap { buildURL($0) }
                self?.webcam2Rotation = cam2Entry?["rotation"] as? Int ?? 0
                self?.webcam2MirrorH = cam2Entry?["flip_horizontal"] as? Bool ?? false
                self?.webcam2MirrorV = cam2Entry?["flip_vertical"] as? Bool ?? false
                self?.webcamConfigLoaded = true
            }
        }.resume()
    }

    func fetchHistoryTotals() {
        guard let req = authorizedRequest(for: "\(baseURL)/server/history/totals") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let totals = result["job_totals"] as? [String: Any] else { return }
            let jobs = totals["total_jobs"] as? Int ?? 0
            let printTime = totals["total_print_time"] as? Double ?? 0
            let filament = totals["total_filament_used"] as? Double ?? 0
            let longest = totals["longest_print"] as? Double ?? 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.totalJobs = jobs
                self.totalPrintTime = printTime
                self.totalFilamentUsedMm = filament
                self.longestPrintTime = longest
                let ud = UserDefaults.standard
                ud.set(jobs, forKey: "stats_jobs_\(self.name)")
                ud.set(printTime, forKey: "stats_time_\(self.name)")
                ud.set(filament, forKey: "stats_fil_\(self.name)")
                ud.set(longest, forKey: "stats_longest_\(self.name)")
            }
        }.resume()
    }


    func registerInWidgetList() {
        guard let defaults = UserDefaults(suiteName: "group.paxxmaker.u1") else { return }
        var all = (try? JSONDecoder().decode([PrinterWidgetEntryData].self,
                                             from: defaults.data(forKey: "w_all_printers") ?? Data())) ?? []
        if !all.contains(where: { $0.id == name }) {
            let placeholder = PrinterWidgetEntryData(
                id: name, name: name, printState: "unknown", filename: "",
                progress: 0, extruderTemp: 0, bedTemp: 0, timeElapsed: 0, themeHex: themeHex
            )
            all.append(placeholder)
            if let encoded = try? JSONEncoder().encode(all) {
                defaults.set(encoded, forKey: "w_all_printers")
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func authorizedRequest(for urlString: String, method: String = "GET") -> URLRequest? {
        guard !isDemoMode, let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        return req
    }

    private func updateIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<PrinterService, T>, _ newValue: T) {
        if self[keyPath: keyPath] != newValue { self[keyPath: keyPath] = newValue }
    }

    // When the printer's LAN is unreachable (away from home) but a print is
    // running, fall back to the live-pushed status from our OWN Live Activity —
    // the app CAN read `activity.content.state` (unlike the widget). This stops
    // the app (and, via writeWidgetData, the widget + Watch) from showing a
    // wrong "offline / 0%" while the Live Activity itself shows the real value.
    // Must run on the main thread. Returns true if LA data was applied.
    @discardableResult
    private func applyLiveActivityFallback() -> Bool {
        guard #available(iOS 16.2, *) else { return false }
        // Only with Server Push: then the activity is kept up to date by the
        // printer via the server. Without it the activity holds nothing but
        // the app's OWN last value — showing that as live kept a cancelled
        // print at "paused 20 %" for good on an iPad that could not reach the
        // printer (GitHub issue).
        guard pushMode == .cloudflare, !cloudflareNotifySecret.isEmpty else { return false }
        guard let activity = Activity<PaxxMakerWidgetAttributes>.activities
                .first(where: { $0.attributes.printerName == name }) else { return false }
        let s = activity.content.state
        // Only trust it while it reflects an active print (a stale ended LA
        // could otherwise keep showing old data).
        guard s.printState == "printing" || s.printState == "paused" else { return false }
        // Subscribe for instant push-driven updates (not just this 3 s poll).
        ensureLiveActivityObserver(activity)
        updateIfChanged(\.printState, s.printState)
        // shownProgress, not the raw slicer value: the poll path applies the
        // user's file/slicer choice, and mixing the two made the number jump
        // between e.g. 52 % and 94 % whenever the LAN poll briefly failed.
        updateIfChanged(\.progress, s.shownProgress)
        updateIfChanged(\.bedTemp, s.bedTemp)
        updateIfChanged(\.printTimeElapsed, s.timeElapsed)
        if extruderTemps.indices.contains(0), extruderTemps[0] != s.extruderTemp {
            extruderTemps[0] = s.extruderTemp
        }
        updateIfChanged(\.activeExtruderIndex, 0)
        if !activity.attributes.filename.isEmpty {
            updateIfChanged(\.filename, activity.attributes.filename)
        }
        // Data is fresh via push — don't show the "offline" state for this, but
        // flag it so the UI hides "LIVE" (we're not live-connected to the LAN).
        updateIfChanged(\.isOnline, true)
        updateIfChanged(\.isViaLiveActivity, true)
        lastSeenDate = Date()
        return true
    }

    // Subscribe to the Live Activity's push-driven content updates so the app
    // reflects them INSTANTLY (not only on the 3 s poll) while relying on the LA
    // away from home. Zero network cost — the LA receives these pushes anyway.
    @available(iOS 16.2, *)
    private func ensureLiveActivityObserver(_ activity: Activity<PaxxMakerWidgetAttributes>) {
        if laObserverActivityID == activity.id { return }   // already observing this one
        laObserverTask?.cancel()
        laObserverActivityID = activity.id
        laObserverTask = Task { [weak self] in
            for await content in activity.contentUpdates {
                guard let self else { return }
                let s = content.state
                await MainActor.run {
                    // Only while we're relying on the LA (LAN still unreachable).
                    guard self.isViaLiveActivity || !self.isOnline else { return }
                    guard s.printState == "printing" || s.printState == "paused" else { return }
                    self.updateIfChanged(\.printState, s.printState)
                    self.updateIfChanged(\.progress, s.shownProgress)
                    self.updateIfChanged(\.bedTemp, s.bedTemp)
                    self.updateIfChanged(\.printTimeElapsed, s.timeElapsed)
                    if self.extruderTemps.indices.contains(0), self.extruderTemps[0] != s.extruderTemp {
                        self.extruderTemps[0] = s.extruderTemp
                    }
                    self.updateIfChanged(\.isOnline, true)
                    self.updateIfChanged(\.isViaLiveActivity, true)
                    self.lastSeenDate = Date()
                }
            }
            await MainActor.run { self?.laObserverActivityID = nil }
        }
    }

    /// Ask Moonraker where the real print gcode starts and ends in the file.
    /// Only the range between the two counts towards progress on the printer's
    /// own display, so we need it to show the same number.
    private func fetchGcodeRange(for filename: String) {
        metaFilename = filename          // claim it now, so we ask only once
        gcodeStartByte = nil; gcodeEndByte = nil
        guard let enc = filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/server/files/metadata?filename=\(enc)") else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let r = json["result"] as? [String: Any] else { return }
            let a = r["gcode_start_byte"] as? Double
            let b = r["gcode_end_byte"] as? Double
            DispatchQueue.main.async {
                guard self.metaFilename == filename else { return }
                self.gcodeStartByte = a; self.gcodeEndByte = b
            }
        }.resume()
    }

    func fetchStatus() {
        let query: String
        if printerType == .singleNozzle {
            query = "print_stats&toolhead&extruder&heater_bed&display_status&virtual_sdcard&fan&gcode_move&temperature_sensor%20Board_MCU&temperature_host%20Raspberry_Pi&filament_switch_sensor%20RunoutSensor&configfile&bed_mesh"
        } else {
            // Only guaranteed-to-exist Moonraker objects — optional U1 hardware is queried separately
            query = "print_stats&toolhead&extruder&extruder1&extruder2&extruder3&heater_bed&display_status&virtual_sdcard&temperature_sensor%20cavity&fan&fan_generic%20cavity_fan&gcode_move&led%20cavity_led&idle_timeout"
        }
        guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?\(query)") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let status = result["status"] as? [String: Any] else {
                DispatchQueue.main.async {
                    // LAN unreachable — use the Live Activity's pushed status if a
                    // print is running, otherwise mark offline.
                    if !self.applyLiveActivityFallback() {
                        self.updateIfChanged(\.isOnline, false)
                    }
                }
                return
            }
            DispatchQueue.main.async { [self] in
                self.updateIfChanged(\.isOnline, true)
                self.updateIfChanged(\.isViaLiveActivity, false)
                self.lastSeenDate = Date()
                let prevState = self.previousPrintState
                let ps = status["print_stats"] as? [String: Any]
                if let ps {
                    self.updateIfChanged(\.printState, ps["state"] as? String ?? "unknown")
                    self.updateIfChanged(\.filename, ps["filename"] as? String ?? "")
                    self.updateIfChanged(\.printTimeElapsed, Int(ps["print_duration"] as? Double ?? 0))
                    let fn = ps["filename"] as? String ?? ""
                    if !fn.isEmpty, fn != self.metaFilename { self.fetchGcodeRange(for: fn) }
                }
                // Two different things, both correct: display_status.progress is
                // the slicer's own M73 estimate (what Mainsail/Fluidd show), while
                // virtual_sdcard.progress is the position in the file (what the
                // printer's own display shows). They drift apart mid-print, so the
                // user picks which one in Settings → Extra Features.
                let dispProg = (status["display_status"] as? [String: Any])?["progress"] as? Double
                let vsdProg  = (status["virtual_sdcard"] as? [String: Any])?["progress"] as? Double ?? 0.0
                let useFile = UserDefaults.standard.bool(forKey: "progress_use_file")
                // "Printer" mode: measure across the print gcode only, the way
                // the printer's own display does. Without the metadata this
                // falls back to the plain file position.
                var fileProg = vsdProg
                if let vsd = status["virtual_sdcard"] as? [String: Any],
                   let pos = vsd["file_position"] as? Double,
                   let a = self.gcodeStartByte, let b = self.gcodeEndByte, b > a {
                    fileProg = min(1, max(0, (pos - a) / (b - a)))
                }
                var prog = useFile ? fileProg : (dispProg ?? vsdProg)
                // Klipper KEEPS display_status.progress after a print ends, so a
                // new job shows the previous one's last M73 value (e.g. 40 %)
                // until its own first M73 — which only comes after calibration.
                // The file position knows better: still inside the start gcode
                // means nothing has been printed yet.
                if self.gcodeStartByte != nil, self.gcodeEndByte != nil, fileProg <= 0 { prog = 0 }
                // Levelling, flow and shaper calibration happen BEFORE the first
                // extrusion, and Klipper keeps print_duration at exactly 0 for
                // the whole preamble. The file pointer has meanwhile read the
                // start gcode, so the file-position reading would already claim
                // one or two percent while the printer (rightly) still shows 0.
                // Use the printer's own "nothing printed yet" signal rather than
                // guessing at a delay.
                if (ps?["print_duration"] as? Double ?? 0) <= 0 { prog = 0 }
                self.updateIfChanged(\.progress, prog)
                let extruderKeys = ["extruder", "extruder1", "extruder2", "extruder3"]
                for (i, key) in extruderKeys.enumerated() {
                    if let ex = status[key] as? [String: Any] {
                        let temp = ex["temperature"] as? Double ?? 0.0
                        let target = ex["target"] as? Double ?? 0.0
                        if self.extruderTemps[i] != temp { self.extruderTemps[i] = temp }
                        if self.extruderTargets[i] != target { self.extruderTargets[i] = target }
                        if let nozzle = ex["nozzle_diameter"] as? Double {
                            if self.nozzleDiameters[i] != nozzle { self.nozzleDiameters[i] = nozzle }
                            self.nozzleDiametersLoaded[i] = true
                        }
                        if let sc = ex["switch_count"] as? Int, self.switchCounts[i] != sc {
                            self.switchCounts[i] = sc
                        }
                    }
                }
                if let bed = status["heater_bed"] as? [String: Any] {
                    self.updateIfChanged(\.bedTemp, bed["temperature"] as? Double ?? 0.0)
                    self.updateIfChanged(\.bedTarget, bed["target"] as? Double ?? 0.0)
                }
                if let cavity = status["temperature_sensor cavity"] as? [String: Any],
                   let temp = cavity["temperature"] as? Double {
                    self.updateIfChanged(\.hasChamber, true)
                    self.updateIfChanged(\.chamberTemp, temp)
                }
                if let fan = status["fan"] as? [String: Any] {
                    self.updateIfChanged(\.fanSpeed, fan["speed"] as? Double ?? 0.0)
                }
                // Klipper's axis limits are the TRAVEL (U1 reports 271×335,
                // an Ender 251×230), not the printable area — kept only as the
                // upper bound for the bed size field in the slicer tab.
                if let th = status["toolhead"] as? [String: Any],
                   let mx = th["axis_maximum"] as? [Double], mx.count >= 3,
                   let mn = th["axis_minimum"] as? [Double], mn.count >= 3, mx[0] > mn[0], mx[1] > mn[1] {
                    let size = [mx[0] - mn[0], mx[1] - mn[1], mx[2] - mn[2]]
                    if UserDefaults.standard.array(forKey: "axis_travel_\(self.name)") as? [Double] != size {
                        UserDefaults.standard.set(size, forKey: "axis_travel_\(self.name)")
                    }
                }
                if let th = status["toolhead"] as? [String: Any],
                   let activeKey = th["extruder"] as? String {
                    let keys = ["extruder", "extruder1", "extruder2", "extruder3"]
                    self.updateIfChanged(\.activeExtruderIndex, keys.firstIndex(of: activeKey) ?? -1)
                } else {
                    self.updateIfChanged(\.activeExtruderIndex, -1)
                }
                if let gm = status["gcode_move"] as? [String: Any] {
                    let sp = gm["speed_factor"] as? Double ?? 1.0
                    if self.acceptPolled(sp, current: self.speedFactor, holdUntil: &self.speedFactorHoldUntil) {
                        self.updateIfChanged(\.speedFactor, sp)
                    }
                    let ef = gm["extrude_factor"] as? Double ?? 1.0
                    if self.acceptPolled(ef, current: self.extrudeFactor, holdUntil: &self.extrudeFactorHoldUntil) {
                        self.updateIfChanged(\.extrudeFactor, ef)
                    }
                    if let ho = gm["homing_origin"] as? [Double], ho.count >= 3,
                       self.acceptPolled(ho[2], current: self.zOffset, holdUntil: &self.zOffsetHoldUntil) {
                        self.updateIfChanged(\.zOffset, ho[2])
                    }
                }
                if self.printerType == .singleNozzle, let bm = status["bed_mesh"] as? [String: Any] {
                    let m = bm["probed_matrix"] as? [[Double]] ?? []
                    let mesh: BedMesh? = (m.count > 1 && (m.first?.count ?? 0) > 1)
                        ? BedMesh(profile: bm["profile_name"] as? String ?? "", matrix: m,
                                  min: bm["mesh_min"] as? [Double] ?? [], max: bm["mesh_max"] as? [Double] ?? [])
                        : nil
                    self.updateIfChanged(\.bedMesh, mesh)
                }
                // LED state from Moonraker: color_data is [[R, G, B, W]] — W > 0 means on
                if let led = status["led cavity_led"] as? [String: Any],
                   let colorData = led["color_data"] as? [[Double]],
                   let firstPixel = colorData.first {
                    let isOn = firstPixel.contains(where: { $0 > 0.01 })
                    self.updateIfChanged(\.chamberLedOn, isOn)
                }
                if let cf = status["fan_generic cavity_fan"] as? [String: Any] {
                    self.updateIfChanged(\.cavityFanSpeed, cf["speed"] as? Double ?? 0.0)
                }
                // idle_timeout.state == "Printing" means GCode is actively running
                // (homing, calibration, etc.) — distinct from an actual file print
                if let it = status["idle_timeout"] as? [String: Any],
                   let itState = it["state"] as? String {
                    let gcodeActive = itState == "Printing" && self.printState != "printing"
                    self.updateIfChanged(\.isGCodeRunning, gcodeActive)
                }
                if let mcuSensor = status["temperature_sensor Board_MCU"] as? [String: Any] {
                    self.mcuTemp = mcuSensor["temperature"] as? Double
                }
                if let piSensor = status["temperature_host Raspberry_Pi"] as? [String: Any] {
                    self.piTemp = piSensor["temperature"] as? Double
                }
                if self.printerType == .singleNozzle,
                   let runout = status["filament_switch_sensor RunoutSensor"] as? [String: Any] {
                    let detected = runout["filament_detected"] as? Bool ?? false
                    self.filamentSlots[0] = FilamentSlot(
                        id: 0,
                        color: detected ? (Color(hex: self.singleNozzleFilamentColorHex) ?? .orange) : .gray,
                        colorHex: detected ? self.singleNozzleFilamentColorHex : "888888",
                        material: detected ? lz(en: "Inserted", de: "Eingelegt", fr: "Inséré", es: "Insertado", pt: "Inserido", it: "Inserito", zh: "已插入", tr: "Takılı", ru: "Вставлен", pl: "Włożony") : "–",
                        detected: detected)
                }
                if self.printerType == .singleNozzle,
                   let cf = status["configfile"] as? [String: Any],
                   let config = cf["config"] as? [String: Any] {
                    let sections = config.keys.map { $0.lowercased() }
                    let probes: Set<String> = ["probe", "bltouch", "beacon", "cartographer", "smart_effector"]
                    self.updateIfChanged(\.hasProbe, sections.contains { probes.contains($0) || $0.hasPrefix("probe_eddy_current") })
                    self.updateIfChanged(\.klipperMacros, Set(sections.filter { $0.hasPrefix("gcode_macro ") }.map { String($0.dropFirst(12)) }))
                    self.updateIfChanged(\.configSavePending, cf["save_config_pending"] as? Bool ?? false)
                }
                if self.printerType == .singleNozzle,
                   let cf = status["configfile"] as? [String: Any],
                   let config = cf["config"] as? [String: Any],
                   let extruder = config["extruder"] as? [String: Any] {
                    let nozzle: Double? = (extruder["nozzle_diameter"] as? Double)
                        ?? ((extruder["nozzle_diameter"] as? String).flatMap { Double($0) })
                    if let n = nozzle {
                        if self.nozzleDiameters[0] != n { self.nozzleDiameters[0] = n }
                        // Also when it equals the 0.4 default — before, a 0.4 mm
                        // nozzle (the usual one) never counted as read: "Ø – mm".
                        if !self.nozzleDiametersLoaded[0] { self.nozzleDiametersLoaded[0] = true }
                    }
                }
                if prevState == "printing" && self.printState == "complete" {
                    let bgDefaults = UserDefaults(suiteName: "group.paxxmaker.u1")
                    let bgHandled = (bgDefaults?.dictionary(forKey: "bg_prev_print_states") as? [String: String])?[self.name] == "complete"
                    if !bgHandled {
                        // Skip the app's own local notification when Server Push
                        // is on — the Cloudflare Worker already sends the alert,
                        // otherwise the user gets the same "done" twice.
                        if self.pushMode != .cloudflare {
                            self.sendLocalNotification(
                                title: lz(en: "Print done!", de: "Druck fertig!", fr: "Impression terminée!", es: "¡Impresión lista!", pt: "Impressão concluída!", it: "Stampa completata!", zh: "打印完成！", tr: "Baskı bitti!", ru: "Печать завершена!", pl: "Druk gotowy!"),
                                body: self.filename.isEmpty ? self.name : "\(self.filename) · \(self.name)",
                                identifier: "print-done-\(self.name)"
                            )
                        }
                        hapticNotification(.success)
                    }
                } else if prevState == "printing" && self.printState == "error" {
                    let bgDefaults = UserDefaults(suiteName: "group.paxxmaker.u1")
                    let bgHandled = (bgDefaults?.dictionary(forKey: "bg_prev_print_states") as? [String: String])?[self.name] == "error"
                    if !bgHandled {
                        if self.pushMode != .cloudflare {
                            self.sendLocalNotification(
                                title: lz(en: "Print error", de: "Druckfehler", fr: "Erreur d'impression", es: "Error de impresión", pt: "Erro de impressão", it: "Errore di stampa", zh: "打印错误", tr: "Baskı hatası", ru: "Ошибка печати", pl: "Błąd druku"),
                                body: "\(self.name)" + (self.filename.isEmpty ? "" : ": \(self.filename)"),
                                identifier: "print-err-\(self.name)",
                                urgent: true
                            )
                        }
                        hapticNotification(.error)
                    }
                } else if prevState == "printing" && self.printState == "paused" {
                    // Was missing entirely: while the app is open the background
                    // task never sees the change, so nothing announced a pause.
                    let bgDefaults = UserDefaults(suiteName: "group.paxxmaker.u1")
                    let bgHandled = (bgDefaults?.dictionary(forKey: "bg_prev_print_states") as? [String: String])?[self.name] == "paused"
                    if !bgHandled {
                        if self.pushMode != .cloudflare { self.notifyPause() }
                        hapticNotification(.warning)
                    }
                } else if (prevState == "printing" || prevState == "paused") && self.printState == "cancelled" {
                    let bgDefaults = UserDefaults(suiteName: "group.paxxmaker.u1")
                    let bgHandled = (bgDefaults?.dictionary(forKey: "bg_prev_print_states") as? [String: String])?[self.name] == "cancelled"
                    if !bgHandled {
                        if self.pushMode != .cloudflare {
                            self.sendLocalNotification(
                                title: lz(en: "Print cancelled", de: "Druck abgebrochen", fr: "Impression annulée", es: "Impresión cancelada", pt: "Impressão cancelada", it: "Stampa annullata", zh: "打印已取消", tr: "Baskı iptal edildi", ru: "Печать отменена", pl: "Druk anulowany"),
                                body: "\(self.name)" + (self.filename.isEmpty ? "" : ": \(self.filename)"),
                                identifier: "print-cancelled-\(self.name)"
                            )
                        }
                        hapticNotification(.warning)
                    }
                }
                self.previousPrintState = self.printState

                if self.progress > 0.01 && self.printTimeElapsed > 0 {
                    let eta = Int(Double(self.printTimeElapsed) / self.progress * (1.0 - self.progress))
                    self.updateIfChanged(\.printTimeRemaining, eta)
                } else {
                    self.updateIfChanged(\.printTimeRemaining, 0)
                }

                let headCount = min(self.extruderTemps.count, 4)
                for i in 0..<headCount {
                    self.extruderTempHistories[i].append(self.extruderTemps[i])
                    if self.extruderTempHistories[i].count > 20 { self.extruderTempHistories[i].removeFirst() }
                }
                self.bedTempHistory.append(self.bedTemp)
                if self.bedTempHistory.count > 20 { self.bedTempHistory.removeFirst() }

                if self.printerType == .singleNozzle {
                    let nowDetected = self.filamentSlots[0].detected
                    if let prev = self.previousFilamentDetected, prev == true && nowDetected == false {
                        self.sendLocalNotification(
                            title: lz(en: "Filament runout!", de: "Filament leer!", fr: "Plus de filament !", es: "¡Filamento agotado!", pt: "Filamento esgotado!", it: "Filamento esaurito!", zh: "耗材用尽！", tr: "Filament bitti!", ru: "Филамент закончился!", pl: "Koniec filamentu!"),
                            body: self.name
                        )
                        hapticNotification(.warning)
                    }
                    self.previousFilamentDetected = nowDetected
                }

                let desiredInterval: TimeInterval = (self.printState == "printing") ? 1.0 : 8.0
                if desiredInterval != self.currentPollInterval {
                    self.currentPollInterval = desiredInterval
                    self.timer?.invalidate()
                    self.timer = Timer.scheduledTimer(withTimeInterval: desiredInterval, repeats: true) { [weak self] _ in
                        guard let self else { return }
                        self.fetchStatus()
                        if self.printerType == .snapmakerU1 {
                            self.fetchU1ExtendedStatus()
                            self.filamentPollTick += 1
                            if self.filamentPollTick % 10 == 0 { self.fetchFilamentSlots() }
                        }
                    }
                }

                if prevState != self.printState || self.printState == "printing" {
                    self.writeWidgetData()
                }
                self.updateLiveActivity(prevState: prevState)
            }
        }.resume()
    }

    func fetchU1ExtendedStatus() {
        guard printerType == .snapmakerU1 else { return }
        let query = "fan_generic%20cavity_fan&purifier&tmc2240%20stepper_x&tmc2240%20stepper_y&adc_current_sensor%20I_AD&exception_manager&print_stats&machine_state_manager"
        guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?\(query)") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let status = result["status"] as? [String: Any] else { return }
            DispatchQueue.main.async {
                // The printer's own error list — why it paused (tangle, feed,
                // spaghetti …). Shown on the status tile while it applies.
                if let ms = status["machine_state_manager"] as? [String: Any] {
                    func int(_ k: String) -> Int { (ms[k] as? Int) ?? (ms[k] as? Double).map(Int.init) ?? 0 }
                    self.updateIfChanged(\.machineMainState, int("main_state"))
                    self.updateIfChanged(\.machineActionCode, int("action_code"))
                }
                if let em = status["exception_manager"] as? [String: Any] {
                    let f = PrinterFault.list(from: em, printStats: status["print_stats"] as? [String: Any]).filter(\.concernsPrint)
                    if f != self.faults { self.faults = f }
                }
                if let cf = status["fan_generic cavity_fan"] as? [String: Any] {
                    self.updateIfChanged(\.cavityFanSpeed, cf["speed"] as? Double ?? 0.0)
                }
                if let pur = status["purifier"] as? [String: Any] {
                    self.updateIfChanged(\.purifierDetected, pur["power_detected"] as? Bool ?? false)
                    if let ex = pur["exhaust_fan"] as? [String: Any] {
                        self.updateIfChanged(\.purifierExhaustSpeed, ex["speed"] as? Double ?? 0)
                    }
                    if let inn = pur["inner_fan"] as? [String: Any] {
                        self.updateIfChanged(\.purifierInnerSpeed, inn["speed"] as? Double ?? 0)
                        self.updateIfChanged(\.purifierInnerRPM, inn["rpm"] as? Double ?? 0)
                    }
                }
                if let tmcX = status["tmc2240 stepper_x"] as? [String: Any] {
                    self.motorTempX = tmcX["temperature"] as? Double
                }
                if let tmcY = status["tmc2240 stepper_y"] as? [String: Any] {
                    self.motorTempY = tmcY["temperature"] as? Double
                }
                if let adc = status["adc_current_sensor I_AD"] as? [String: Any] {
                    self.updateIfChanged(\.currentDraw, adc["current"] as? Double ?? 0)
                }

            }
        }.resume()
    }

    func writeWidgetData() {
        guard let defaults = UserDefaults(suiteName: "group.paxxmaker.u1") else { return }
        let slots = filamentSlots.map { slot -> PrinterWidgetEntryData.SlotMirror in
            let safeHex = slot.detected ? slot.colorHex : "888888"
            return PrinterWidgetEntryData.SlotMirror(colorHex: safeHex, material: slot.material, detected: slot.detected)
        }
        let entry = PrinterWidgetEntryData(
            id: name, name: name, printState: printState, filename: filename,
            progress: progress, extruderTemp: activeExtruderTemp, bedTemp: bedTemp,
            timeElapsed: printTimeElapsed, themeHex: themeHex, spoolSlots: slots,
            motorTempX: motorTempX, motorTempY: motorTempY,
            chamberTemp: hasChamber ? chamberTemp : nil,
            extruderTemps: Array(extruderTemps.prefix(4))
        )
        var all = (try? JSONDecoder().decode([PrinterWidgetEntryData].self,
                                             from: defaults.data(forKey: "w_all_printers") ?? Data())) ?? []
        // Redraw the widgets when what they show changed. Comparing with
        // previousPrintState never fired: fetchStatus sets it to the new state
        // before calling here, so the widgets only caught up on their own
        // 5/30-minute schedule (a fresh print showed "–" and 0 °C for ages).
        let old = all.first(where: { $0.id == name })
        let widgetChanged = old == nil || old?.printState != printState || old?.filename != filename
            || abs((old?.progress ?? 0) - progress) >= 0.01
        if let idx = all.firstIndex(where: { $0.id == name }) { all[idx] = entry } else { all.append(entry) }
        if let encoded = try? JSONEncoder().encode(all) {
            defaults.set(encoded, forKey: "w_all_printers")
            defaults.set(Date().timeIntervalSince1970, forKey: "w_all_printers_at")
            // Forward latest state to paired Apple Watch. Also ship the
            // connection configs: app groups are NOT shared between iPhone and
            // Watch, so without this the Watch can never poll printers directly
            // (= frozen values whenever the iOS app isn't running). "at" lets
            // the Watch tell fresh data from stale cache.
            if WCSession.isSupported(),
               WCSession.default.activationState == .activated,
               WCSession.default.isPaired {
                var ctx: [String: Any] = ["printers": encoded,
                                          "at": Date().timeIntervalSince1970]
                if let cfgData = defaults.data(forKey: "watch_printer_configs") {
                    ctx["configs"] = cfgData
                }
                try? WCSession.default.updateApplicationContext(ctx)
            }
        }
        if widgetChanged { WidgetCenter.shared.reloadAllTimelines() }
        var bgStates = (defaults.dictionary(forKey: "bg_prev_print_states") as? [String: String]) ?? [:]
        if bgStates[name] != printState { bgStates[name] = printState; defaults.set(bgStates, forKey: "bg_prev_print_states") }

        // Write connection config so the Watch app can poll independently
        struct WatchDirectConfig: Codable {
            var id: String; var name: String; var baseURL: String; var apiKey: String; var themeHex: String
            var cfSecret: String?
            var pushMode: String?   // "cloudflare" only when server push is active
        }
        let cfg = WatchDirectConfig(
            id: name, name: name, baseURL: baseURL, apiKey: apiKey, themeHex: themeHex,
            cfSecret: cloudflareNotifySecret.isEmpty ? nil : cloudflareNotifySecret,
            pushMode: (pushMode == .cloudflare && !cloudflareNotifySecret.isEmpty) ? "cloudflare" : nil
        )
        var allCfgs = (try? JSONDecoder().decode([WatchDirectConfig].self,
                                                  from: defaults.data(forKey: "watch_printer_configs") ?? Data())) ?? []
        if let i = allCfgs.firstIndex(where: { $0.id == name }) { allCfgs[i] = cfg } else { allCfgs.append(cfg) }
        if let encoded = try? JSONEncoder().encode(allCfgs) { defaults.set(encoded, forKey: "watch_printer_configs") }
    }

    /// Without Server Push only the app itself updates the activity — and
    /// only while iOS lets it run. Marked stale after 15 minutes, so the lock
    /// screen shows the value as outdated instead of as live (a print cancelled
    /// meanwhile stayed at "paused 20 %"). With Server Push the printer keeps
    /// it current, so it never goes stale.
    private var laStale: Date? {
        (pushMode == .cloudflare && !cloudflareNotifySecret.isEmpty) ? nil : Date().addingTimeInterval(15 * 60)
    }

    func updateLiveActivity(prevState: String) {
        let state = PaxxMakerWidgetAttributes.ContentState(
            printState: printState, progress: progress,
            extruderTemp: activeExtruderTemp, bedTemp: bedTemp, timeElapsed: printTimeElapsed,
            filename: filename.isEmpty ? nil : filename
        )
        PaxxMakerWidgetAttributes.rememberFile(filename, printer: name)
        // The print's thumbnail for the Live Activity (fetched once per file).
        if !isDemoMode, !filename.isEmpty, printState == "printing" || printState == "paused" {
            let (b, k, f, n) = (baseURL, apiKey, filename, name)
            Task {
                guard await LiveActivityThumb.ensure(baseURL: b, apiKey: k, filename: f, printer: n) else { return }
                // Redraw the activity with the new image.
                for act in Activity<PaxxMakerWidgetAttributes>.activities where act.attributes.printerName == n {
                    await act.update(.init(state: act.content.state, staleDate: nil))
                }
            }
        }
        if prevState != "printing" && printState == "printing" {
            if prevState != "paused" {
                everOccupied = [Bool](repeating: false, count: 4)
                UserDefaults(suiteName: "group.paxxmaker.u1")?
                    .set(everOccupied, forKey: "ever_occupied_\(name)")
            }
            let usePush = pushMode == .cloudflare && !cloudflareNotifySecret.isEmpty
            // Self-heal: a print just started — make sure the printer-side bridge
            // (live-progress) is actually running. On firmware without a boot
            // autostart (e.g. a U1 without OctoEverywhere) it may be down after a
            // reboot; the end-event notifier stays reboot-safe regardless.
            if usePush { selfHealBridgeIfNeeded() }
            // Reuse existing Live Activity for this printer if one already exists (e.g. after app restart)
            if let existing = Activity<PaxxMakerWidgetAttributes>.activities.first(where: { $0.attributes.printerName == name }) {
                currentActivity = existing
                Task { await currentActivity?.update(.init(state: state, staleDate: laStale)) }
                if usePush && activityTokenTask == nil { startObservingActivityToken() }
            } else {
                let attrs = PaxxMakerWidgetAttributes(printerName: name, filename: filename)
                let pt: ActivityKit.PushType? = usePush ? .token : nil
                currentActivity = try? Activity.request(attributes: attrs, content: .init(state: state, staleDate: laStale), pushType: pt)
                if usePush { startObservingActivityToken() }
            }
        } else if printState == "printing" || printState == "paused" {
            Task { await currentActivity?.update(.init(state: state, staleDate: laStale)) }
        } else if prevState == "printing" || prevState == "paused"
                    || (["standby", "complete", "cancelled", "error"].contains(printState)
                        && Activity<PaxxMakerWidgetAttributes>.activities.contains { $0.attributes.printerName == name }) {
            // The second case: the print ended while the app was closed (e.g.
            // cancelled on the printer's own panel) — after a restart the app
            // never saw "paused → standby", and the activity stayed at "paused 20 %".
            if currentActivity == nil {
                currentActivity = Activity<PaxxMakerWidgetAttributes>.activities.first { $0.attributes.printerName == name }
            }
            // End LA for any non-printing state — Klipper may skip "cancelled" and go directly to "standby"
            activityTokenTask?.cancel(); activityTokenTask = nil
            let isStillActive = ["printing", "paused"].contains(printState)
            guard !isStillActive else { return }
            let dismissal: ActivityUIDismissalPolicy = (printState == "complete") ? .after(.now + 30) : .after(.now + 4)
            Task { await currentActivity?.end(.init(state: state, staleDate: nil), dismissalPolicy: dismissal) }
            currentActivity = nil
        }
    }

    private var lastSelfHealAt: Date?

    // Relaunch the printer-side bridge over SSH if it isn't running. U1 only:
    // its SSH login (root) and default password ("snapmaker") are known, so this
    // needs no stored credentials. If the user changed the password it fails
    // silently — end-event pushes keep working via the reboot-safe notifier.
    private func selfHealBridgeIfNeeded() {
        guard printerType == .snapmakerU1 else { return }
        // Throttle: at most once every 2 min (a redundant relaunch is harmless
        // but there's no point hammering SSH).
        if let t = lastSelfHealAt, Date().timeIntervalSince(t) < 120 { return }
        lastSelfHealAt = Date()
        let host = baseURL
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .components(separatedBy: ":").first?
            .trimmingCharacters(in: .whitespaces) ?? baseURL
        guard !host.isEmpty else { return }
        Task.detached {
            _ = try? await SSHInstaller.ensureBridgeRunning(host: host, user: "root", password: "snapmaker")
        }
    }

    private func startObservingActivityToken() {
        activityTokenTask?.cancel()
        guard let activity = currentActivity else { return }
        let secret = cloudflareNotifySecret
        let printerID = name
        activityTokenTask = Task {
            for await tokenData in activity.pushTokenUpdates {
                let token = tokenData.map { String(format: "%02x", $0) }.joined()
                try? await CloudflarePushService.shared.registerActivityToken(
                    workerURL: CloudflarePushService.workerURL,
                    printerID: printerID,
                    activityToken: token,
                    secret: secret
                )
            }
        }
    }

    /// Announce a pause, naming the cause when the printer reveals it: a nozzle
    /// that reports no filament while still carrying a configured material.
    /// Otherwise (M600, manual pause) the wording stays neutral.
    /// Smart: an empty head on a multi-head printer is held back until it is
    /// clear whether the printer refills it by itself (normal notification) or
    /// needs a person (time-sensitive, if this device opted in).
    func notifyPause() {
        let multi = extruderCount > 1
        Task { [weak self] in
            guard let self else { return }
            // The printer's own reason first (it files it before pausing).
            let fault = await PrinterFault.fetch(baseURL: self.baseURL, apiKey: self.apiKey).first
            let nozzle = fault == nil ? await self.runoutNozzle(multiNozzle: multi) : nil
            // 0-based head that ran dry, nil for any other pause.
            let runoutHead: Int? = fault.map { $0.isRunout ? $0.index : nil } ?? nozzle.map { max($0 - 1, 0) }
            let body = await MainActor.run {
                if let fault { self.faults = [fault] }
                return self.filename.isEmpty ? self.name : "\(self.filename) · \(self.name)"
            }
            if multi, let head = runoutHead {
                switch await self.awaitRefill(head: head) {
                case .refilled(let to):
                    await MainActor.run {
                        self.sendLocalNotification(title: PrinterFault.refilledTitle(from: head + 1, to: to + 1),
                                                   body: body, identifier: "print-paused-\(self.name)")
                    }
                case .needsAction:
                    let title = fault.map { "⚠️ " + $0.title }
                        ?? lz(en: "Filament Nozzle \(head + 1) empty", de: "Filament Nozzle \(head + 1) leer", fr: "Filament buse \(head + 1) épuisé", es: "Filamento boquilla \(head + 1) agotado", pt: "Filamento bico \(head + 1) esgotado", it: "Filamento ugello \(head + 1) esaurito", zh: "喷嘴 \(head + 1) 耗材用尽", tr: "Filament Nozul \(head + 1) boş", ru: "Филамент: сопло \(head + 1) пусто", pl: "Filament dysza \(head + 1) pusta")
                    await MainActor.run {
                        self.sendLocalNotification(title: title, body: body,
                                                   identifier: "print-paused-\(self.name)", urgent: true)
                    }
                case .ended:
                    break
                }
                return
            }
            await MainActor.run {
                if let fault {
                    self.sendLocalNotification(title: "⚠️ " + fault.title, body: body,
                                               identifier: "print-paused-\(self.name)", urgent: true)
                    return
                }
                guard let n = nozzle else {
                    self.sendLocalNotification(
                        title: lz(en: "Print paused", de: "Druck pausiert", fr: "Impression en pause", es: "Impresión en pausa", pt: "Impressão pausada", it: "Stampa in pausa", zh: "打印已暂停", tr: "Baskı duraklatıldı", ru: "Печать приостановлена", pl: "Druk wstrzymany"),
                        body: body, identifier: "print-paused-\(self.name)")
                    return
                }
                let title = n > 0
                    ? lz(en: "Filament Nozzle \(n) empty", de: "Filament Nozzle \(n) leer", fr: "Filament buse \(n) épuisé", es: "Filamento boquilla \(n) agotado", pt: "Filamento bico \(n) esgotado", it: "Filamento ugello \(n) esaurito", zh: "喷嘴 \(n) 耗材用尽", tr: "Filament Nozul \(n) boş", ru: "Филамент: сопло \(n) пусто", pl: "Filament dysza \(n) pusta")
                    : lz(en: "Filament runout", de: "Filament leer", fr: "Filament épuisé", es: "Filamento agotado", pt: "Filamento esgotado", it: "Filamento esaurito", zh: "耗材用尽", tr: "Filament bitti", ru: "Филамент закончился", pl: "Koniec filamentu")
                // Single head: nothing can take over, someone has to load filament.
                self.sendLocalNotification(title: title, body: body,
                                           identifier: "print-paused-\(self.name)", urgent: true)
            }
        }
    }

    private enum RefillOutcome { case refilled(Int), needsAction, ended }

    /// Same rule as the bridge (worker.ts, refill_check): the U1 files the
    /// runout in exception_manager only when it found no replacement; a
    /// successful refill ends with RESUME and records the head that took over
    /// in print_task_config.extruders_replenished.
    private func awaitRefill(head: Int) async -> RefillOutcome {
        let start = Date()
        func int(_ v: Any?) -> Int? { (v as? Int) ?? (v as? Double).map(Int.init) }
        while Date().timeIntervalSince(start) < 600 {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?print_stats&exception_manager&machine_state_manager"),
                  let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let st = (json["result"] as? [String: Any])?["status"] as? [String: Any]
            else { continue }
            let state = (st["print_stats"] as? [String: Any])?["state"] as? String ?? ""
            if state == "printing" {
                let rep = (await fetchTaskConfig()?["extruders_replenished"] as? [Any] ?? []).compactMap { int($0) }
                return .refilled(head < rep.count ? rep[head] : head)
            }
            if state != "paused" { return .ended }
            let exc = ((st["exception_manager"] as? [String: Any])?["exceptions"] as? [[String: Any]]) ?? []
            if exc.contains(where: { int($0["id"]) == 523 && int($0["code"]) == 0 && (int($0["index"]) ?? 0) == head }) {
                return .needsAction
            }
            let action = int((st["machine_state_manager"] as? [String: Any])?["action_code"]) ?? 0
            let busy = [130, 131, 132, 133, 134, 201].contains(action)
            if !busy && Date().timeIntervalSince(start) >= 90 { return .needsAction }
        }
        return .needsAction
    }

    /// The nozzle whose filament ran out, 0 on a single-nozzle machine, nil when
    /// the cause is something else. The U1 answers this query with an empty body
    /// every so often, so ask up to three times before concluding "no runout" —
    /// a single miss used to turn every runout into a plain "paused".
    private func fetchTaskConfig() async -> [String: Any]? {
        // The U1 occasionally answers with an empty body, so try a few times.
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
            guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?print_task_config"),
                  let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cfg = ((json["result"] as? [String: Any])?["status"] as? [String: Any])?["print_task_config"] as? [String: Any]
            else { continue }
            return cfg
        }
        return nil
    }

    private func runoutNozzle(multiNozzle: Bool) async -> Int? {
        guard let cfg = await fetchTaskConfig() else { return nil }
        // Empty now, but seen occupied earlier in this print.
        let exist = cfg["filament_exist"] as? [Bool] ?? []
        for (i, present) in exist.enumerated() where !present {
            if i < everOccupied.count && everOccupied[i] { return multiNozzle ? i + 1 : 0 }
        }
        return nil
    }

    func sendLocalNotification(title: String, body: String, identifier: String = UUID().uuidString, urgent: Bool = false) {
        let content = UNMutableNotificationContent()
        content.title = title
        // A person is needed: time-sensitive when this device opted in.
        let ts = urgent && CloudflarePushService.timeSensitiveEnabled
        if ts { content.interruptionLevel = .timeSensitive }
        let text = urgent ? (body.isEmpty ? PrinterFault.needsActionText : "\(PrinterFault.needsActionText) · \(body)") : body
        if !text.isEmpty { content.body = text }
        content.sound = .default
        let req = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func fetchFilamentSlots() {
        guard printerType == .snapmakerU1 else { return }
        // Query the live print_task_config Klipper object — updated in real-time whenever
        // filament is loaded/changed, unlike print_task.json which only updates at print start.
        guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?print_task_config") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self else { return }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let result = json["result"] as? [String: Any],
               let status = result["status"] as? [String: Any],
               let config = status["print_task_config"] as? [String: Any],
               config["filament_type"] is [String] {
                DispatchQueue.main.async { self.applyFilamentJSON(config) }
                self.fetchLiveFilamentDetection()
            } else {
                // Fallback: read from file (stale after manual filament changes, but better than nothing)
                self.fetchFilamentFromFile()
            }
        }.resume()
    }

    private func fetchFilamentFromFile() {
        guard let req = authorizedRequest(for: "\(baseURL)/server/files/config/snapmaker/print_task.json") else {
            fetchFilamentSensorsFallback()
            return
        }
        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self else { return }
            let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data, (200...299).contains(httpStatus),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["filament_type"] is [String] || json["filament_exist"] != nil else {
                self.fetchFilamentSensorsFallback()
                return
            }
            DispatchQueue.main.async { self.applyFilamentJSON(json) }
            self.fetchLiveFilamentDetection()
        }.resume()
    }

    private func applyFilamentJSON(_ json: [String: Any]) {
        // New paxx12: per-slot Spoolman ids live here. Its presence identifies
        // the firmware generation that manages spools itself.
        if let ids = json["filament_spool_id"] as? [Int] {
            let padded = (0..<4).map { ids[safe: $0] ?? 0 }
            if fwSlotSpoolIds != padded { fwSlotSpoolIds = padded }
            if !fwSpoolLink { fwSpoolLink = true }
        }
        let types = json["filament_type"] as? [String] ?? []
        let subTypes = json["filament_sub_type"] as? [String] ?? []
        let colorRGBA = json["filament_color_rgba"] as? [String] ?? []
        // filament_exist can be [Bool] (JSON true/false) or [NSNumber] (0/1 integers)
        let exists: [Bool] = {
            if let bools = json["filament_exist"] as? [Bool] { return bools }
            if let nums = json["filament_exist"] as? [NSNumber] { return nums.map { $0.boolValue } }
            return []
        }()
        let vendors = json["filament_vendor"] as? [String] ?? []

        // The same per-head facts the slicer works with (profile matching,
        // colours, 3MF projects). They used to arrive only through the
        // Spoolman link's own poll — without it the slicer knew nothing of
        // what is loaded.
        if !types.isEmpty {
            var mats = ["", "", "", ""], vends = ["", "", "", ""], cols = ["", "", "", ""], subs = ["", "", "", ""]
            for i in 0..<4 {
                mats[i] = types[safe: i] ?? ""
                vends[i] = vendors[safe: i] ?? ""
                let sub = subTypes[safe: i] ?? ""
                subs[i] = sub == "NONE" ? "" : sub
                let rgba = colorRGBA[safe: i] ?? ""
                cols[i] = rgba.count >= 6 ? String(rgba.prefix(6)) : ""
            }
            if slotMaterials != mats { slotMaterials = mats }
            if slotVendors != vends { slotVendors = vends }
            if slotColorHexes != cols { slotColorHexes = cols }
            if slotSubtypes != subs { slotSubtypes = subs }
        }

        for i in 0..<4 {
            let detected = i < exists.count ? exists[i] : false
            let type_ = i < types.count ? types[i] : "–"
            let subType = i < subTypes.count ? subTypes[i] : ""
            let vendor = i < vendors.count ? vendors[i] : ""
            let hexRGBA = i < colorRGBA.count ? colorRGBA[i] : "888888FF"
            let hexRGB = String(hexRGBA.prefix(6)).uppercased()
            let color = Color(hex: hexRGB) ?? .gray
            let material: String
            if !detected { material = "–" }
            else if !subType.isEmpty { material = "\(type_) \(subType)" }
            else if vendor != "Generic" && !vendor.isEmpty { material = "\(vendor) \(type_)" }
            else { material = type_ }
            filamentSlots[i] = FilamentSlot(id: i, color: detected ? color : .gray,
                                             colorHex: detected ? hexRGB : "888888",
                                             material: material, detected: detected)
            if detected && !everOccupied[i] {
                everOccupied[i] = true
                UserDefaults(suiteName: "group.paxxmaker.u1")?
                    .set(everOccupied, forKey: "ever_occupied_\(name)")
            }
        }
        writeWidgetData()
    }

    private func fetchLiveFilamentDetection() {
        let query = "filament_motion_sensor%20e0_filament&filament_motion_sensor%20e1_filament&filament_motion_sensor%20e2_filament&filament_motion_sensor%20e3_filament"
        guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?\(query)") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let status = result["status"] as? [String: Any] else { return }
            DispatchQueue.main.async {
                let sensors = ["e0_filament", "e1_filament", "e2_filament", "e3_filament"]
                for (i, sensor) in sensors.enumerated() {
                    guard i < self.filamentSlots.count,
                          let sensorData = status["filament_motion_sensor \(sensor)"] as? [String: Any] else { continue }
                    let liveDetected = sensorData["filament_detected"] as? Bool ?? false
                    let existing = self.filamentSlots[i]
                    guard existing.detected != liveDetected else { continue }
                    self.filamentSlots[i] = FilamentSlot(
                        id: i,
                        color: liveDetected ? existing.color : .gray,
                        colorHex: liveDetected ? existing.colorHex : "888888",
                        material: liveDetected ? existing.material : "–",
                        detected: liveDetected
                    )
                }
                self.writeWidgetData()
            }
        }.resume()
    }

    func fetchFilamentSensorsFallback() {
        let query = "filament_motion_sensor%20e0_filament&filament_motion_sensor%20e1_filament&filament_motion_sensor%20e2_filament&filament_motion_sensor%20e3_filament"
        guard let req = authorizedRequest(for: "\(baseURL)/printer/objects/query?\(query)") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let status = result["status"] as? [String: Any] else { return }
            DispatchQueue.main.async {
                let sensors = ["e0_filament", "e1_filament", "e2_filament", "e3_filament"]
                for (i, sensor) in sensors.enumerated() {
                    let detected = (status["filament_motion_sensor \(sensor)"] as? [String: Any])?["filament_detected"] as? Bool ?? false
                    self?.filamentSlots[i] = FilamentSlot(id: i, color: detected ? .orange : .gray,
                                                          colorHex: detected ? "FF8800" : "888888",
                                                          material: detected ? "Eingelegt" : "–", detected: detected)
                }
                self?.writeWidgetData()
            }
        }.resume()
    }

    func setExtruderTemp(extruder: Int, target: Double) {
        let heater = extruder == 0 ? "extruder" : "extruder\(extruder)"
        sendGCode("SET_HEATER_TEMPERATURE HEATER=\(heater) TARGET=\(Int(target))")
    }

    func attachExtruder(_ index: Int) {
        sendGCode("T\(index)")
    }


    func homeAxes() {
        sendGCode("G28")
    }


    func homeZ() {
        sendGCode("G28 Z")
    }

    func setBedTemp(target: Double) {
        sendGCode("SET_HEATER_TEMPERATURE HEATER=heater_bed TARGET=\(Int(target))")
    }


    func toggleChamberLed() {
        chamberLedOn.toggle()
        if chamberLedOn {
            sendGCode("SET_LED LED=cavity_led RED=0 GREEN=0 BLUE=0 WHITE=1")
        } else {
            sendGCode("SET_LED LED=cavity_led RED=0 GREEN=0 BLUE=0 WHITE=0")
        }
    }

    // M220/M221 sit in Klipper's command queue and take effect only when the
    // queued moves before them are done — while printing that can be a few
    // seconds. Until then the 3 s status poll would report the OLD factor and
    // snap the slider back. So the value just set is held for a moment and
    // the poll is only believed again once it confirms it (or time runs out).
    private var speedFactorHoldUntil = Date.distantPast
    private var extrudeFactorHoldUntil = Date.distantPast

    func setSpeedFactor(_ factor: Double) {
        speedFactor = (max(0.5, min(3.0, factor)) * 100).rounded() / 100
        speedFactorHoldUntil = Date().addingTimeInterval(12)
        sendGCode("M220 S\(Int((speedFactor * 100).rounded()))")
    }

    func setExtrudeFactor(_ factor: Double) {
        extrudeFactor = (max(0.5, min(2.0, factor)) * 100).rounded() / 100
        extrudeFactorHoldUntil = Date().addingTimeInterval(12)
        sendGCode("M221 S\(Int((extrudeFactor * 100).rounded()))")
    }

    /// Poll result for a held factor: accept it when it matches what was set
    /// (the printer caught up) or the hold has expired.
    private func acceptPolled(_ polled: Double, current: Double, holdUntil: inout Date) -> Bool {
        if abs(polled - current) < 0.005 { holdUntil = .distantPast; return true }
        return Date() >= holdUntil
    }

    func setCavityFanSpeed(_ speed: Double) {
        cavityFanSpeed = speed
        sendGCode("SET_FAN_SPEED FAN=cavity_fan SPEED=\(String(format: "%.2f", speed))")
    }

    func loadFilamentAuto() {
        sendGCode("AUTO_FEEDING")
        scheduleFilamentRefresh()
    }
    func loadFilamentManual() {
        sendGCode("MANUAL_FEEDING")
        scheduleFilamentRefresh()
    }
    func unloadFilament() {
        sendGCode("INNER_FILAMENT_UNLOAD")
        scheduleFilamentRefresh()
    }
    func changeFilament() {
        sendGCode("M600")
        scheduleFilamentRefresh(delays: [5, 12, 22, 35])
    }

    private func scheduleFilamentRefresh(delays: [Double] = [3, 8, 16]) {
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.fetchStatus()
                if self.printerType == .snapmakerU1 {
                    self.fetchFilamentSlots()
                }
            }
        }
    }

    func setSNFilamentColor(_ hex: String) {
        singleNozzleFilamentColorHex = hex
        UserDefaults.standard.set(hex, forKey: "sn_filament_\(name)")
        if printerType == .singleNozzle && filamentSlots.indices.contains(0) && filamentSlots[0].detected {
            filamentSlots[0] = FilamentSlot(id: 0,
                                             color: Color(hex: hex) ?? .orange,
                                             colorHex: hex,
                                             material: filamentSlots[0].material,
                                             detected: true)
        }
    }

    func cleanNozzleRough() { sendGCode("ROUGHLY_CLEAN_NOZZLE") }
    func cleanNozzleRoughDiscard() { sendGCode("ROUGHLY_CLEAN_NOZZLE_WITH_DISCARD") }
    func cleanNozzleFine1() { sendGCode("FINELY_CLEAN_NOZZLE_STAGE_1") }
    func cleanNozzleFine2() { sendGCode("FINELY_CLEAN_NOZZLE_STAGE_2") }

    func calibrateBedMesh() { sendGCode("AUTO_BED_MESH_CALIBRATE") }
    func calibrateBedMeshKlipper() { sendGCode("BED_MESH_CALIBRATE") }
    func calibrateExtruderOffsets() { sendGCode("EXTRUDER_OFFSET_ACTION_PROBE_CALIBRATE_ALL") }
    func calibrateXYZ() { sendGCode("XYZ_OFFSET_CALIBRATE_ALL") }
    func calibrateShaper() { sendGCode("SHAPER_CALIBRATE") }
    func calibrateShaperX() { sendGCode("SHAPER_CALIBRATE AXIS=X") }
    func calibrateShaperY() { sendGCode("SHAPER_CALIBRATE AXIS=Y") }
    func calibrateScrewTilt() { sendGCode("SCREWS_TILT_CALCULATE") }

    // MARK: Z offset (single nozzle)
    /// Kept a moment after a tap so a poll from before it can't undo the shown value.
    var zOffsetHoldUntil: Date = .distantPast
    /// During a print: moves the nozzle at once (MOVE=1).
    func adjustZOffset(by delta: Double) {
        zOffset += delta
        zOffsetHoldUntil = Date().addingTimeInterval(2)
        // During a print the nozzle moves at once (MOVE=1). Before one the
        // toolhead may not be homed: the offset is only set and the next
        // print's moves use it.
        let printing = printState == "printing" || printState == "paused"
        sendGCode(String(format: "SET_GCODE_OFFSET Z_ADJUST=%.3f", delta) + (printing ? " MOVE=1" : ""))
    }
    /// Notes the offset for the probe's (or endstop's) z_offset — no restart,
    /// so it works mid-print. It is written by `saveConfig()` later.
    func applyZOffset() {
        sendGCode(hasProbe ? "Z_OFFSET_APPLY_PROBE" : "Z_OFFSET_APPLY_ENDSTOP")
    }
    /// Writes pending changes into printer.cfg; Klipper restarts (never mid-print).
    func saveConfig() { sendGCode("SAVE_CONFIG") }
    func resetZOffset() {
        zOffset = 0
        zOffsetHoldUntil = Date().addingTimeInterval(2)
        sendGCode("SET_GCODE_OFFSET Z=0 MOVE=0")
    }

    /// The printer's own macro for a filament step, if it has one (names vary).
    func filamentMacro(_ names: [String]) -> String? {
        names.first { klipperMacros.contains($0) }?.uppercased()
    }

    func setFanSpeed(_ speed: Double) {
        fanSpeed = speed
        sendGCode("M106 S\(Int(speed * 255))")
    }

    // MARK: - Commands the printer really has
    //
    // Not every Klipper has everything switched on: no Spoolman, no M600 macro,
    // no screws_tilt_adjust, no chamber LED … A command it does not know comes
    // back as "Unknown command" in the console (on the U1 even as a GCode error
    // on its screen). So the app reads what the printer offers and never sends
    // a command it is known not to have — automatic ones stay silent, buttons
    // for missing functions are hidden.

    /// Every command Klipper lists in its help (upper-case); nil until read.
    @Published var knownCommands: Set<String>? = nil
    /// Every Klipper object (lower-case), e.g. "led cavity_led"; nil until read.
    @Published var knownObjects: Set<String>? = nil

    /// Commands Klipper registers without a help text — the help list can't
    /// tell whether they exist, so they are never held back. G/M/T codes are
    /// handled separately (only M600 is a macro that may be missing).
    private static let unlistedCommands: Set<String> = [
        "FILAMENT_DT_CLEAR", "FILAMENT_DT_UPDATE", "FILAMENT_DT_QUERY", "SET_PRINT_FILAMENT_CONFIG",
    ]

    /// Reads the printer's command list and objects. Repeated now and then —
    /// a Klipper restart can bring new macros or remove some.
    func loadCommandCatalog() {
        guard !isDemoMode, let info = URL(string: "\(baseURL)/printer/info") else { return }
        // Only a Klipper that is fully up tells the truth — while it starts,
        // restarts or sits in an error it lists just a few basics.
        var req = URLRequest(url: info, timeoutInterval: 10)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  (result["state"] as? String) == "ready" else { return }
            DispatchQueue.main.async { self.loadCommandCatalogReady() }
        }.resume()
    }

    /// How many reads in a row each known command/object was missing from.
    private var catalogMissStreak: [String: Int] = [:]

    /// Additions count at once; something that was there only disappears
    /// after it was missing from 3 reads in a row (about 3 minutes) — a
    /// hiccup must not make buttons blink in and out.
    private func mergeCatalog(_ old: Set<String>?, _ fresh: Set<String>, tag: String) -> Set<String> {
        guard let old else { return fresh }
        var out = fresh
        for x in old where !fresh.contains(x) {
            let n = (catalogMissStreak[tag + x] ?? 0) + 1
            catalogMissStreak[tag + x] = n
            if n < 3 { out.insert(x) }
        }
        for x in fresh { catalogMissStreak[tag + x] = nil }
        return out
    }

    private func loadCommandCatalogReady() {
        for path in ["/printer/gcode/help", "/printer/objects/list"] {
            guard let url = URL(string: "\(baseURL)\(path)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 15)
            if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
            URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
                guard let self, (resp as? HTTPURLResponse)?.statusCode == 200, let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let result = json["result"] as? [String: Any] else { return }
                if path.hasSuffix("help") {
                    // A tiny list means a proxy or an unusual firmware — then
                    // nothing is held back rather than too much.
                    guard result.count >= 20 else { return }
                    var set = Set(result.keys.map { $0.uppercased() })
                    #if DEBUG
                    // Test only: -PXSimMissing "M600,SET_LED" pretends these are missing.
                    if let sim = UserDefaults.standard.string(forKey: "PXSimMissing") {
                        set.subtract(sim.uppercased().split(separator: ",").map(String.init))
                    }
                    #endif
                    DispatchQueue.main.async {
                        self.updateIfChanged(\.knownCommands, self.mergeCatalog(self.knownCommands, set, tag: "c:"))
                    }
                } else if let objs = result["objects"] as? [String] {
                    var set = Set(objs.map { $0.lowercased() })
                    #if DEBUG
                    // Test only: -PXSimMissingObjects "led cavity_led,fan_generic cavity_fan".
                    if let sim = UserDefaults.standard.string(forKey: "PXSimMissingObjects") {
                        set.subtract(sim.lowercased().split(separator: ",").map(String.init))
                    }
                    #endif
                    DispatchQueue.main.async {
                        self.updateIfChanged(\.knownObjects, self.mergeCatalog(self.knownObjects, set, tag: "o:"))
                    }
                }
            }.resume()
        }
    }

    /// The first command of `script` the printer is known not to have
    /// (e.g. "M600" or "SET_LED LED=cavity_led"), nil when all is fine or the
    /// printer's command list hasn't been read yet.
    func missingCommand(in script: String) -> String? {
        guard let known = knownCommands else { return nil }
        for raw in script.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix(";") else { continue }
            let parts = line.split(separator: " ").map(String.init)
            let name = parts[0].uppercased()
            if name.range(of: "^[GMT][0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil {
                if name == "M600", !known.contains(name) { return name }
                continue
            }
            if Self.unlistedCommands.contains(name) { continue }
            if !known.contains(name) { return name }
            guard let objs = knownObjects else { continue }
            func arg(_ key: String) -> String? {
                parts.dropFirst().first { $0.uppercased().hasPrefix(key + "=") }
                    .map { String($0.dropFirst(key.count + 1)).lowercased() }
            }
            switch name {
            case "SET_LED":
                if let l = arg("LED"), !objs.contains(where: { $0.hasSuffix(" " + l) }) { return "\(name) LED=\(l)" }
            case "SET_FAN_SPEED":
                if let f = arg("FAN"), !objs.contains("fan_generic " + f) { return "\(name) FAN=\(f)" }
            case "SET_GCODE_VARIABLE":
                if let m = arg("MACRO"), !objs.contains("gcode_macro " + m) { return "\(name) MACRO=\(m)" }
            case "SET_HEATER_TEMPERATURE":
                if let h = arg("HEATER"), !objs.contains(h), !objs.contains("heater_generic " + h) { return "\(name) HEATER=\(h)" }
            default: break
            }
        }
        return nil
    }

    /// Whether the printer has what `script` needs — for hiding buttons.
    /// True until the command list is read, so nothing flickers away.
    func supports(_ script: String) -> Bool { missingCommand(in: script) == nil }

    /// `quiet`: for commands the app sends by itself — a missing one is then
    /// simply skipped. A tap on a button explains instead why nothing happens.
    /// `checked: false` for the user's own macro buttons — what they typed
    /// themselves is sent as it is.
    func sendGCode(_ script: String, quiet: Bool = false, checked: Bool = true) {
        if checked, let missing = missingCommand(in: script) {
            if !quiet {
                lastGCodeError = lz(en: "Your printer doesn't have \"\(missing)\" set up, so this function isn't available. Nothing was sent.",
                                    de: "Dein Drucker hat „\(missing)“ nicht eingerichtet – diese Funktion ist daher nicht verfügbar. Es wurde nichts gesendet.",
                                    fr: "Ton imprimante n'a pas « \(missing) » configuré : cette fonction n'est pas disponible. Rien n'a été envoyé.",
                                    es: "Tu impresora no tiene «\(missing)» configurado, así que esta función no está disponible. No se envió nada.",
                                    pt: "Sua impressora não tem “\(missing)” configurado, então esta função não está disponível. Nada foi enviado.",
                                    it: "La tua stampante non ha «\(missing)» configurato, quindi questa funzione non è disponibile. Non è stato inviato nulla.",
                                    zh: "你的打印机未配置“\(missing)”，因此此功能不可用。未发送任何内容。", tr: "Yazıcında \"\(missing)\" kurulu değil, bu yüzden bu işlev kullanılamıyor. Hiçbir şey gönderilmedi.", ru: "На вашем принтере не настроено \"\(missing)\", поэтому эта функция недоступна. Ничего не отправлено.", pl: "Twoja drukarka nie ma skonfigurowanego \"\(missing)\", więc ta funkcja jest niedostępna. Nic nie wysłano.")
            }
            return
        }
        guard var req = authorizedRequest(for: "\(baseURL)/printer/gcode/script", method: "POST") else { return }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["script": script])
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let errObj = json["error"] as? [String: Any],
                   let msg = errObj["message"] as? String {
                    self?.lastGCodeError = "GCode: \(script)\n\n\(msg)"
                }
                self?.fetchStatus()
            }
        }.resume()
    }

    func sendCommand(_ command: String) {
        guard let req = authorizedRequest(for: "\(baseURL)/printer/print/\(command)", method: "POST") else { return }
        isLoading = true
        URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
            DispatchQueue.main.async { self?.isLoading = false; self?.fetchStatus() }
        }.resume()
    }

    func emergencyStop() {
        if printerType == .snapmakerU1 {
            sendGCode("M112")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.fetchStatus() }
        } else {
            guard let req = authorizedRequest(for: "\(baseURL)/printer/emergency_stop", method: "POST") else { return }
            URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
                DispatchQueue.main.async { self?.fetchStatus() }
            }.resume()
        }
    }

    func fetchFiles() {
        isLoadingFiles = true; fileError = nil
        guard let req = authorizedRequest(for: "\(baseURL)/server/files/list") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoadingFiles = false
                if let error = error { self.fileError = SpoolmanService.localizedTransport(error); return }
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let result = json["result"] as? [[String: Any]] else {
                    self.fileError = "Fehler beim Laden"; return
                }
                self.files = result.compactMap { dict -> PrinterFile? in
                    guard let path = dict["path"] as? String,
                          path.hasSuffix(".gcode") || path.hasSuffix(".g") else { return nil }
                    return PrinterFile(filename: path, size: dict["size"] as? Int ?? 0,
                                       modified: dict["modified"] as? Double ?? 0)
                }.sorted { $0.modified > $1.modified }
                self.fetchFileThumbnails()
            }
        }.resume()
    }

    func fetchFileThumbnails() {
        let files = self.files
        for file in files {
            guard let encoded = file.filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let req = authorizedRequest(for: "\(baseURL)/server/files/metadata?filename=\(encoded)") else { continue }
            URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
                guard let self = self,
                      let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let result = json["result"] as? [String: Any],
                      let thumbs = result["thumbnails"] as? [[String: Any]],
                      !thumbs.isEmpty else { return }
                let largest = thumbs.max { ($0["size"] as? Int ?? 0) < ($1["size"] as? Int ?? 0) }
                guard let relativePath = largest?["relative_path"] as? String,
                      let url = URL(string: "\(self.baseURL)/server/files/gcodes/\(relativePath)") else { return }
                DispatchQueue.main.async { self.fileThumbnails[file.filename] = url }
            }.resume()
        }
    }

    func startPrint(filename: String) {
        guard var req = authorizedRequest(for: "\(baseURL)/printer/print/start", method: "POST") else { return }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let name = filename.components(separatedBy: "/").last ?? filename
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["filename": name])
        isLoading = true
        URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
            DispatchQueue.main.async { self?.isLoading = false; self?.fetchStatus() }
        }.resume()
    }

    func deleteFile(filename: String) {
        guard let encoded = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let req = authorizedRequest(for: "\(baseURL)/server/files/gcodes/\(encoded)", method: "DELETE") else { return }
        URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
            DispatchQueue.main.async { self?.fetchFiles() }
        }.resume()
    }

    func downloadFileData(filename: String, completion: @escaping (Data?) -> Void) {
        let encoded = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filename
        guard let req = authorizedRequest(for: "\(baseURL)/server/files/gcodes/\(encoded)") else {
            completion(nil); return
        }
        URLSession.shared.dataTask(with: req) { data, _, _ in
            DispatchQueue.main.async { completion(data) }
        }.resume()
    }

    func uploadFileData(filename: String, data: Data, completion: @escaping (Bool) -> Void) {
        guard var req = authorizedRequest(for: "\(baseURL)/server/files/upload", method: "POST") else {
            completion(false); return
        }
        let boundary = "PaxxMaker-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let shortName = filename.components(separatedBy: "/").last ?? filename
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(shortName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        URLSession.shared.dataTask(with: req) { _, response, _ in
            let ok = (response as? HTTPURLResponse).map { $0.statusCode == 201 } ?? false
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    func formatTime(_ seconds: Int) -> String {
        let h = seconds/3600, m = (seconds%3600)/60, s = seconds%60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
