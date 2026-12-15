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

struct PrinterConfig: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var ip: String
    var type: PrinterType
    var isVisible: Bool = true
    var connectionMode: ConnectionMode = .local
    var octoEverywhereURL: String = ""
    var octoEverywhereAPIKey: String = ""
    var themeColor: String = "blue"
    var pushMode: PushMode = .off
    var cloudflareWorkerURL: String = ""
    var cloudflareNotifySecret: String = ""
    var smartPlugType: SmartPlugType = .tuya
    var smartPlugIP: String = ""
    var smartPlugDeviceID: String = ""
    var smartPlugLocalKey: String = ""
    // Auto-shutdown: a small script on the printer switches the plug off after a
    // print. Everything runs locally; the app only installs and configures it.
    var autoShutdownEnabled: Bool = false
    var autoShutdownDelayMin: Int = 5
    var autoShutdownOnComplete: Bool = true
    var autoShutdownOnCancelled: Bool = false
    /// Energy tracking shares the auto-shutdown daemon on the printer.
    var energyTrackingEnabled: Bool = false
    var energyPricePerKWh: Double = 0.30
    var energyCurrency: String = "EUR"
    /// Prints kept in the printer-side log; 0 = unlimited.
    var energyKeepCount: Int = 100

    enum SmartPlugType: String, Codable {
        case tuya = "tuya"
        case shelly = "shelly"
    }

    // Decode every field tolerantly. Swift's synthesised decoder demands that
    // EVERY non-optional key exists, so adding one property made all stored
    // printers undecodable — and the `try?` at the call site turned that into
    // silent data loss (printers, colours, plug settings, push state all gone).
    // With decodeIfPresent an older file simply keeps its defaults, and any
    // field added later can never break existing installs again.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Only these two make an entry meaningful; a record without them is
        // skipped rather than resurrected as an empty printer.
        name = try c.decode(String.self, forKey: .name)
        ip   = try c.decode(String.self, forKey: .ip)
        id   = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try c.decodeIfPresent(PrinterType.self, forKey: .type) ?? .snapmakerU1
        isVisible = try c.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        connectionMode = try c.decodeIfPresent(ConnectionMode.self, forKey: .connectionMode) ?? .local
        octoEverywhereURL = try c.decodeIfPresent(String.self, forKey: .octoEverywhereURL) ?? ""
        octoEverywhereAPIKey = try c.decodeIfPresent(String.self, forKey: .octoEverywhereAPIKey) ?? ""
        themeColor = try c.decodeIfPresent(String.self, forKey: .themeColor) ?? "blue"
        pushMode = try c.decodeIfPresent(PushMode.self, forKey: .pushMode) ?? .off
        cloudflareWorkerURL = try c.decodeIfPresent(String.self, forKey: .cloudflareWorkerURL) ?? ""
        cloudflareNotifySecret = try c.decodeIfPresent(String.self, forKey: .cloudflareNotifySecret) ?? ""
        smartPlugType = try c.decodeIfPresent(SmartPlugType.self, forKey: .smartPlugType) ?? .tuya
        smartPlugIP = try c.decodeIfPresent(String.self, forKey: .smartPlugIP) ?? ""
        smartPlugDeviceID = try c.decodeIfPresent(String.self, forKey: .smartPlugDeviceID) ?? ""
        smartPlugLocalKey = try c.decodeIfPresent(String.self, forKey: .smartPlugLocalKey) ?? ""
        autoShutdownEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoShutdownEnabled) ?? false
        autoShutdownDelayMin = try c.decodeIfPresent(Int.self, forKey: .autoShutdownDelayMin) ?? 5
        autoShutdownOnComplete = try c.decodeIfPresent(Bool.self, forKey: .autoShutdownOnComplete) ?? true
        autoShutdownOnCancelled = try c.decodeIfPresent(Bool.self, forKey: .autoShutdownOnCancelled) ?? false
        energyTrackingEnabled = try c.decodeIfPresent(Bool.self, forKey: .energyTrackingEnabled) ?? false
        energyPricePerKWh = try c.decodeIfPresent(Double.self, forKey: .energyPricePerKWh) ?? 0.30
        energyCurrency = try c.decodeIfPresent(String.self, forKey: .energyCurrency) ?? "EUR"
        energyKeepCount = try c.decodeIfPresent(Int.self, forKey: .energyKeepCount) ?? 100
    }

    init(id: UUID = UUID(), name: String, ip: String, type: PrinterType) {
        self.id = id; self.name = name; self.ip = ip; self.type = type
    }

    enum PushMode: String, Codable {
        case off = "off"
        case cloudflare = "cloudflare"
    }

    var effectiveBaseURL: String {
        if connectionMode == .octoEverywhere, !octoEverywhereURL.isEmpty {
            return octoEverywhereURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ip
    }

    enum ConnectionMode: String, Codable {
        case local = "local"
        case octoEverywhere = "octoeverywhere"
    }

    enum PrinterType: String, Codable, CaseIterable {
        case snapmakerU1 = "Snapmaker U1"
        case singleNozzle = "Single Nozzle"

        var extruderCount: Int {
            switch self {
            case .snapmakerU1: return 4
            case .singleNozzle: return 1
            }
        }
        var icon: String {
            switch self {
            case .snapmakerU1: return "printer.fill"
            case .singleNozzle: return "printer"
            }
        }
        var imageName: String {
            switch self {
            case .snapmakerU1: return "printer_u1"
            case .singleNozzle: return "printer_single"
            }
        }
    }
}

// MARK: - Custom GCode Command
enum PrinterTarget: String, Codable, CaseIterable {
    case both, singleNozzle, u1
    var label: String {
        switch self {
        case .both:         return lz(en: "Both", de: "Beide", fr: "Les deux", es: "Ambos", pt: "Ambos", it: "Entrambi", zh: "两者", tr: "İkisi de", ru: "Оба", pl: "Oba")
        case .singleNozzle: return "Single Nozzle"
        case .u1:           return "Snapmaker U1"
        }
    }
    var imageName: String {
        switch self {
        case .both:         return "printer_both"
        case .singleNozzle: return "printer_single"
        case .u1:           return "printer_u1"
        }
    }
}

struct CustomCommand: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var gcode: String
    var printerTarget: PrinterTarget = .both
    var colorHex: String = "8B5CF6"
    var sfSymbol: String = "terminal.fill"
    var groupID: String = "default"

    // Tolerant decoding, same reason as PrinterConfig: a field added later must
    // never make the user's saved commands undecodable.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name  = try c.decode(String.self, forKey: .name)
        gcode = try c.decode(String.self, forKey: .gcode)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        printerTarget = try c.decodeIfPresent(PrinterTarget.self, forKey: .printerTarget) ?? .both
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "8B5CF6"
        sfSymbol = try c.decodeIfPresent(String.self, forKey: .sfSymbol) ?? "terminal.fill"
        groupID  = try c.decodeIfPresent(String.self, forKey: .groupID) ?? "default"
    }

    init(id: UUID = UUID(), name: String, gcode: String,
         printerTarget: PrinterTarget = .both, colorHex: String = "8B5CF6",
         sfSymbol: String = "terminal.fill", groupID: String = "default") {
        self.id = id; self.name = name; self.gcode = gcode
        self.printerTarget = printerTarget; self.colorHex = colorHex
        self.sfSymbol = sfSymbol; self.groupID = groupID
    }

    var color: Color {
        guard colorHex.count == 6, let val = UInt64(colorHex, radix: 16) else { return .purple }
        return Color(red: Double((val >> 16) & 0xFF) / 255,
                     green: Double((val >> 8)  & 0xFF) / 255,
                     blue:  Double( val        & 0xFF) / 255)
    }
}

struct CustomCommandGroup: Identifiable, Codable {
    var id: String = UUID().uuidString
    var title: String = ""
}

// Wraps either a static DashboardTile or a dynamic custom command group tile
struct DashboardItem: Identifiable, Equatable {
    let rawID: String
    var id: String { rawID }
    var asStaticTile: DashboardTile? { DashboardTile(rawValue: rawID) }
    var customGroupID: String? { rawID.hasPrefix("cg_") ? String(rawID.dropFirst(3)) : nil }
    // Spacers: invisible placeholders that push adjacent tiles to the right
    var isSpacerItem: Bool { rawID.hasPrefix("__sp_") }
    static func tile(_ t: DashboardTile) -> DashboardItem { DashboardItem(rawID: t.rawValue) }
    static func group(_ gid: String) -> DashboardItem { DashboardItem(rawID: "cg_\(gid)") }
    // widthState 1 = half (default), 2 = third
    static func spacer(widthState: Int = 1) -> DashboardItem {
        let prefix = widthState == 2 ? "__sp_t_" : "__sp_h_"
        return DashboardItem(rawID: "\(prefix)\(UUID().uuidString)")
    }
}
