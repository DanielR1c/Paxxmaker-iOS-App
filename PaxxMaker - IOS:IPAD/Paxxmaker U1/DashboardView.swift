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

// MARK: - Dashboard View
struct DashboardView: View {
    @ObservedObject var printer: PrinterService
    var printerID: String = ""
    /// Where (on screen) the Dashboard/Files/… bar lying over the tiles ends:
    /// the tiles start below it. (This page reaches up under the title bar.)
    var barBottom: CGFloat = 0
    @State private var scrollTop: CGFloat = 0
    private var topInset: CGFloat { max(0, barBottom - scrollTop) }
    /// Pull-to-refresh running — our own spinner below the header.
    @State private var dashRefreshing = false
    /// Scroll position and "scrolling stopped" for that bar, which slides
    /// away with the finger (see `PrintControlView.scrolled`).
    var onScroll: ((CGFloat) -> Void)? = nil
    var onScrollIdle: (() -> Void)? = nil
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("splitscreen_mode") private var splitscreenMode: Bool = false
    @AppStorage("current_splitscreen_count") private var storedSplitscreenCount: Int = 1
    @State private var isLandscape: Bool = false
    /// Width of this printer's page. Two printers side by side (open iPhone
    /// Duo, iPad split) leave each page about as wide as an iPhone, and the
    /// tiles there follow the iPhone rules instead of getting squeezed.
    @State private var pageWidth: CGFloat = 0
    /// iPhone Duo: open it has its own tile layout (a second set of saved
    /// widths/order), closed it uses the phone one — so neither spoils the other.
    @ObservedObject private var duo = DuoState.shared
    /// Wide enough for tiles side by side: iPad, or an open iPhone Duo.
    private var wideLayout: Bool { horizontalSizeClass == .regular || duo.isOpen }

    /// Closed iPhone Duo: how far the bar buttons move right. The bar keeps
    /// the tab-bar column's width (the same as the system's side inset) as its
    /// own inset once more; the page content already reaches past it.
    /// Where the bar buttons end now (global x), and where the page content
    /// ends — the buttons move over by the difference.
    @State private var barButtonsMaxX: CGFloat = 0
    private var duoBarShift: CGFloat {
        let win = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let win, barButtonsMaxX > 0 else { return 0 }
        var contentEnd = win.bounds.width - win.safeAreaInsets.right - 16
        // Two printers side by side: the left page ends at its own edge, not
        // the window's — measured against the window its buttons slid over
        // onto the right page and vanished there.
        if dashFrame.width > 0 { contentEnd = min(contentEnd, dashFrame.maxX - 16) }
        return max(0, contentEnd - barButtonsMaxX)
    }


    /// Input lock and edit/done — in the bar's trailing group.
    @ViewBuilder private var barButtons: some View {
        // Input lock: closed = the control tiles and the printer screen
        // take no touches, so nothing gets sent by accident. Sits next
        // to the settings button, well away from the emergency stop.
        Button {
            haptic(printer.inputLocked ? .light : .medium)
            withAnimation(.easeInOut(duration: 0.2)) { printer.inputLocked.toggle() }
        } label: {
            Image(systemName: printer.inputLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(printer.inputLocked ? .orange : .primary)
        }
        .accessibilityLabel(printer.inputLocked
            ? lz(en: "Unlock input", de: "Eingabe entsperren", fr: "Déverrouiller la saisie", es: "Desbloquear entrada", pt: "Desbloquear entrada", it: "Sblocca input", zh: "解锁输入", tr: "Girişin kilidini aç", ru: "Разблокировать ввод", pl: "Odblokuj wprowadzanie")
            : lz(en: "Lock input", de: "Eingabe sperren", fr: "Verrouiller la saisie", es: "Bloquear entrada", pt: "Bloquear entrada", it: "Blocca input", zh: "锁定输入", tr: "Girişi kilitle", ru: "Заблокировать ввод", pl: "Zablokuj wprowadzanie"))
        if isEditMode {
            Button(lz(en: "Done", de: "Fertig", fr: "Terminé", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { isEditMode = false }
            }
            .fontWeight(.semibold)
        } else {
            Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { isEditMode = true } }) {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 18, weight: .semibold))
            }
        }
    }
    /// Where the pinned webcam starts (global y) — tabletop mode.
    @State private var tabletopTop: CGFloat = 0
    /// Tabletop: which camera fills the upright half (0 = first, 1 = second).
    @State private var tabletopCam = 0
    /// The dashboard's frame on screen — to line columns up with the fold.
    @State private var dashFrame: CGRect = .zero
    /// iPhone Duo half open like a book (fold down the middle): the widths of
    /// a two-column row's left and right tile, so the gap sits on the fold.
    private var bookColumns: (left: CGFloat, right: CGFloat, gap: CGFloat)? {
        guard duo.book, !isEditMode, let fold = duo.fold, dashFrame.width > 0 else { return nil }
        let l = fold.minX - 8 - (dashFrame.minX + 16)
        let r = (dashFrame.maxX - 16) - (fold.maxX + 8)
        guard l > 200, r > 200 else { return nil }
        return (l, r, fold.width + 16)
    }
    /// iPhone Duo half open, lying like a laptop (fold across): the webcam on
    /// the upright half, the controls on the flat half below the fold.
    /// The webcam's height up to the fold, or nil when not in that pose.
    private var tabletopCamHeight: CGFloat? {
        guard duo.tabletop, !isEditMode, let fold = duo.fold,
              tileOrder.contains(where: { $0.rawID == DashboardTile.webcam.rawValue }) else { return nil }
        let h = fold.minY - max(tabletopTop, 1) - 10
        return h > 120 ? h : nil
    }
    /// Tabletop: what else is to watch on the upright half — the second
    /// camera, the printer's own screen. One of them fills the half, a switch
    /// flips between them. (Side by side at 16:9 they left half of it empty,
    /// and the screen alone below the fold left a hole beside it.)
    private var tabletopExtras: [DashboardTile] {
        func shown(_ t: DashboardTile) -> Bool {
            tileOrder.contains(where: { $0.rawID == t.rawValue }) && !dashHiddenSet.contains(t.rawValue)
        }
        var out: [DashboardTile] = []
        if printer.webcam2StreamURL != nil, shown(.webcam2) { out.append(.webcam2) }
        if printer.printerType != .singleNozzle, shown(.screen) { out.append(.screen) }
        return out
    }

    private static let defaultTileOrder     = "webcam,status,hardware,speed,screen,extruder,bed,chamber,preheat,spools,filament,calibration,cleaning,stats"
    private static let defaultHalfWidth     = "filament,calibration"
    // Single-nozzle default: Elektronik|Tempo & Flow, Extruder|Heizbett,
    // Vorheizen|Statistiken, Kalibrierung|Aktive Spule — all half-width pairs.
    private static let defaultTileOrderSN   = "webcam,status,zOffset,hardware,speed,extruder,bed,preheat,stats,calibration,activeSpool"
    private static let defaultHalfWidthSN   = "hardware,speed,extruder,bed,preheat,stats,calibration,activeSpool"
    // Two cameras on a U1 (arranged on the open iPhone Duo, 2026-11-10): both
    // cameras and the printer screen on top, the status beside the screen,
    // the small tiles in rows of three, the extruder card full width last.
    private static let defaultTileOrderTwoCams      = "webcam,webcam2,screen,status,hardware,activeSpool,speed,spools,bed,chamber,stats,filament,calibration,extruder,cg_default"
    private static let defaultHalfWidthTwoCamsWide  = "webcam,webcam2,screen,status,filament,calibration"
    private static let defaultThirdWidthTwoCamsWide = "hardware,speed,bed,activeSpool,spools,chamber"
    // The same on a phone (no thirds there, the status always full width):
    // the cameras side by side, the printer screen full width (beside the
    // status it would stand alone), the small tiles in pairs.
    // Phone default arranged on the iPhone 17 (2026-11-11): both cameras and
    // the printer screen full width on top, the status below them, then the
    // small tiles in pairs (motors|speed, spools|active spool, chamber|bed),
    // the extruder card full width, statistics, filament|calibration.
    private static let defaultTileOrderTwoCamsPhone = "webcam2,webcam,screen,status,hardware,speed,spools,activeSpool,chamber,bed,extruder,stats,filament,calibration,cg_default"
    private static let defaultHalfWidthTwoCamsPhone = "filament,speed,bed,chamber,calibration,hardware,activeSpool,spools"
    // One camera on a U1: the same arrangement without the second camera —
    // camera and printer screen side by side on top, the status full width
    // below them (alone in its row it gets the width).
    private static let defaultHalfWidthOneCamWide  = "webcam,screen,activeSpool,speed,filament,calibration"
    // Wide (iPad / open Duo): tiles of a similar height share a row, so none
    // is stretched — motors, bed and chamber in thirds (the bed and chamber
    // stood empty beside the tall spool tile), active spool and speed in
    // halves, the spools full width (four in a row, short).
    private static let defaultTileOrderOneCamWide  = "webcam,screen,status,hardware,bed,chamber,activeSpool,speed,spools,stats,filament,calibration,extruder,cg_default"
    private static let defaultThirdWidthOneCamWide = "hardware,bed,chamber"
    // The same on a phone with one camera.
    private static let defaultTileOrderOneCamPhone = "webcam,screen,status,hardware,speed,spools,activeSpool,chamber,bed,extruder,stats,filament,calibration,cg_default"
    private static let defaultHalfWidthOneCamPhone = "filament,speed,bed,chamber,calibration,hardware,activeSpool,spools"
    // Two cameras on a single-nozzle printer: the second beside the first.
    private static let defaultTileOrderSNTwoCams    = "webcam,webcam2,status,zOffset,hardware,speed,extruder,bed,preheat,stats,calibration,activeSpool"
    private static let defaultHalfWidthSNTwoCams    = "webcam,webcam2,hardware,speed,extruder,bed,preheat,stats,calibration,activeSpool"
    @State private var showEmergencyConfirm = false
    @State private var showPauseConfirm = false
    @State private var showResumeConfirm = false
    @State private var showCancelConfirm = false
    @State private var showBedTempInput = false
    @State private var bedTempInput = ""

    @State private var tileOrderString: String = DashboardView.defaultTileOrder
    @State private var hiddenTilesString: String = ""
    @State private var tileGridModeString: String = ""
    @State private var halfWidthString: String = DashboardView.defaultHalfWidth
    @State private var thirdWidthString: String = ""
    @State private var isEditMode = false
    @State private var draggedItem: DashboardItem? = nil
    @State private var dropTargetID: String? = nil
    @State private var slotDropTargetID: String? = nil
    @State private var showFanSheet = false
    @State private var showSpoollinkSheet = false
    @State private var fanSheetTitle = ""
    @State private var fanSheetValue: Double = 0
    @State private var fanSheetSetter: ((Double) -> Void)? = nil

    @State private var hideSegmentedPicker = false
    /// Camera 1/2 stream page loaded — then the placeholder keeps quiet.
    @State private var camLoaded: [Int: Bool] = [:]
    /// Raised when the printer comes back online: the camera pages load again
    /// (a stream page loaded while the camera was still starting stays dark).
    @State private var camReload = 0
    /// Camera 1/2 tapped: play/pause its stream.
    @State private var camToggle: [Int: Int] = [:]
    /// A camera opened in full screen (from its tile's button).
    @State private var fullscreenCam: FullscreenCam? = nil
    @State private var lastScrollOffset: CGFloat = 0

    var tileOrder: [DashboardItem] {
        let hidden = Set(hiddenTilesString.split(separator: ",").map(String.init))
        let parts = tileOrderString.split(separator: ",").map { String($0) }
        let saved: [DashboardItem] = parts.compactMap { rawID in
            if rawID.hasPrefix("__sp_") { return DashboardItem(rawID: rawID) }
            let id = rawID == "customCommands" ? "cg_default" : rawID
            if let t = DashboardTile(rawValue: id) { return .tile(t) }
            if id.hasPrefix("cg_") {
                let gid = String(id.dropFirst(3))
                if settings.customCommandGroups.contains(where: { $0.id == gid }) { return .group(gid) }
            }
            return nil
        }
        let existingStaticTiles = Set(saved.compactMap { $0.asStaticTile })
        let missingStatic = DashboardTile.allCases
            .filter { !existingStaticTiles.contains($0) }
            .map { DashboardItem.tile($0) }
        let existingGroupIDs = Set(saved.compactMap { $0.customGroupID })
        let missingGroups = settings.customCommandGroups
            .filter { !existingGroupIDs.contains($0.id) }
            .map { DashboardItem.group($0.id) }
        return (saved + missingStatic + missingGroups)
            .filter { !hidden.contains($0.rawID) }
            .filter {
                guard let gid = $0.customGroupID else { return true }
                return !settings.customCommands.filter { $0.groupID == gid }.isEmpty
            }
            .filter { item -> Bool in
                guard let t = item.asStaticTile else { return true }
                if t == .webcam     { return printer.webcamConfigured }
                if t == .webcam2    { return printer.webcam2StreamURL != nil }
                if t == .smartPlug  { return !printer.smartPlugIP.isEmpty }
                if t == .activeSpool { return printer.spoolmanAvailable }
                if t == .energyCost { return printer.energyTrackingEnabled }
                if t == .zOffset { return printer.printerType == .singleNozzle }
                return true
            }
    }

    var allTileItems: [DashboardItem] {
        let snExcluded: Set<DashboardTile> = [.screen, .filament, .spools, .cleaning, .chamber]
        func isApplicable(_ t: DashboardTile) -> Bool {
            if t == .webcam     { return printer.webcamConfigured }
            if t == .webcam2    { return printer.webcam2StreamURL != nil }
            if t == .smartPlug  { return !printer.smartPlugIP.isEmpty }
            if t == .activeSpool { return printer.spoolmanAvailable }
            if t == .energyCost { return printer.energyTrackingEnabled }
            if t == .preheat { return printer.printerType == .singleNozzle }
            if t == .zOffset { return printer.printerType == .singleNozzle }
            if t == .speed { return true }
            return printer.printerType == .singleNozzle ? !snExcluded.contains(t) : t != .cleaning
        }
        let parts = tileOrderString.split(separator: ",").map { String($0) }
        let saved: [DashboardItem] = parts.compactMap { rawID in
            if rawID.hasPrefix("__sp_") { return DashboardItem(rawID: rawID) }
            let id = rawID == "customCommands" ? "cg_default" : rawID
            if let t = DashboardTile(rawValue: id) {
                return isApplicable(t) ? .tile(t) : nil
            }
            if id.hasPrefix("cg_") {
                let gid = String(id.dropFirst(3))
                if settings.customCommandGroups.contains(where: { $0.id == gid }) { return .group(gid) }
            }
            return nil
        }
        let existingStaticTiles = Set(saved.compactMap { $0.asStaticTile })
        let missingStatic = DashboardTile.allCases
            .filter { !existingStaticTiles.contains($0) && isApplicable($0) }
            .map { DashboardItem.tile($0) }
        let existingGroupIDs = Set(saved.compactMap { $0.customGroupID })
        let missingGroups = settings.customCommandGroups
            .filter { !existingGroupIDs.contains($0.id) }
            .map { DashboardItem.group($0.id) }
        return (saved + missingStatic + missingGroups)
            .filter {
                guard let gid = $0.customGroupID else { return true }
                return !settings.customCommands.filter { $0.groupID == gid }.isEmpty
            }
    }

    var dashHiddenSet: Set<String> { Set(hiddenTilesString.split(separator: ",").map(String.init)) }

    func toggleHiddenTile(_ item: DashboardItem) {
        var set = dashHiddenSet
        if set.contains(item.rawID) { set.remove(item.rawID) } else { set.insert(item.rawID) }
        hiddenTilesString = set.joined(separator: ",")
        UserDefaults.standard.set(hiddenTilesString, forKey: lKey("hidden_tiles"))
    }

    private func applyTileOrder(_ items: [DashboardItem]) {
        var t = Transaction(animation: nil)
        t.disablesAnimations = true
        withTransaction(t) {
            tileOrderString = items.map(\.rawID).joined(separator: ",")
            UserDefaults.standard.set(tileOrderString, forKey: lKey("dashboard_tile_order"))
        }
    }

    // Unified move: removes the tile, leaves a spacer at the source if it shared
    // a row with other real tiles, then places the tile before/after the target.
    private func moveTile(id: String, targetID: String, placeBefore: Bool) {
        var items = allTileItems
        guard let tileIdx = items.firstIndex(where: { $0.rawID == id }),
              items.firstIndex(where: { $0.rawID == targetID }) != nil,
              id != targetID else { return }

        let tileItem = items[tileIdx]
        let ews = effectiveWidthState(for: tileItem)

        let rows = tileRows(from: items)
        let sharedRow = rows.first { $0.contains { $0.rawID == id } }
        let sharesRow = (sharedRow?.filter { !$0.isSpacerItem }.count ?? 0) > 1

        items.remove(at: tileIdx)

        if sharesRow && ews > 0 {
            items.insert(.spacer(widthState: ews), at: tileIdx)
        }

        guard let newTargetIdx = items.firstIndex(where: { $0.rawID == targetID }) else { return }
        items.insert(tileItem, at: placeBefore ? newTargetIdx : newTargetIdx + 1)
        applyTileOrder(items)
    }

    func reorderItem(withID id: String, before targetID: String) {
        moveTile(id: id, targetID: targetID, placeBefore: true)
    }

    // Drop a tile onto another one: the dragged tile takes that spot and the
    // target — plus everything after it — slides along; no tiles are swapped and
    // no gap is left behind. Dragging upwards inserts before the target (it
    // slides down), dragging downwards inserts after it.
    func insertTile(withID id: String, at targetID: String) {
        var items = allTileItems
        guard id != targetID,
              let fromIdx = items.firstIndex(where: { $0.rawID == id }),
              let toIdx   = items.firstIndex(where: { $0.rawID == targetID }) else { return }
        let movingDown = fromIdx < toIdx
        let tile = items.remove(at: fromIdx)
        guard let t = items.firstIndex(where: { $0.rawID == targetID }) else { return }
        items.insert(tile, at: movingDown ? t + 1 : t)
        applyTileOrder(items)
    }

    func reorderItem(withID id: String, after targetID: String) {
        moveTile(id: id, targetID: targetID, placeBefore: false)
    }


    var gridModeTiles: Set<String> { Set(tileGridModeString.split(separator: ",").map(String.init)) }

    func toggleGridMode(_ item: DashboardItem) {
        var set = gridModeTiles
        if set.contains(item.rawID) { set.remove(item.rawID) } else { set.insert(item.rawID) }
        tileGridModeString = set.joined(separator: ",")
        UserDefaults.standard.set(tileGridModeString, forKey: lKey("tile_grid_mode"))
    }

    func supportsGridMode(_ item: DashboardItem) -> Bool {
        item.rawID == DashboardTile.spools.rawValue
    }

    var halfWidthTiles: Set<String> { Set(halfWidthString.split(separator: ",").map(String.init)) }
    var thirdWidthTiles: Set<String> { Set(thirdWidthString.split(separator: ",").map(String.init)) }

    // Number of printers currently shown side by side (1 when not in splitscreen)
    var sideBySideCount: Int { splitscreenMode ? storedSplitscreenCount : 1 }

    // 0 = full width, 1 = half width (2 per row), 2 = third width (3 per row)
    func tileWidthState(_ item: DashboardItem) -> Int {
        if thirdWidthTiles.contains(item.rawID) { return 2 }
        if halfWidthTiles.contains(item.rawID) { return 1 }
        return 0
    }

    func setTileWidth(_ item: DashboardItem, state: Int) {
        var halves = halfWidthTiles
        var thirds = thirdWidthTiles
        halves.remove(item.rawID)
        thirds.remove(item.rawID)
        if state == 1 { halves.insert(item.rawID) }
        else if state == 2 { thirds.insert(item.rawID) }
        halfWidthString = halves.joined(separator: ",")
        thirdWidthString = thirds.joined(separator: ",")
        UserDefaults.standard.set(halfWidthString, forKey: lKey("tile_half_width"))
        UserDefaults.standard.set(thirdWidthString, forKey: lKey("tile_third_width"))
    }

    // Max allowed width state (0=full only, 1=full/half, 2=full/half/third) per context
    func maxWidthState(for item: DashboardItem) -> Int {
        // Page narrower than ~540 pt of content (iPhone width): iPhone rules.
        // Thirds would be ~120 pt and a half U1 extruder ~190 pt there —
        // labels broke letter by letter.
        let narrowPage = pageWidth > 0 && pageWidth - 32 < 540
        // A phone on its side is as wide as a small iPad page: its rules.
        let isIPad = (wideLayout || phoneLandscape) && !narrowPage
        guard isIPad else {
            // iPhone: status always locked full; extruder only for the U1
            // (multi-nozzle card is wide) — single-nozzle extruder is compact
            // and may go half. Bed/chamber are their own half-capable tiles.
            var locked: Set<String> = [DashboardTile.status.rawValue]
            if printer.printerType == .snapmakerU1 { locked.insert(DashboardTile.extruder.rawValue) }
            return locked.contains(item.rawID) ? 0 : 1
        }
        let primaryTiles: Set<String> = [DashboardTile.webcam.rawValue, DashboardTile.status.rawValue, DashboardTile.screen.rawValue]
        let heavyTiles:   Set<String> = [DashboardTile.extruder.rawValue]
        let count = sideBySideCount
        if isLandscape {
            if count >= 3 {
                // Landscape 3-split: webcam/status/screen/extruder/bed → full only; rest → full/half
                if primaryTiles.contains(item.rawID) || heavyTiles.contains(item.rawID) { return 0 }
                return 1
            }
            if count == 2 {
                // Landscape 2-split: webcam/status/screen/extruder/bed → full/half; rest → full/half/third
                if primaryTiles.contains(item.rawID) || heavyTiles.contains(item.rawID) { return 1 }
                return 2
            }
            // Landscape single: all → full/half/third
            return 2
        } else {
            if count >= 2 {
                // Portrait 2-split: webcam/status/screen/extruder/bed → full/half; rest → full/half/third
                if primaryTiles.contains(item.rawID) || heavyTiles.contains(item.rawID) { return 1 }
                return 2
            }
            // Portrait single: webcam/screen/extruder/bed → full/half; status+rest → full/half/third
            let portraitSingleHalf: Set<String> = [DashboardTile.webcam.rawValue, DashboardTile.screen.rawValue]
            if portraitSingleHalf.contains(item.rawID) || heavyTiles.contains(item.rawID) { return 1 }
            return 2
        }
    }

    /// Phone on its side (first use, nothing saved yet): order, half and
    /// third widths. Rows add up to full width, so no tile stands alone.
    static func landscapeDefaults(singleNozzle: Bool, cams: Int) -> (order: String, half: String, third: String) {
        if singleNozzle {
            // Every row full: halves in pairs, the three readings as thirds.
            // One camera beside the status (Z offset then pairs with the
            // speed); two cameras side by side, status and Z offset below.
            let order = cams == 1
                ? "webcam,status,zOffset,speed,hardware,extruder,bed,preheat,calibration,activeSpool,stats,cg_default"
                : (cams >= 2 ? "webcam,webcam2," : "") + "status,zOffset,hardware,extruder,bed,speed,preheat,calibration,activeSpool,stats,cg_default"
            return (order, "webcam,webcam2,status,zOffset,speed,preheat,calibration,activeSpool", "hardware,extruder,bed")
        }
        switch cams {
        case 2:
            return ("webcam,webcam2,screen,status,speed,hardware,bed,chamber,extruder,spools,activeSpool,filament,calibration,stats,cg_default",
                    "status,speed,spools,activeSpool,filament,calibration",
                    "webcam,webcam2,screen,hardware,bed,chamber")
        case 1:
            return ("webcam,screen,status,speed,hardware,bed,chamber,extruder,spools,activeSpool,filament,calibration,stats,cg_default",
                    "webcam,screen,status,speed,spools,activeSpool,filament,calibration",
                    "hardware,bed,chamber")
        default:
            return ("screen,status,hardware,bed,chamber,extruder,speed,spools,activeSpool,filament,calibration,stats,cg_default",
                    "screen,status,speed,spools,activeSpool,filament,calibration,stats",
                    "hardware,bed,chamber")
        }
    }

    /// The U1's heads: 2×2, or all four side by side on a phone on its side
    /// when the tile has the full width (2×2 left half the row empty).
    private var extruderColumns: Int {
        guard phoneLandscape, printer.extruderCount >= 4,
              effectiveWidthState(for: .tile(.extruder)) == 0, pageWidth - 32 >= 560 else { return 2 }
        return 4
    }

    /// The narrowest a tile may get: the U1's two-head extruder card needs
    /// room for both heads side by side, everything else a sensible minimum.
    private func minCellWidth(for item: DashboardItem) -> CGFloat {
        if item.rawID == DashboardTile.extruder.rawValue && printer.printerType == .snapmakerU1 { return 300 }
        // 150: a half tile on the smallest iPhones (~165 pt) stays half.
        return 150
    }

    /// Width a tile would get as half (1) or third (2) of this page.
    private func cellWidth(state: Int) -> CGFloat {
        let content = pageWidth - 32
        let n: CGFloat = state == 2 ? 3 : (state == 1 ? 2 : 1)
        return (content - 12 * (n - 1)) / n
    }

    // Actual display state: stored preference clamped to what the current context allows
    func effectiveWidthState(for item: DashboardItem) -> Int {
        if item.rawID.hasPrefix("__sp_t_") { return 2 }  // third-width spacer
        if item.isSpacerItem { return 1 }                 // half-width spacer
        var state = min(tileWidthState(item), maxWidthState(for: item))
        // And never narrower than the tile can be laid out — measured on this
        // page, whatever the device and pose (the extruder as a third of the
        // upright Duo broke "No filament" letter by letter).
        if pageWidth > 0 {
            let minW = minCellWidth(for: item)
            while state > 0 && cellWidth(state: state) < minW { state -= 1 }
        }
        return state
    }

    // Cycles full → half → (third if allowed) → full
    func cycleWidth(_ item: DashboardItem) {
        let max = maxWidthState(for: item)
        setTileWidth(item, state: (tileWidthState(item) + 1) % (max + 1))
    }

    // Groups tiles into rows using a 6-unit bin: full=6, half=3, third=2.
    // Mixed half+third tiles on the same row are allowed as long as total ≤ 6.
    // Literal order, spacers included — used for edit mode and normal view alike.
    func tileRows(from items: [DashboardItem]) -> [[DashboardItem]] {
        func unitCount(_ item: DashboardItem) -> Int {
            switch effectiveWidthState(for: item) {
            case 2: return 2
            case 1: return 3
            default: return 6
            }
        }
        var rows: [[DashboardItem]] = []
        var currentRow: [DashboardItem] = []
        var remaining = 6
        for item in items {
            let u = unitCount(item)
            if u == 6 || u > remaining {
                if !currentRow.isEmpty { rows.append(currentRow) }
                if u == 6 {
                    rows.append([item])
                    currentRow = []
                    remaining = 6
                } else {
                    currentRow = [item]
                    remaining = 6 - u
                }
            } else {
                currentRow.append(item)
                remaining -= u
                if remaining == 0 {
                    rows.append(currentRow)
                    currentRow = []
                    remaining = 6
                }
            }
        }
        if !currentRow.isEmpty { rows.append(currentRow) }
        return rows
    }

    /// A phone on its side (not the Duo): the tiles get a layout of their own,
    /// started from the upright one with the media side by side.
    @ObservedObject private var landscapeSideForLayout = LandscapeSide.shared
    private var phoneLandscape: Bool { landscapeSideForLayout.phoneLandscape }

    private func lKey(_ base: String) -> String {
        if duo.isOpen { return "\(base)_duo_\(printerID)" }
        if phoneLandscape { return "\(base)_land_\(printerID)" }
        return "\(base)_\(printerID)"
    }

    func loadLayout() {
        let ud = UserDefaults.standard
        // A phone on its side lays out like the wide (iPad) page.
        let iPad = wideLayout || phoneLandscape
        let sn = printer.printerType == .singleNozzle
        // An open Duo without a layout of its own starts from the phone's
        // order and hidden tiles (only the widths differ). On its side the
        // phone keeps only which tiles are hidden — order and widths come
        // from the wide defaults (the upright order made gaps there).
        func phone(_ base: String) -> String? {
            let take = duo.isOpen || (phoneLandscape && base == "hidden_tiles")
            return take ? ud.string(forKey: "\(base)_\(printerID)") : nil
        }
        // Two cameras connected: their own default arrangement.
        let twoCams = printer.webcamConfigured && printer.webcam2StreamURL != nil
        let defaultOrder = twoCams
            ? (sn ? DashboardView.defaultTileOrderSNTwoCams : (iPad ? DashboardView.defaultTileOrderTwoCams : DashboardView.defaultTileOrderTwoCamsPhone))
            : (sn ? DashboardView.defaultTileOrderSN
                  : (iPad ? DashboardView.defaultTileOrderOneCamWide : DashboardView.defaultTileOrderOneCamPhone))
        // A phone on its side: its own defaults (only ~380 pt tall — media
        // in thirds, nothing left standing alone).
        let land = phoneLandscape ? DashboardView.landscapeDefaults(singleNozzle: sn, cams: twoCams ? 2 : (printer.webcamConfigured ? 1 : 0)) : nil
        tileOrderString = ud.string(forKey: lKey("dashboard_tile_order")) ?? phone("dashboard_tile_order") ?? land?.order ?? defaultOrder
        // The motor tile (split off the status tile): into a saved layout once,
        // right below the status tile — appended it would land at the very end.
        if !tileOrderString.contains(DashboardTile.hardware.rawValue),
           !ud.bool(forKey: lKey("hardware_tile_added")) {
            var parts = tileOrderString.split(separator: ",").map(String.init)
            if let i = parts.firstIndex(of: DashboardTile.status.rawValue) {
                parts.insert(DashboardTile.hardware.rawValue, at: i + 1)
                tileOrderString = parts.joined(separator: ",")
                ud.set(tileOrderString, forKey: lKey("dashboard_tile_order"))
            }
            ud.set(true, forKey: lKey("hardware_tile_added"))
        }
        // The Z offset tile (single nozzle): into a saved layout once, below the status tile.
        if sn, !tileOrderString.contains(DashboardTile.zOffset.rawValue),
           !ud.bool(forKey: lKey("zoffset_tile_added")) {
            var parts = tileOrderString.split(separator: ",").map(String.init)
            if let i = parts.firstIndex(of: DashboardTile.status.rawValue) {
                parts.insert(DashboardTile.zOffset.rawValue, at: i + 1)
                tileOrderString = parts.joined(separator: ",")
                ud.set(tileOrderString, forKey: lKey("dashboard_tile_order"))
            }
            ud.set(true, forKey: lKey("zoffset_tile_added"))
        }
        hiddenTilesString = ud.string(forKey: lKey("hidden_tiles")) ?? phone("hidden_tiles") ?? ""
        tileGridModeString = ud.string(forKey: lKey("tile_grid_mode")) ?? ""
        let defaultHalf: String
        var defaultThird = ""
        if twoCams && sn {
            defaultHalf = DashboardView.defaultHalfWidthSNTwoCams
        } else if twoCams {
            defaultHalf = iPad ? DashboardView.defaultHalfWidthTwoCamsWide : DashboardView.defaultHalfWidthTwoCamsPhone
            if iPad { defaultThird = DashboardView.defaultThirdWidthTwoCamsWide }
        } else if sn {
            defaultHalf = DashboardView.defaultHalfWidthSN
        } else {
            var half = iPad ? DashboardView.defaultHalfWidthOneCamWide : DashboardView.defaultHalfWidthOneCamPhone
            // No camera at all: the printer screen alone on top, full width.
            if !printer.webcamConfigured {
                half = half.split(separator: ",").filter { $0 != "webcam" && $0 != "screen" }.joined(separator: ",")
            }
            defaultHalf = half
            if iPad { defaultThird = DashboardView.defaultThirdWidthOneCamWide }
        }
        let halfStr = ud.string(forKey: lKey("tile_half_width")) ?? land?.half ?? defaultHalf
        let thirdStr = ud.string(forKey: lKey("tile_third_width")) ?? land?.third ?? defaultThird
        halfWidthString = halfStr
        thirdWidthString = thirdStr
        // Speed & Flow left the status tile and is a tile of its own (also on
        // the U1 now): once into every saved layout, full width right below
        // the status tile, where those controls used to be. A half-width
        // status keeps its partner — the new tile goes after that pair, so no
        // existing pair is split (gaps stay in place now).
        // Also shown, in case it had been hidden while the status tile still
        // carried the same controls.
        if !ud.bool(forKey: lKey("speed_tile_added")) {
            var parts = tileOrderString.split(separator: ",").map(String.init)
            if !parts.contains(DashboardTile.speed.rawValue),
               let i = parts.firstIndex(of: DashboardTile.status.rawValue) {
                let narrow = Set((halfStr + "," + thirdStr).split(separator: ",").map(String.init))
                var at = i + 1
                // (On a phone the status tile is always full width.)
                if iPad && narrow.contains(DashboardTile.status.rawValue) {
                    while at < parts.count, narrow.contains(parts[at]) || parts[at].hasPrefix("__sp_") { at += 1 }
                }
                parts.insert(DashboardTile.speed.rawValue, at: min(at, parts.count))
                tileOrderString = parts.joined(separator: ",")
                ud.set(tileOrderString, forKey: lKey("dashboard_tile_order"))
            }
            var hidden = hiddenTilesString.split(separator: ",").map(String.init)
            if hidden.contains(DashboardTile.speed.rawValue) {
                hidden.removeAll { $0 == DashboardTile.speed.rawValue }
                hiddenTilesString = hidden.joined(separator: ",")
                ud.set(hiddenTilesString, forKey: lKey("hidden_tiles"))
            }
            ud.set(true, forKey: lKey("speed_tile_added"))
        }
    }

    /// The printer's reason for stopping, while a print is paused or failed.
    private var activeFault: PrinterFault? {
        guard ["paused", "error", "printing"].contains(printer.printState) else { return nil }
        return printer.faults.first { $0.level >= 2 }
    }

    var stateColor: Color {
        if activeFault != nil && printer.printState != "printing" { return .red }
        switch printer.printState {
        case "printing": return .green
        case "paused": return .orange
        case "error": return .red
        case "complete": return .blue
        default: return .gray
        }
    }
    var stateLabel: String {
        switch printer.printState {
        case "printing": return lz(en: "Printing", de: "Druckt", fr: "En cours", es: "Imprimiendo", pt: "Imprimindo", it: "Stampa in corso", zh: "打印中", tr: "Yazdırıyor", ru: "Печать", pl: "Drukuje")
        case "paused":   return lz(en: "Paused", de: "Pausiert", fr: "En pause", es: "Pausado", pt: "Pausado", it: "In pausa", zh: "已暂停", tr: "Duraklatıldı", ru: "Пауза", pl: "Wstrzymano")
        case "error":    return lz(en: "Error", de: "Fehler", fr: "Erreur", es: "Error", pt: "Erro", it: "Errore", zh: "错误", tr: "Hata", ru: "Ошибка", pl: "Błąd")
        case "complete": return lz(en: "Done", de: "Fertig", fr: "Terminé", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")
        case "standby":  return lz(en: "Ready", de: "Bereit", fr: "Prêt", es: "Listo", pt: "Pronto", it: "Pronto", zh: "就绪", tr: "Hazır", ru: "Готов", pl: "Gotowa")
        default:         return lz(en: "Unknown", de: "Unbekannt", fr: "Inconnu", es: "Desconocido", pt: "Desconhecido", it: "Sconosciuto", zh: "未知", tr: "Bilinmiyor", ru: "Неизвестно", pl: "Nieznany")
        }
    }

    // Column span (in a 6-unit grid) for a tile width state.
    private func gridSpan(_ ews: Int) -> Int { ews == 2 ? 2 : (ews == 1 ? 3 : 6) }

    // One tile as it appears in the grid: editable in edit mode, otherwise the
    // normal tile with a long-press to enter edit mode.
    @ViewBuilder
    private func tileCell(for tile: DashboardItem) -> some View {
        if isEditMode {
            editableTile(for: tile)
        } else {
            tileView(for: tile)
                .onLongPressGesture(minimumDuration: 0.4) {
                    haptic(.medium)
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { isEditMode = true }
                }
        }
    }

    // One dashboard row — mixed widths use a 6-unit Grid, uniform widths a LazyVGrid.
    @ViewBuilder
    private func dashboardRow(_ row: [DashboardItem], rowIndex: Int) -> some View {
        let eWSes = row.map { effectiveWidthState(for: $0) }
        let isMixedRow = eWSes.count > 1 && !eWSes.dropFirst().allSatisfy { $0 == eWSes[0] }
        if isMixedRow {
            mixedRow(row, eWSes: eWSes, rowIndex: rowIndex)
        } else {
            uniformRow(row, eWSes: eWSes, rowIndex: rowIndex)
        }
    }

    @ViewBuilder
    private func mixedRow(_ row: [DashboardItem], eWSes: [Int], rowIndex: Int) -> some View {
        let totalUnits = eWSes.reduce(0) { $0 + gridSpan($1) }
        let remainingUnits = 6 - totalUnits
        if pageWidth > 0 {
            // Widths worked out from the page (6 units, 12 pt gaps): a Grid
            // sized its columns by their content — a picture tile came out
            // narrower than its third and sat indented.
            let unit = (pageWidth - 32 - 12 * 5) / 6
            let width: (Int) -> CGFloat = { span in unit * CGFloat(span) + 12 * CGFloat(span - 1) }
            HStack(alignment: .top, spacing: 12) {
                ForEach(row) { tile in
                    tileCell(for: tile)
                        .frame(width: width(gridSpan(effectiveWidthState(for: tile))))
                        .frame(maxHeight: .infinity)
                }
                if remainingUnits > 0 {
                    emptySlotDropZone(
                        slotID: "__slot_mixed_\(row.last?.rawID ?? "")_\(rowIndex)",
                        anchorID: row.last?.rawID ?? ""
                    )
                    .frame(width: width(remainingUnits))
                    .frame(maxHeight: .infinity)
                }
            }
            // One height for the row: the tallest tile's.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
        } else {
        Grid(horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                ForEach(row) { tile in
                    tileCell(for: tile)
                        .frame(maxHeight: .infinity)
                        .gridCellColumns(gridSpan(effectiveWidthState(for: tile)))
                }
                if remainingUnits > 0 {
                    emptySlotDropZone(
                        slotID: "__slot_mixed_\(row.last?.rawID ?? "")_\(rowIndex)",
                        anchorID: row.last?.rawID ?? ""
                    )
                    .gridCellColumns(remainingUnits)
                }
            }
        }
        // One height for the row: the tallest tile's.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func uniformRow(_ row: [DashboardItem], eWSes: [Int], rowIndex: Int) -> some View {
        let ews0 = eWSes.first ?? 0
        let colCount = ews0 == 2 ? 3 : (ews0 == 1 ? 2 : 1)
        if colCount == 2, let b = bookColumns {
            // Book pose: one tile on each half, none across the fold. The two
            // halves differ (the camera strip takes from one): pictures
            // (webcam, printer screen) scale, so they go to the narrower half
            // and the controls get the room.
            let media: Set<String> = [DashboardTile.webcam.rawValue, DashboardTile.screen.rawValue]
            let swap = row.count > 1 && (media.contains(row[0].rawID) != media.contains(row[1].rawID))
                && (media.contains(row[0].rawID) == (b.left > b.right))
            let first = swap ? row[1] : row[0]
            let second: DashboardItem? = row.count > 1 ? (swap ? row[0] : row[1]) : nil
            HStack(alignment: .top, spacing: 0) {
                tileCell(for: first).frame(width: b.left).frame(maxHeight: .infinity)
                Spacer(minLength: b.gap)
                if let second { tileCell(for: second).frame(width: b.right).frame(maxHeight: .infinity) }
                else { Color.clear.frame(width: b.right, height: 1) }
            }
            // Both halves as tall as the taller tile.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
        } else if colCount == 3, let b = bookColumns {
            // Book pose, a row of thirds: the middle tile would lie across the
            // fold — the tiles go in pairs, one on each half.
            VStack(spacing: 12) {
                ForEach(Array(stride(from: 0, to: row.count, by: 2)), id: \.self) { i in
                    HStack(alignment: .top, spacing: 0) {
                        tileCell(for: row[i]).frame(width: b.left).frame(maxHeight: .infinity)
                        Spacer(minLength: b.gap)
                        if i + 1 < row.count { tileCell(for: row[i + 1]).frame(width: b.right).frame(maxHeight: .infinity) }
                        else { Color.clear.frame(width: b.right, height: 1) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
        } else {
        let cols = colCount
        LazyVGrid(
            // Tiles in a row share its height (the grid proposes it); each
            // tile fills it.
            columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols),
            spacing: 0
        ) {
            ForEach(row) { tile in
                tileCell(for: tile)
            }
            if cols > row.count {
                ForEach(0..<(cols - row.count), id: \.self) { slotIdx in
                    emptySlotDropZone(
                        slotID: "__slot_\(row.last?.rawID ?? "")_\(rowIndex)_\(slotIdx)",
                        anchorID: row.last?.rawID ?? ""
                    )
                }
            }
        }
        .padding(.horizontal, 16)
        }
    }

    var body: some View {
        if duo.standing && !isEditMode {
            standMonitor
        } else {
            dashboardBody
        }
    }

    /// iPhone Duo standing half open on its outer display: the screen becomes
    /// a monitor — camera(s) and printer display, progress over them, as on
    /// the upright half in tabletop mode, but over the whole screen.
    private var standMonitor: some View {
        // The picture over the whole screen, camera cut-out and side strip
        // included; the buttons keep clear of them (the safe area, read
        // before it is ignored).
        GeometryReader { outer in
            let ins = outer.safeAreaInsets
            GeometryReader { g in
                tabletopMonitor(height: g.size.height, fill: g.size, inset: ins)
            }
            .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var dashboardBody: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 12) {
                    // Demo mode banner
                    if printer.isDemoMode {
                        HStack(spacing: 8) {
                            Image(systemName: "play.circle.fill").font(.system(size: 13, weight: .semibold))
                            Text(lz(en: "Demo Mode – No real printer connected", de: "Demo-Modus – Kein echter Drucker verbunden", fr: "Mode démo – Aucune imprimante connectée", es: "Modo demo – Sin impresora real", pt: "Modo Demo – Nenhuma impressora real conectada", it: "Modalità Demo – Nessuna stampante reale collegata", zh: "演示模式 – 未连接真实打印机", tr: "Demo modu – Gerçek yazıcı bağlı değil", ru: "Демо-режим – реальный принтер не подключён", pl: "Tryb demo – brak podłączonej drukarki"))
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.purple.opacity(0.75))
                        .cornerRadius(14)
                        .padding(.horizontal, 16)
                    }

                    // Offline banner
                    if !printer.isOnline && !printer.isDemoMode {
                        HStack(spacing: 10) {
                            Image(systemName: "wifi.slash").font(.system(size: 13, weight: .semibold))
                            Text(lz(en: "Not connected", de: "Keine Verbindung", fr: "Non connecté", es: "Sin conexión", pt: "Não conectado", it: "Non connesso", zh: "未连接", tr: "Bağlı değil", ru: "Не подключено", pl: "Nie połączono"))
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Button {
                                haptic(.light)
                                printer.fetchStatus()
                            } label: {
                                Text(lz(en: "Retry", de: "Erneut", fr: "Réessayer", es: "Reintentar", pt: "Repetir", it: "Riprova", zh: "重试", tr: "Tekrar dene", ru: "Повторить", pl: "Ponów"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(Color.white.opacity(0.22)).cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.red.opacity(0.7))
                        .cornerRadius(14)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    // Normal view = the edit-mode arrangement: same order, same
                    // rows, deliberate gaps (spacers / empty slots) stay empty.
                    // Packing tiles into gaps made them jump after "Done".
                    // Same item list as edit mode, minus hidden tiles (tileOrder
                    // also carried tiles that render nothing on this printer,
                    // e.g. Preheat on the U1 — they'd hold an invisible slot).
                    let upright = tabletopCamHeight != nil ? Set(([.webcam] + tabletopExtras).map(\.rawValue)) : []
                    let shown = allTileItems.filter {
                        !dashHiddenSet.contains($0.rawID) && !upright.contains($0.rawID)
                    }
                    let rows = tileRows(from: isEditMode ? allTileItems : shown)
                    // Rows everywhere (also on the open iPhone Duo): tiles side by
                    // side share one height and fill it — staggered columns of
                    // tall and flat tiles looked restless.
                    ForEach(0..<rows.count, id: \.self) { rowIndex in
                        dashboardRow(rows[rowIndex], rowIndex: rowIndex)
                    }
                    Spacer(minLength: 20)
                }
                // Away from home (status via Live Activity, LAN unreachable) the
                // commands can't reach the printer — disable all tile controls so
                // they don't pretend to work. `.disabled` greys out the actual
                // controls (buttons/toggles/steppers) but leaves the info
                // displays (progress, temperatures) fully readable.
                .disabled(printer.isViaLiveActivity && !isEditMode)
                // Tabletop: the camera inset above already starts below the
                // header — adding the header's room again left a wide gap
                // below the fold.
                .padding(.top, tabletopCamHeight != nil ? 4 : 8 + topInset)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: printer.isOnline)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: DashScrollOffsetKey.self,
                            value: geo.frame(in: .named("dashScroll")).minY
                        )
                    }
                )
            }
            .coordinateSpace(name: "dashScroll")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if duo.isFoldable { dashFrame = $0 } }
            // Tabletop (iPhone Duo): the webcam stays on the upright half, the
            // tiles scroll on the flat half below the fold.
            .safeAreaInset(edge: .top, spacing: 0) {
                if duo.tabletop, let fold = duo.fold, let h = tabletopCamHeight {
                    VStack(spacing: 0) {
                        // The upright half as a monitor: one camera as large as it
                        // fits, the print's progress over it.
                        tabletopMonitor(height: h)
                            .frame(height: h)
                            .padding(.horizontal, 16)
                        Color.clear.frame(height: fold.height + 18)
                    }
                    // Below the glass header (title and picker), not under it.
                    .padding(.top, 8 + topInset)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { tabletopTop = $0 + 8 + topInset }
                    .transition(.opacity)
                } else if duo.tabletop {
                    // Measure where the inset would start before the first layout.
                    Color.clear.frame(height: 0)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { tabletopTop = $0 + 8 + topInset }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: duo.tabletop)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .refreshable {
                // The system spinner sits under the glass header (the tiles
                // scroll beneath it), so a spinner of our own shows below it —
                // and stays a moment, the fetches run on their own.
                withAnimation { dashRefreshing = true }
                printer.fetchStatus()
                printer.fetchHistoryTotals()
                if printer.printerType == .snapmakerU1 {
                    printer.fetchFilamentSlots()
                    printer.fetchU1ExtendedStatus()
                }
                printer.fetchWebcamConfig()
                printer.fetchSpoolmanStatus()
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                withAnimation { dashRefreshing = false }
            }
            .overlay(alignment: .top) {
                if dashRefreshing {
                    ProgressView()
                        .controlSize(.regular)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(.top, topInset + 10)
                        .transition(.scale.combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            // The Dashboard/Files/… bar follows the finger (PrintControlView).
            .modifier(ReportScroll(onScroll: onScroll, onIdle: onScrollIdle))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { scrollTop = $0 }
        }
        .preference(key: HidePickerKey.self, value: hideSegmentedPicker)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: printer.printState)
        .ignoresSafeArea(edges: .top)
        .onAppear { loadLayout() }
        .fullScreenCover(item: $fullscreenCam) { cam in CameraFullscreenView(cam: cam) }
        .onChange(of: printer.isOnline) { was, now in
            if now && !was { camLoaded = [:]; camReload += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paxxLayoutReset)) { note in
            if (note.object as? String) == printerID { loadLayout() }
        }
        // The second camera is found a moment after the first start (Moonraker
        // lists it): a layout still at its default switches to the two-camera
        // one. A layout of one's own is left alone.
        .onChange(of: (printer.webcamConfigured ? 1 : 0) + (printer.webcam2StreamURL != nil ? 2 : 0)) { _, _ in
            let ud = UserDefaults.standard
            guard ud.string(forKey: lKey("dashboard_tile_order")) == nil,
                  ud.string(forKey: lKey("tile_half_width")) == nil,
                  ud.string(forKey: lKey("tile_third_width")) == nil else { return }
            loadLayout()
        }
        // iPhone Duo folded or unfolded: the other saved layout.
        .onChange(of: duo.isOpen) { _, _ in isEditMode = false; loadLayout() }
        // Phone turned: landscape has a layout of its own (see lKey).
        .onChange(of: phoneLandscape) { _, _ in isEditMode = false; loadLayout() }
        // The side rail's buttons in landscape (PrintControlView).
        .onChange(of: isEditMode) { _, v in if printer.dashEditing != v { printer.dashEditing = v } }
        .onChange(of: printer.dashEditing) { _, v in
            if isEditMode != v { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { isEditMode = v } }
        }
        .onChange(of: printer.emergencyRequest) { _, _ in hapticNotification(.error); showEmergencyConfirm = true }
        .onDisappear { isEditMode = false }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscape = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { pageWidth = $0 }
        .toolbar {
            // Hide the emergency stop away from home (status via Live Activity,
            // LAN unreachable) — the command couldn't reach the printer anyway.
            if (printer.printState == "printing" || printer.printState == "paused") && !printer.isViaLiveActivity {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        hapticNotification(.error)
                        showEmergencyConfirm = true
                    } label: {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.red)
                    }
                }
            }
            if #available(iOS 26.0, *), DuoCoverInsets.coverSide == .trailing {
                // Closed iPhone Duo: the bar keeps an inset for the tab-bar
                // column, which left these buttons in the middle of the bar.
                // Drawn with their own glass and moved over to the right edge.
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 18) { barButtons }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .offset(x: duoBarShift)
                        // Measured on a background outside the offset, so the
                        // shift never feeds back into the measurement (that
                        // made the layout flip back and forth endlessly).
                        .background {
                            Color.clear
                                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { v in
                                    if abs(v - barButtonsMaxX) > 1 { barButtonsMaxX = v }
                                }
                                // The page-centred printer name keeps clear of it.
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                                    DuoBarMetrics.shared.setTrailingWidth(w, for: printer)
                                }
                        }
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItemGroup(placement: .topBarTrailing) { barButtons }
            }
        }
        .alert(lz(en: "Emergency Stop?", de: "Notfall Stop?", fr: "Arrêt d'urgence ?", es: "¿Parada de emergencia?", pt: "Parada de Emergência?", it: "Arresto di emergenza?", zh: "紧急停止？", tr: "Acil durdurma?", ru: "Аварийная остановка?", pl: "Zatrzymanie awaryjne?"), isPresented: $showEmergencyConfirm) {
            Button(lz(en: "Stop", de: "Stoppen", fr: "Arrêter", es: "Detener", pt: "Parar", it: "Ferma", zh: "停止", tr: "Durdur", ru: "Стоп", pl: "Zatrzymaj"), role: .destructive) { printer.emergencyStop() }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { Text(lz(en: "The printer will stop immediately.", de: "Der Drucker wird sofort gestoppt.", fr: "L'imprimante s'arrête immédiatement.", es: "La impresora se detendrá inmediatamente.", pt: "A impressora irá parar imediatamente.", it: "La stampante si fermerà immediatamente.", zh: "打印机将立即停止。", tr: "Yazıcı hemen duracak.", ru: "Принтер немедленно остановится.", pl: "Drukarka natychmiast się zatrzyma.")) }
        .alert(lz(en: "Pause Print?", de: "Druck pausieren?", fr: "Mettre en pause ?", es: "¿Pausar impresión?", pt: "Pausar impressão?", it: "Mettere in pausa la stampa?", zh: "暂停打印？", tr: "Baskı duraklatılsın mı?", ru: "Приостановить печать?", pl: "Wstrzymać druk?"), isPresented: $showPauseConfirm) {
            Button(lz(en: "Pause", de: "Pausieren", fr: "Pause", es: "Pausar", pt: "Pausar", it: "Pausa", zh: "暂停", tr: "Duraklat", ru: "Пауза", pl: "Pauza"), role: .destructive) { printer.sendCommand("pause") }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { Text(lz(en: "The print will be paused.", de: "Der Druck wird unterbrochen.", fr: "L'impression sera mise en pause.", es: "La impresión se pausará.", pt: "A impressão será pausada.", it: "La stampa verrà messa in pausa.", zh: "打印将被暂停。", tr: "Baskı duraklatılacak.", ru: "Печать будет приостановлена.", pl: "Druk zostanie wstrzymany.")) }
        .alert(lz(en: "Resume Print?", de: "Druck fortsetzen?", fr: "Reprendre ?", es: "¿Reanudar impresión?", pt: "Retomar impressão?", it: "Riprendere la stampa?", zh: "继续打印？", tr: "Baskıya devam edilsin mi?", ru: "Продолжить печать?", pl: "Wznowić druk?"), isPresented: $showResumeConfirm) {
            Button(lz(en: "Resume", de: "Fortsetzen", fr: "Reprendre", es: "Reanudar", pt: "Retomar", it: "Riprendi", zh: "继续", tr: "Devam et", ru: "Продолжить", pl: "Wznów")) { printer.sendCommand("resume") }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { Text(lz(en: "The print will be resumed.", de: "Der Druck wird fortgesetzt.", fr: "L'impression reprendra.", es: "La impresión se reanudará.", pt: "A impressão será retomada.", it: "La stampa verrà ripresa.", zh: "打印将继续。", tr: "Baskıya devam edilecek.", ru: "Печать будет продолжена.", pl: "Druk zostanie wznowiony.")) }
        .alert(lz(en: "Stop Print?", de: "Druck abbrechen?", fr: "Arrêter l'impression ?", es: "¿Detener impresión?", pt: "Cancelar impressão?", it: "Interrompere la stampa?", zh: "停止打印？", tr: "Baskı durdurulsun mu?", ru: "Остановить печать?", pl: "Zatrzymać druk?"), isPresented: $showCancelConfirm) {
            Button(lz(en: "Stop", de: "Abbrechen", fr: "Arrêter", es: "Detener", pt: "Parar", it: "Ferma", zh: "停止", tr: "Durdur", ru: "Стоп", pl: "Zatrzymaj"), role: .destructive) { printer.sendCommand("cancel") }
            Button(lz(en: "Cancel", de: "Zurück", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { Text(lz(en: "The current print will be cancelled.", de: "Der aktuelle Druck wird abgebrochen.", fr: "L'impression en cours sera annulée.", es: "La impresión actual será cancelada.", pt: "A impressão atual será cancelada.", it: "La stampa corrente verrà annullata.", zh: "当前打印将被取消。", tr: "Mevcut baskı iptal edilecek.", ru: "Текущая печать будет отменена.", pl: "Bieżący druk zostanie anulowany.")) }
        .alert(lz(en: "Bed Temperature", de: "Bett Temperatur", fr: "Température du plateau", es: "Temperatura de la cama", pt: "Temperatura da Mesa", it: "Temperatura del Piano", zh: "热床温度", tr: "Tabla Sıcaklığı", ru: "Температура стола", pl: "Temperatura stołu"), isPresented: $showBedTempInput) {
            TextField(lz(en: "Target temp (°C)", de: "Zieltemperatur (°C)", fr: "Température cible (°C)", es: "Temperatura objetivo (°C)", pt: "Temperatura alvo (°C)", it: "Temperatura obiettivo (°C)", zh: "目标温度 (°C)", tr: "Hedef sıcaklık (°C)", ru: "Целевая температура (°C)", pl: "Temperatura docelowa (°C)"), text: $bedTempInput).keyboardType(.numberPad)
            Button(lz(en: "Set", de: "Setzen", fr: "Définir", es: "Establecer", pt: "Definir", it: "Imposta", zh: "设置", tr: "Ayarla", ru: "Задать", pl: "Ustaw")) { if let t = Double(bedTempInput) { printer.setBedTemp(target: t) } }
            Button(lz(en: "Off", de: "Aus", fr: "Éteindre", es: "Apagar", pt: "Desligar", it: "Spegni", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył.")) { printer.setBedTemp(target: 0) }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { Text(lz(en: "Current: \(Int(printer.bedTemp))°C", de: "Aktuell: \(Int(printer.bedTemp))°C", fr: "Actuel : \(Int(printer.bedTemp))°C", es: "Actual: \(Int(printer.bedTemp))°C", pt: "Atual: \(Int(printer.bedTemp))°C", it: "Attuale: \(Int(printer.bedTemp))°C", zh: "当前：\(Int(printer.bedTemp))°C", tr: "Mevcut: \(Int(printer.bedTemp))°C", ru: "Сейчас: \(Int(printer.bedTemp))°C", pl: "Obecnie: \(Int(printer.bedTemp))°C")) }
        .sheet(isPresented: $showSpoollinkSheet) { SpoollinkSheet(printer: printer) }
        .sheet(isPresented: $showFanSheet) {
            FanSliderSheet(title: fanSheetTitle, currentValue: fanSheetValue) { v in
                fanSheetSetter?(v)
            }
        }
        .alert(lz(en: "GCode Error", de: "GCode Fehler", fr: "Erreur GCode", es: "Error GCode", pt: "Erro de GCode", it: "Errore GCode", zh: "G代码错误", tr: "GCode Hatası", ru: "Ошибка G-code", pl: "Błąd G-code"), isPresented: Binding(
            get: { printer.lastGCodeError != nil },
            set: { if !$0 { printer.lastGCodeError = nil } }
        )) {
            Button(lz(en: "OK", de: "OK", fr: "OK", es: "OK", pt: "OK", it: "OK", zh: "好", tr: "Tamam", ru: "OK", pl: "OK"), role: .cancel) { printer.lastGCodeError = nil }
        } message: {
            Text(printer.lastGCodeError ?? "")
        }
    }

    @ViewBuilder
    func emptySlotDropZone(slotID: String, anchorID: String) -> some View {
        let isTargetedHere = slotDropTargetID == slotID
        ZStack {
            // Filled background so the entire area is a valid drop target
            RoundedRectangle(cornerRadius: 20)
                .fill(isEditMode && isTargetedHere ? Color.accentColor.opacity(0.12) : Color.clear)
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(
                    isEditMode
                        ? (isTargetedHere ? Color.accentColor.opacity(0.9) : Color.blue.opacity(0.3))
                        : Color.clear,
                    style: isTargetedHere
                        ? StrokeStyle(lineWidth: 2.5)
                        : StrokeStyle(lineWidth: 2.5, dash: [8, 5])
                )
            if isEditMode && isTargetedHere {
                Image(systemName: "plus")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Color.accentColor.opacity(0.85))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .frame(maxWidth: .infinity, minHeight: 100)
        .dropDestination(for: String.self) { droppedIDs, _ in
            guard let droppedID = droppedIDs.first else { return false }
            slotDropTargetID = nil
            if droppedID == anchorID {
                insertSpacerBefore(id: droppedID)
            } else {
                moveToEmptySlot(tileID: droppedID, afterID: anchorID)
            }
            return true
        } isTargeted: { isTargeted in
            guard isEditMode else { return }
            slotDropTargetID = isTargeted ? slotID : (slotDropTargetID == slotID ? nil : slotDropTargetID)
        }
    }

    @ViewBuilder
    func tileView(for item: DashboardItem) -> some View {
        let locked = printer.inputLocked && !isEditMode
        if item.isSpacerItem {
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 80)
        } else if let gid = item.customGroupID {
            customGroupTile(groupID: gid).disabled(locked).opacity(locked ? 0.6 : 1)
        } else if let tile = item.asStaticTile {
            if tile == .screen {
                // Keeps mirroring the real display, just takes no touches.
                mediaCell(tile, staticTileView(for: tile)).allowsHitTesting(!locked)
            } else if tile == .webcam || tile == .webcam2 {
                mediaCell(tile, staticTileView(for: tile))
            } else if Self.lockableTiles.contains(tile) {
                staticTileView(for: tile).disabled(locked).opacity(locked ? 0.6 : 1)
            } else {
                staticTileView(for: tile)
            }
        }
    }

    /// Webcam / printer screen keep their picture's aspect ratio. Next to a
    /// taller tile they sit centred on a card of the row's height, so the
    /// row's edges stay in line instead of the picture ending half way.
    @ViewBuilder
    private func mediaCell<V: View>(_ tile: DashboardTile, _ view: V) -> some View {
        let present: Bool = {
            switch tile {
            case .screen: return printer.printerType != .singleNozzle
            case .webcam2: return printer.webcam2StreamURL != nil
            default: return true
            }
        }()
        if present {
            view
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(.thinMaterial)
                        RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
                        RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    }
                }
        } else {
            view
        }
    }

    /// Tiles with controls that reach the printer (pause/stop, speed & flow,
    /// head attach, temperatures, M600, filament, cleaning, calibration …).
    /// Webcams, statistics and spool info stay usable while locked.
    private static let lockableTiles: Set<DashboardTile> = [.status, .zOffset, .extruder, .bed, .chamber, .preheat, .filament, .cleaning, .calibration, .speed, .smartPlug]

    func deleteSpacerItem(_ item: DashboardItem) {
        var items = allTileItems
        items.removeAll { $0.rawID == item.rawID }
        applyTileOrder(items)
    }

    func insertSpacerBefore(id: String) {
        var items = allTileItems
        guard let idx = items.firstIndex(where: { $0.rawID == id }) else { return }
        let ws = tileWidthState(items[idx])
        items.insert(.spacer(widthState: ws), at: idx)
        applyTileOrder(items)
    }

    func moveToEmptySlot(tileID: String, afterID: String) {
        reorderItem(withID: tileID, after: afterID)
    }

    func replaceSpacer(_ spacer: DashboardItem, withTileID tileID: String) {
        var items = allTileItems
        guard let spacerIdx = items.firstIndex(where: { $0.rawID == spacer.rawID }),
              let tileIdx   = items.firstIndex(where: { $0.rawID == tileID }) else { return }
        let tile = items.remove(at: tileIdx)
        let insertAt = items.firstIndex(where: { $0.rawID == spacer.rawID }) ?? spacerIdx
        items.insert(tile, at: insertAt)
        items.removeAll { $0.rawID == spacer.rawID }
        applyTileOrder(items)
    }

    // Small, size-stable chip shown under the finger while dragging. Using the
    // live tile here let flexible-height tiles (maxHeight: .infinity) blow up
    // mid-drag and made the layout look like it was jumping.
    @ViewBuilder
    private func dragPreview(for item: DashboardItem) -> some View {
        let tile = item.asStaticTile
        HStack(spacing: 8) {
            Image(systemName: tile?.icon ?? "square.grid.2x2.fill")
                .font(.system(size: 15, weight: .semibold))
            Text(tile?.label ?? settings.displayTitle(for: item.customGroupID ?? ""))
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundColor(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.thinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
    }

    @ViewBuilder
    func editableTile(for item: DashboardItem) -> some View {
        if item.isSpacerItem {
            let isTargeted = dropTargetID == item.rawID
            ZStack {
                RoundedRectangle(cornerRadius: 20)
                    .fill(isTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(
                        isTargeted ? Color.accentColor.opacity(0.9) : Color.blue.opacity(0.3),
                        style: isTargeted
                            ? StrokeStyle(lineWidth: 2.5)
                            : StrokeStyle(lineWidth: 2.5, dash: [8, 5])
                    )
                if isTargeted {
                    Image(systemName: "plus")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
            .frame(maxWidth: .infinity, minHeight: 80)
            .scaleEffect(isTargeted ? 0.87 : 1.0)
            .modifier(WobbleModifier(active: isEditMode, seed: item.rawID.hashValue))
            .dropDestination(for: String.self) { droppedIDs, _ in
                guard let droppedID = droppedIDs.first,
                      !droppedID.hasPrefix("__sp_") else { return false }
                dropTargetID = nil
                replaceSpacer(item, withTileID: droppedID)
                return true
            } isTargeted: { isTargeted in
                dropTargetID = isTargeted ? item.rawID : (dropTargetID == item.rawID ? nil : dropTargetID)
            }
        } else {
        let isHidden = dashHiddenSet.contains(item.rawID)
        let ews = effectiveWidthState(for: item)
        let isHalf  = ews == 1
        let isThird = ews == 2
        ZStack {
            // Tile content — no interaction
            tileView(for: item)
                .opacity(isHidden ? 0.35 : 1.0)
                .allowsHitTesting(false)

            // Non-interactive dim overlay (visual only)
            if isHidden {
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color.black.opacity(0.38))
                    .allowsHitTesting(false)
            }

            // Full-cover hit substrate — gives .draggable() a surface to receive the
            // long-press from anywhere on the tile; no-op tap so it doesn't steal actions
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {}

            // Resize handle — shown only when context allows at least half-width
            if maxWidthState(for: item) > 0 {
            VStack(spacing: 0) {
                Spacer()
                HStack(spacing: 0) {
                    Spacer()
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(
                            isThird ? Color.orange.opacity(0.85) :
                            isHalf  ? Color.blue.opacity(0.8) :
                                      Color.black.opacity(0.55)
                        ))
                        .contentShape(Rectangle())
                        .padding(6)
                        .onTapGesture {
                            haptic(.light)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { cycleWidth(item) }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 8, coordinateSpace: .local)
                                .onEnded { value in
                                    let cur = tileWidthState(item)
                                    let maxState = maxWidthState(for: item)
                                    if value.translation.width < -20 && cur < maxState {
                                        haptic(.light)
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { setTileWidth(item, state: cur + 1) }
                                    } else if value.translation.width > 20 && cur > 0 {
                                        haptic(.light)
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { setTileWidth(item, state: cur - 1) }
                                    }
                                }
                        )
                }
            }
            } // end resize handle

            // Rotate button (bottom-left) — camera tiles on single-nozzle
            // printers only (the U1's WebRTC player with its native controls
            // doesn't rotate cleanly): turns the image in 90° steps, stored on
            // the printer via Moonraker (app-local fallback).
            if printer.printerType == .singleNozzle,
               item.rawID == DashboardTile.webcam.rawValue || item.rawID == DashboardTile.webcam2.rawValue {
            VStack(spacing: 0) {
                Spacer()
                HStack(spacing: 0) {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.purple.opacity(0.8)))
                        .contentShape(Rectangle())
                        .padding(6)
                        .onTapGesture {
                            haptic(.light)
                            withAnimation(.easeInOut(duration: 0.2)) {
                                printer.rotateCamera(item.rawID == DashboardTile.webcam2.rawValue ? 2 : 1)
                            }
                        }
                    Spacer()
                }
            }
            } // end rotate button
        }
        // Eye button as overlay so its Spacer-free VStack doesn't block draggable's long-press
        .overlay(alignment: .top) {
            Button {
                haptic(.light)
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    toggleHiddenTile(item)
                }
            } label: {
                Image(systemName: isHidden ? "eye.slash.fill" : "eye.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(isHidden ? Color.red.opacity(0.7) : Color.black.opacity(0.5)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .modifier(WobbleModifier(active: isEditMode, seed: item.rawID.hashValue))
        .scaleEffect(dropTargetID == item.rawID ? 0.87 : 1.0)
        .overlay {
            if dropTargetID == item.rawID {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2.5)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: dropTargetID)
        // Compact, fixed-size drag preview — rendering the live tile made
        // flexible-height tiles balloon while being dragged.
        .draggable(item.rawID) { dragPreview(for: item) }
        // Insert (don't swap): the dropped tile takes this tile's place and this
        // tile — plus everything after it — slides down.
        .dropDestination(for: String.self) { droppedIDs, _ in
            guard let droppedID = droppedIDs.first, droppedID != item.rawID else { return false }
            dropTargetID = nil
            insertTile(withID: droppedID, at: item.rawID)
            return true
        } isTargeted: { isTargeted in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
                dropTargetID = isTargeted ? item.rawID : (dropTargetID == item.rawID ? nil : dropTargetID)
            }
        }
        } // end else (non-spacer tile)
    }

    @ViewBuilder
    func customGroupTile(groupID: String) -> some View {
        let visibleCmds = settings.customCommands.filter { cmd in
            cmd.groupID == groupID && (
                cmd.printerTarget == .both
                || (cmd.printerTarget == .singleNozzle && printer.printerType == .singleNozzle)
                || (cmd.printerTarget == .u1 && printer.printerType == .snapmakerU1)
            )
        }
        if !visibleCmds.isEmpty {
            glassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(settings.displayTitle(for: groupID))
                        .font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(visibleCmds) { cmd in
                            MacroButtonView(cmd: cmd, printer: printer)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    func spoolCircle(slot: FilamentSlot) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(slot.detected
                          ? LinearGradient(colors: [slot.color, slot.color.opacity(0.55)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [Color(white: 0.22), Color(white: 0.15)],
                                           startPoint: .top, endPoint: .bottom))
                    .frame(width: 42, height: 42)
                    .shadow(color: slot.detected ? slot.color.opacity(0.5) : .clear, radius: 8, x: 0, y: 3)
                Circle()
                    .strokeBorder(slot.detected ? Color.white.opacity(0.3) : Color.white.opacity(0.08), lineWidth: 1.5)
                    .frame(width: 42, height: 42)
                if slot.detected {
                    Circle().fill(Color.white.opacity(0.18)).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.25))
                }
            }
            Text(slot.detected ? slot.material : "–")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(slot.detected ? .primary : .secondary.opacity(0.35))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text("S\(slot.id + 1)")
                .font(.system(size: 9))
                .foregroundColor(.secondary.opacity(0.45))
        }
    }

    // Status tile, split into small typed pieces so the type-checker stays fast.
    @ViewBuilder
    private func statusTile() -> some View {
        glassCard {
            VStack(spacing: 10) {
                statusHeaderRow
                if !printer.filename.isEmpty {
                    HStack {
                        Image(systemName: "doc.fill").font(.caption2).foregroundColor(.secondary)
                        Text(printer.filename).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        Spacer()
                    }
                }
                // Spare row height below the progress, so the buttons sit at
                // the bottom like in the neighbouring tile.
                statusProgressBlock.frame(maxHeight: .infinity, alignment: .top)
                if printer.extruderTempHistories[0].count >= 4 {
                    TempSparklineView(
                        extruderHistories: printer.extruderTempHistories,
                        bedHistory: printer.bedTempHistory,
                        extruderColors: printer.filamentSlots.map { $0.color == .gray ? .orange : $0.color }
                    )
                    .frame(height: 26)
                    .padding(.vertical, 2)
                }
                if printer.printTimeElapsed > 0 { statusTimeRow }
                statusControlButtons
                // Speed & Flow and the motor/MCU values are tiles of their own.
            }
        }
    }

    @ViewBuilder private var statusHeaderRow: some View {
        statusHeaderMain
        // Why it stopped, in the printer's words — a tangle or spaghetti is not
        // just "paused".
        if let f = activeFault {
            Label(f.title, systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold)).foregroundColor(.red)
                .lineLimit(2).minimumScaleFactor(0.8)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder private var statusHeaderMain: some View {
        HStack {
            HStack(spacing: 6) {
                Circle().fill(stateColor).frame(width: 10, height: 10)
                    .shadow(color: stateColor.opacity(0.8), radius: 4)
                Text(stateLabel).font(.subheadline).bold().foregroundColor(stateColor)
            }
            Spacer()
            if printer.isOnline && !printer.isViaLiveActivity {
                Text("LIVE").font(.system(size: 10, weight: .bold)).foregroundColor(.green)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.green.opacity(0.15)).cornerRadius(5)
            } else if !printer.isOnline {
                HStack(spacing: 3) {
                    Image(systemName: "wifi.slash").font(.system(size: 9))
                    Text(printer.offlineSinceLabel).font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(.red)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.red.opacity(0.12)).cornerRadius(5)
            }
        }
    }

    @ViewBuilder private var statusProgressBlock: some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                // What the printer is busy with (U1) — fills the long "0 %"
                // while it heats, checks the plate, feeds filament …
                if let busy = printer.machineActivity, activeFault == nil {
                    ProgressView().controlSize(.mini)
                    Text(busy + " …").font(.caption2.weight(.semibold)).foregroundColor(.accentColor)
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Text(lz(en: "Progress", de: "Fortschritt", fr: "Progression", es: "Progreso", pt: "Progresso", it: "Avanzamento", zh: "进度", tr: "İlerleme", ru: "Прогресс", pl: "Postęp")).font(.caption2).foregroundColor(.secondary)
                }
                Spacer()
                Text("\(Int(printer.progress * 100))%").font(.caption2).bold()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color(.systemGray5)).frame(height: 6)
                    RoundedRectangle(cornerRadius: 4).fill(stateColor)
                        .frame(width: geo.size.width * min(max(printer.progress, 0), 1), height: 6)
                        .animation(.linear(duration: 1.5), value: printer.progress)
                }
            }
            .frame(height: 6)
        }
    }

    @ViewBuilder private var statusTimeRow: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock").font(.caption2).foregroundColor(.secondary)
            Text(printer.formatTime(printer.printTimeElapsed)).font(.caption2).foregroundColor(.secondary)
            Spacer()
            if printer.printTimeRemaining > 0 {
                Image(systemName: "timer").font(.caption2).foregroundColor(.secondary)
                Text("~\(printer.formatTime(printer.printTimeRemaining))").font(.caption2).foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private var statusControlButtons: some View {
        // Away from home the status comes from the Live Activity push (LAN
        // unreachable) — commands can't reach the printer, so grey the buttons
        // out instead of pretending they work.
        let canControl = !printer.isViaLiveActivity
        HStack(spacing: 8) {
            compactControlButton(label: lz(en: "Pause", de: "Pause", fr: "Pause", es: "Pausa", pt: "Pausar", it: "Pausa", zh: "暂停", tr: "Duraklat", ru: "Пауза", pl: "Pauza"), icon: "pause.fill",
                color: (canControl && printer.printState == "printing") ? .orange : Color.orange.opacity(0.25),
                active: canControl && printer.printState == "printing") {
                if canControl && printer.printState == "printing" { showPauseConfirm = true }
            }
            .disabled(!canControl)
            compactControlButton(label: lz(en: "Resume", de: "Weiter", fr: "Reprendre", es: "Reanudar", pt: "Retomar", it: "Riprendi", zh: "继续", tr: "Devam et", ru: "Продолжить", pl: "Wznów"), icon: "play.fill",
                color: (canControl && printer.printState == "paused") ? .green : Color.green.opacity(0.25),
                active: canControl && printer.printState == "paused") {
                if canControl && printer.printState == "paused" { showResumeConfirm = true }
            }
            .disabled(!canControl)
            compactControlButton(label: lz(en: "Stop", de: "Stopp", fr: "Arrêter", es: "Detener", pt: "Parar", it: "Ferma", zh: "停止", tr: "Durdur", ru: "Стоп", pl: "Zatrzymaj"), icon: "stop.fill",
                color: (canControl && (printer.printState == "printing" || printer.printState == "paused")) ? .red : Color.red.opacity(0.25),
                active: canControl && (printer.printState == "printing" || printer.printState == "paused")) {
                if canControl && (printer.printState == "printing" || printer.printState == "paused") { showCancelConfirm = true }
            }
            .disabled(!canControl)
        }
    }

    private var hardwareValues: [(label: String, value: String, icon: String, color: Color)] {
        if printer.printerType == .singleNozzle {
            return [("MCU", printer.mcuTemp.map { "\(Int($0))°C" } ?? "–", "cpu", .orange),
                    ("Pi", printer.piTemp.map { "\(Int($0))°C" } ?? "–", "thermometer.medium", .red)]
        }
        return [("Stepper X", printer.motorTempX.map { "\(Int($0))°C" } ?? "–", "thermometer", .orange),
                ("Stepper Y", printer.motorTempY.map { "\(Int($0))°C" } ?? "–", "thermometer", .orange),
                (lz(en: "Current", de: "Strom", fr: "Courant", es: "Corriente", pt: "Atual", it: "Attuale", zh: "当前", tr: "Mevcut", ru: "Текущая", pl: "Bieżąca"),
                 String(format: "%.1fA", printer.currentDraw), "bolt.fill", .yellow)]
    }

    /// Full width: the values side by side. Narrower: one row per value
    /// (icon, name, value) — three columns of ~50 pt were cramped, and the
    /// rows spread over the height a taller neighbour gives the tile.
    @ViewBuilder private var statusHardwareInfo: some View {
        let vals = hardwareValues
        Group {
            if effectiveWidthState(for: .tile(.hardware)) == 0 {
                HStack(spacing: 0) {
                    ForEach(Array(vals.enumerated()), id: \.offset) { i, v in
                        if i > 0 { Divider().frame(height: 28) }
                        hardwareInfoItem(label: v.label, value: v.value, icon: v.icon, color: v.color)
                            .frame(maxHeight: .infinity)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(vals.enumerated()), id: \.offset) { i, v in
                        if i > 0 { Divider().padding(.horizontal, 10) }
                        HStack(spacing: 6) {
                            Image(systemName: v.icon).font(.system(size: 11)).foregroundColor(v.color)
                                .frame(width: 16)
                            Text(v.label).font(.system(size: 12)).foregroundColor(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Spacer(minLength: 4)
                            Text(v.value).font(.system(size: 14, weight: .bold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .background(Color.secondary.opacity(0.07)).cornerRadius(10)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// The camera tile has the app's own controls (tap = pause, swipe =
    /// scroll); full screen with WebKit's player is behind this button.
    private func cameraFullscreenButton(_ url: URL, rotation: Int) -> some View {
        Button { haptic(.light); fullscreenCam = FullscreenCam(url: url, rotation: rotation) } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                .padding(8).background(Circle().fill(Color.black.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .padding(8)
        .accessibilityLabel(lz(en: "Full screen", de: "Vollbild", fr: "Plein écran", es: "Pantalla completa", pt: "Tela cheia", it: "Schermo intero", zh: "全屏", tr: "Tam ekran", ru: "Во весь экран", pl: "Pełny ekran"))
    }

    /// Behind a camera stream: dark, with what is going on — instead of a
    /// white page while the picture loads or the printer is not reachable.
    private func cameraPlaceholder(loaded: Bool) -> some View {
        ZStack {
            Color(white: 0.09)
            // Loaded: only the dark ground (no text beside the picture).
            VStack(spacing: 8) {
                if loaded && printer.isOnline {
                    EmptyView()
                } else if printer.isOnline {
                    ProgressView().tint(.white.opacity(0.7))
                    Text(lz(en: "Connecting camera…", de: "Kamera wird verbunden…", fr: "Connexion de la caméra…", es: "Conectando la cámara…", pt: "Conectando a câmera…", it: "Connessione alla fotocamera…", zh: "正在连接摄像头…", tr: "Kamera bağlanıyor…", ru: "Подключение камеры…", pl: "Łączenie z kamerą…"))
                } else {
                    Image(systemName: "video.slash").font(.title2)
                    Text(lz(en: "Camera not reachable", de: "Kamera nicht erreichbar", fr: "Caméra injoignable", es: "Cámara no disponible", pt: "Câmera indisponível", it: "Fotocamera non raggiungibile", zh: "无法连接摄像头", tr: "Kameraya ulaşılamıyor", ru: "Камера недоступна", pl: "Kamera nieosiągalna"))
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    /// Tabletop (Duo half open, lying like a laptop): the camera fills the
    /// upright half; a second camera is one tap away (both keep streaming, so
    /// switching is instant). While printing, a glass strip over the picture
    /// shows how far it is and when it will be done — readable from across
    /// the room, nothing to touch.
    /// `fill`: the picture covers that whole size (scaled up, edges cut off)
    /// — standing on the outer display; `inset` keeps the buttons and the
    /// progress strip clear of the camera cut-out then.
    @ViewBuilder private func tabletopMonitor(height h: CGFloat, fill: CGSize? = nil, inset: EdgeInsets = EdgeInsets()) -> some View {
        let sources: [DashboardTile] = [.webcam] + tabletopExtras
        let cam = min(tabletopCam, sources.count - 1)
        let picture = ZStack {
            // All stay alive (streams keep running): switching is instant.
            ForEach(Array(sources.enumerated()), id: \.offset) { i, t in
                staticTileView(for: t)
                    .opacity(cam == i ? 1 : 0)
                    .allowsHitTesting(cam == i)
            }
        }
        Group {
            if let fill {
                let fitH = min(fill.height, fill.width * 9 / 16)
                let fitW = fitH * 16 / 9
                picture
                    .frame(width: fitW, height: fitH)
                    .scaleEffect(max(fill.width / fitW, fill.height / fitH) * 1.02)
                    .frame(width: fill.width, height: fill.height)
                    .clipped()
            } else {
                picture.frame(maxWidth: h * 16 / 9, maxHeight: h)
            }
        }
        .overlay(alignment: .topTrailing) {
          HStack(spacing: 8) {
            // The title bar is gone in this pose: emergency stop (while
            // printing) and the input lock sit on the picture instead.
            if (printer.printState == "printing" || printer.printState == "paused") && !printer.isViaLiveActivity {
                tabletopRoundButton("exclamationmark.octagon.fill", tint: .red,
                                    label: lz(en: "Emergency stop", de: "Not-Aus", fr: "Arrêt d'urgence", es: "Parada de emergencia", pt: "Parada de emergência", it: "Arresto di emergenza", zh: "紧急停止", tr: "Acil durdurma", ru: "Аварийная остановка", pl: "Zatrzymanie awaryjne")) {
                    printer.emergencyRequest += 1
                }
            }
            tabletopRoundButton(printer.inputLocked ? "lock.fill" : "lock.open", tint: printer.inputLocked ? .orange : .white,
                                label: printer.inputLocked
                                    ? lz(en: "Unlock input", de: "Eingabe entsperren", fr: "Déverrouiller la saisie", es: "Desbloquear entrada", pt: "Desbloquear entrada", it: "Sblocca input", zh: "解锁输入", tr: "Girişin kilidini aç", ru: "Разблокировать ввод", pl: "Odblokuj wprowadzanie")
                                    : lz(en: "Lock input", de: "Eingabe sperren", fr: "Verrouiller la saisie", es: "Bloquear entrada", pt: "Bloquear entrada", it: "Blocca input", zh: "锁定输入", tr: "Girişi kilitle", ru: "Заблокировать ввод", pl: "Zablokuj wprowadzanie")) {
                haptic(printer.inputLocked ? .light : .medium)
                withAnimation(.easeInOut(duration: 0.2)) { printer.inputLocked.toggle() }
            }
            if sources.count > 1 {
                HStack(spacing: 2) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { i, t in
                        Button {
                            haptic(.light)
                            withAnimation(.easeInOut(duration: 0.2)) { tabletopCam = i }
                        } label: {
                            Image(systemName: t == .screen ? "display" : "web.camera").font(.system(size: 12, weight: .semibold))
                                .overlay(alignment: .bottomTrailing) {
                                    if t != .screen {
                                        Text("\(t == .webcam2 ? 2 : 1)").font(.system(size: 8, weight: .bold)).offset(x: 6, y: 4)
                                    }
                                }
                                .frame(width: 38, height: 28)
                                .foregroundStyle(cam == i ? Color.black : Color.white)
                                .background(Capsule().fill(cam == i ? Color.white : Color.clear))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t == .screen
                            ? lz(en: "Printer screen", de: "Druckerdisplay", fr: "Écran de l'imprimante", es: "Pantalla de la impresora", pt: "Tela da impressora", it: "Schermo della stampante", zh: "打印机屏幕", tr: "Yazıcı ekranı", ru: "Экран принтера", pl: "Ekran drukarki")
                            : lz(en: "Camera \(t == .webcam2 ? 2 : 1)", de: "Kamera \(t == .webcam2 ? 2 : 1)", fr: "Caméra \(t == .webcam2 ? 2 : 1)", es: "Cámara \(t == .webcam2 ? 2 : 1)", pt: "Câmera \(t == .webcam2 ? 2 : 1)", it: "Camera \(t == .webcam2 ? 2 : 1)", zh: "摄像头 \(t == .webcam2 ? 2 : 1)", tr: "Kamera \(t == .webcam2 ? 2 : 1)", ru: "Камера \(t == .webcam2 ? 2 : 1)", pl: "Kamera \(t == .webcam2 ? 2 : 1)"))
                    }
                }
                .padding(3)
                .background(Capsule().fill(.black.opacity(0.45)))
            }
          }
          .padding(10)
          .padding(.top, inset.top).padding(.trailing, inset.trailing)
        }
        .overlay(alignment: .bottom) {
            if printer.printState == "printing" || printer.printState == "paused" {
                tabletopProgressStrip.padding(10)
                    .padding(.bottom, inset.bottom)
                    .padding(.leading, inset.leading).padding(.trailing, inset.trailing)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func tabletopRoundButton(_ icon: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(Circle().fill(.black.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Progress over the tabletop camera: per cent, time left, clock time when done.
    private var tabletopProgressStrip: some View {
        let paused = printer.printState == "paused"
        let pct = Int((min(max(printer.progress, 0), 1) * 100).rounded())
        let left = printer.printTimeRemaining
        let done = Date().addingTimeInterval(TimeInterval(left)).formatted(date: .omitted, time: .shortened)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: paused ? "pause.circle.fill" : "printer.fill")
                    .foregroundStyle(paused ? Color.orange : Color.white)
                Text("\(pct) %").font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
                if left > 0 {
                    // "19 min" / "1 h 12 min" — "19:00" read like the clock time beside it.
                    Label(left >= 3600 ? "\(left / 3600) h \(left % 3600 / 60) min" : "\(max(1, left / 60)) min", systemImage: "hourglass")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer(minLength: 6)
                    Label(lz(en: "done \(done)", de: "fertig \(done)", fr: "fin \(done)", es: "listo \(done)", pt: "pronto \(done)", it: "pronto \(done)", zh: "\(done) 完成", tr: "bitiş \(done)", ru: "готово в \(done)", pl: "gotowe \(done)"),
                          systemImage: "flag.checkered")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Spacer(minLength: 0)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.25))
                    .overlay(alignment: .leading) {
                        Capsule().fill(paused ? Color.orange : Color.green)
                            .frame(width: g.size.width * min(max(printer.progress, 0), 1))
                    }
            }
            .frame(height: 4)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.35)))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        .animation(.linear(duration: 1), value: printer.progress)
    }

    @ViewBuilder
    func staticTileView(for tile: DashboardTile) -> some View {
        switch tile {
        case .webcam:
            if printer.isDemoMode {
                // A 16:9 frame the picture fills — the image itself sized
                // the tile before and spilled over its neighbours.
                Color.black
                    .aspectRatio(16/9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay { Image("DemoStream").resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            } else if printer.printerType == .singleNozzle,
               let streamURL = printer.webcamStreamURL ?? URL(string: "\(printer.baseURL)/webcam/?action=stream") {
                MJPEGStreamView(streamURL: streamURL,
                                rotation: printer.webcamRotation + printer.webcamUserRotation,
                                mirrorH: printer.webcamMirrorH,
                                mirrorV: printer.webcamMirrorV)
                    .aspectRatio(16/9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            } else if let webrtcURL = URL(string: "\(printer.baseURL)/webcam/webrtc") {
                WebView(url: webrtcURL,
                        videoRotation: printer.webcamRotation + printer.webcamUserRotation,
                        transparent: true, onLoad: { camLoaded[0] = $0 }, reloadToken: camReload, appControls: true, toggleToken: camToggle[0] ?? 0)
                    .background(cameraPlaceholder(loaded: camLoaded[0] ?? false))
                    .contentShape(Rectangle())
                    .onTapGesture { camToggle[0, default: 0] += 1 }
                    .overlay(alignment: .topLeading) { cameraFullscreenButton(webrtcURL, rotation: printer.webcamRotation + printer.webcamUserRotation) }
                    .aspectRatio(16/9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }

        case .webcam2:
            if let streamURL = printer.webcam2StreamURL {
                if streamURL.absoluteString.contains("webrtc") {
                    WebView(url: streamURL,
                            videoRotation: printer.webcam2Rotation + printer.webcam2UserRotation,
                            transparent: true, onLoad: { camLoaded[1] = $0 }, reloadToken: camReload, appControls: true, toggleToken: camToggle[1] ?? 0)
                        .background(cameraPlaceholder(loaded: camLoaded[1] ?? false))
                        .contentShape(Rectangle())
                        .onTapGesture { camToggle[1, default: 0] += 1 }
                        .overlay(alignment: .topLeading) { cameraFullscreenButton(streamURL, rotation: printer.webcam2Rotation + printer.webcam2UserRotation) }
                        .aspectRatio(16/9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                } else {
                    MJPEGStreamView(streamURL: streamURL,
                                    rotation: printer.webcam2Rotation + printer.webcam2UserRotation,
                                    mirrorH: printer.webcam2MirrorH,
                                    mirrorV: printer.webcam2MirrorV)
                        .aspectRatio(16/9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                }
            }

        case .status:
            statusTile()

        case .zOffset:
            if printer.printerType == .singleNozzle {
                glassCard { ZOffsetTile(printer: printer) }
            } else {
                EmptyView()
            }

        case .screen:
            if printer.printerType == .singleNozzle {
                EmptyView()
            } else {
                ZStack {
                    Color.black
                    if printer.isDemoMode {
                        Image("DemoScreen")
                            .resizable()
                            .scaledToFill()
                    } else if let screenURL = URL(string: "\(printer.baseURL)/screen/") {
                        WebView(url: screenURL, fitWidth: true, transparent: true, reloadToken: camReload)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    // Not reachable: say so, as the camera tile does (it was
                    // just a black box).
                    if !printer.isDemoMode && !printer.isOnline {
                        VStack(spacing: 8) {
                            Image(systemName: "display.trianglebadge.exclamationmark").font(.title2)
                            Text(lz(en: "Printer screen not reachable", de: "Druckerbildschirm nicht erreichbar", fr: "Écran de l’imprimante injoignable", es: "Pantalla de la impresora no disponible", pt: "Tela da impressora indisponível", it: "Schermo della stampante non raggiungibile", zh: "无法连接打印机屏幕", tr: "Yazıcı ekranına ulaşılamıyor", ru: "Экран принтера недоступен", pl: "Ekran drukarki nieosiągalny"))
                                .multilineTextAlignment(.center)
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(white: 0.09))
                    }
                }
                .aspectRatio(5/3, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            }

        case .extruder:
            if printer.printerType == .singleNozzle {
                // Brings its own header (matching the Heizbett tile's metrics).
                glassCard { SingleNozzleCombinedCard(printer: printer) }
            } else {
            glassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Extruder").font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary).textCase(.uppercase).tracking(1)

                    if printer.extruderCount == 1 {
                        ExtruderCard(
                            index: 0,
                            temp: printer.extruderTemps[safe: 0] ?? 0,
                            target: printer.extruderTargets[safe: 0] ?? 0,
                            slot: printer.filamentSlots[safe: 0] ?? FilamentSlot(id: 0, color: .gray, colorHex: "888888", material: "–", detected: false),
                            nozzle: printer.nozzleDiameters[safe: 0] ?? 0.4,
                            nozzleLoaded: printer.nozzleDiametersLoaded[safe: 0] ?? false,
                            switchCount: printer.switchCounts[safe: 0] ?? 0,
                            isActive: printer.activeExtruderIndex == 0,
                            isPrinting: printer.printState == "printing",
                            showAttachButton: false,
                            onAttach: { printer.attachExtruder(0) },
                            onSetTemp: { t in printer.setExtruderTemp(extruder: 0, target: t) }
                        )
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: extruderColumns), spacing: 8) {
                            ForEach(0..<printer.extruderCount, id: \.self) { idx in
                                ExtruderCard(
                                    index: idx,
                                    temp: printer.extruderTemps[safe: idx] ?? 0,
                                    target: printer.extruderTargets[safe: idx] ?? 0,
                                    slot: printer.filamentSlots[safe: idx] ?? FilamentSlot(id: idx, color: .gray, colorHex: "888888", material: "–", detected: false),
                                    nozzle: printer.nozzleDiameters[safe: idx] ?? 0.4,
                                    nozzleLoaded: printer.nozzleDiametersLoaded[safe: idx] ?? false,
                                    switchCount: printer.switchCounts[safe: idx] ?? 0,
                                    isActive: printer.activeExtruderIndex == idx,
                                    isPrinting: printer.printState == "printing",
                                    showAttachButton: printer.printerType != .singleNozzle,
                                    onAttach: { printer.attachExtruder(idx) },
                                    onSetTemp: { t in printer.setExtruderTemp(extruder: idx, target: t) }
                                )
                            }
                        }
                    }
                }
            }
            } // end else (non single-nozzle extruder tile)

        case .filament:
            if printer.printerType == .singleNozzle {
                EmptyView()
            } else {
                glassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament"))
                            .font(.caption).fontWeight(.semibold)
                            .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ConfirmableButton(
                                label: lz(en: "Eject", de: "Auswerfen", fr: "Éjecter", es: "Expulsar", pt: "Ejetar", it: "Espelli", zh: "退出", tr: "Çıkar", ru: "Извлечь", pl: "Wysuń"),
                                icon: "arrow.up.circle.fill", color: .orange,
                                confirmTitle: lz(en: "Eject Filament?", de: "Filament auswerfen?", fr: "Éjecter le filament ?", es: "¿Expulsar filamento?", pt: "Ejetar filamento?", it: "Espellere il filamento?", zh: "退出耗材？", tr: "Filament çıkarılsın mı?", ru: "Извлечь филамент?", pl: "Wysunąć filament?"),
                                confirmMessage: lz(en: "The filament will be unloaded.", de: "Das Filament wird ausgeworfen.", fr: "Le filament va être éjecté.", es: "El filamento será expulsado.", pt: "O filamento será removido.", it: "Il filamento verrà scaricato.", zh: "耗材将被卸载。", tr: "Filament çıkarılacak.", ru: "Филамент будет выгружен.", pl: "Filament zostanie wyładowany."),
                                printer: printer) { printer.unloadFilament() }
                            ConfirmableButton(
                                label: lz(en: "Flush", de: "Spülen", fr: "Purger", es: "Purgar", pt: "Purgar", it: "Spurga", zh: "冲洗", tr: "Temizleme", ru: "Промывка", pl: "Płukanie"),
                                icon: "arrow.down.circle.fill", color: .teal,
                                confirmTitle: lz(en: "Flush Filament?", de: "Filament spülen?", fr: "Purger le filament ?", es: "¿Purgar filamento?", pt: "Purgar filamento?", it: "Spurgare il filamento?", zh: "冲洗耗材？", tr: "Filament temizlensin mi?", ru: "Промыть филамент?", pl: "Przepłukać filament?"),
                                confirmMessage: lz(en: "A flush sequence will run.", de: "Eine Spülsequenz wird ausgeführt.", fr: "Une séquence de purge va démarrer.", es: "Se ejecutará una secuencia de purga.", pt: "Uma sequência de purga será executada.", it: "Verrà eseguita una sequenza di spurgo.", zh: "将执行冲洗序列。", tr: "Bir temizleme dizisi çalışacak.", ru: "Будет выполнена последовательность промывки.", pl: "Zostanie wykonana sekwencja płukania."),
                                printer: printer) { printer.sendGCode("INNER_FLUSH_FILAMENT") }
                            ConfirmableButton(
                                label: lz(en: "Clean", de: "Reinigen", fr: "Nettoyer", es: "Limpiar", pt: "Limpar", it: "Pulisci", zh: "清洁", tr: "Temizle", ru: "Очистить", pl: "Wyczyść"),
                                icon: "paintbrush.fill", color: .orange,
                                confirmTitle: lz(en: "Clean Nozzle?", de: "Düse reinigen?", fr: "Nettoyer la buse ?", es: "¿Limpiar boquilla?", pt: "Limpar bico?", it: "Pulire l'ugello?", zh: "清洁喷嘴？", tr: "Nozul temizlensin mi?", ru: "Очистить сопло?", pl: "Wyczyścić dyszę?"),
                                confirmMessage: lz(en: "A nozzle cleaning sequence will run.", de: "Eine Düsenreinigung wird gestartet.", fr: "Une séquence de nettoyage de buse va démarrer.", es: "Se iniciará una secuencia de limpieza de boquilla.", pt: "Uma sequência de limpeza do bico será executada.", it: "Verrà eseguita una sequenza di pulizia dell'ugello.", zh: "将执行喷嘴清洁序列。", tr: "Bir nozul temizleme dizisi çalışacak.", ru: "Будет выполнена очистка сопла.", pl: "Zostanie wykonana sekwencja czyszczenia dyszy."),
                                printer: printer) { printer.cleanNozzleRough() }
                            ConfirmableButton(
                                label: lz(en: "Clean + Purge", de: "Reinigen + Poop entsorgen", fr: "Nettoyer + Évacuer", es: "Limpiar + Desechar", pt: "Limpar + Purgar", it: "Pulisci + Spurga", zh: "清洁+冲洗", tr: "Temizle + Boşalt", ru: "Очистка + сброс", pl: "Czyszczenie + przepłukanie"),
                                icon: "trash.circle.fill", color: .red,
                                confirmTitle: lz(en: "Clean + Purge?", de: "Reinigen + Poop entsorgen?", fr: "Nettoyer + Évacuer ?", es: "¿Limpiar + Desechar?", pt: "Limpar + Purgar?", it: "Pulire + Spurgare?", zh: "清洁+冲洗？", tr: "Temizle + Boşalt?", ru: "Очистка + сброс?", pl: "Czyszczenie + przepłukanie?"),
                                confirmMessage: lz(en: "Cleaning and purge discard will run.", de: "Reinigen und Poop entsorgen wird gestartet.", fr: "Le nettoyage et l'évacuation vont démarrer.", es: "Se iniciará la limpieza y descarte.", pt: "A limpeza e o descarte de purga serão executados.", it: "Verranno eseguiti la pulizia e lo scarico di spurgo.", zh: "将执行清洁和废料排出。", tr: "Temizleme ve boşaltma atığı çalışacak.", ru: "Будут выполнены очистка и сброс пластика.", pl: "Zostanie wykonane czyszczenie i zrzut materiału."),
                                printer: printer) { printer.cleanNozzleRoughDiscard() }
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
            }

        case .spools:
            if printer.printerType == .singleNozzle {
                EmptyView()
            } else {
            // With paxx12's Filament Manager present this tile becomes the
            // SpoolLink tile: same layout, but it opens the SpoolLink screen.
            // Without it (e.g. firmware 1.4.1) the tile stays exactly as before:
            // no chevron, no tap, no SpoolLink polling.
            // No opt-in switch: detecting paxx12's Filament Manager is enough.
            let spoollinkOn = printer.spoollinkAvailable
            glassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 5) {
                        Text(spoollinkOn
                             ? "SpoolLink"
                             : lz(en: "Spools", de: "Spulen", fr: "Bobines", es: "Bobinas", pt: "Bobinas", it: "Bobine", zh: "料盘", tr: "Makaralar", ru: "Катушки", pl: "Szpule"))
                            .font(.caption).fontWeight(.semibold)
                            .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                        if spoollinkOn {
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                        }
                    }
                    let isGrid = effectiveWidthState(for: .tile(.spools)) > 0
                    if isGrid {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                            ForEach(printer.filamentSlots) { slot in
                                spoolCircle(slot: slot)
                            }
                        }
                        .frame(maxHeight: .infinity)
                    } else {
                        HStack(spacing: 0) {
                            ForEach(printer.filamentSlots) { slot in
                                spoolCircle(slot: slot)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { if spoollinkOn { showSpoollinkSheet = true } }
            }
            .onAppear { if spoollinkOn { printer.fetchSpoollinkState() } }
            } // end else singleNozzle

        case .cleaning:
            EmptyView()

        case .activeSpool:
            ActiveSpoolTileView(printer: printer)

        case .calibration:
            glassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(lz(en: "Calibration", de: "Kalibrierung", fr: "Calibration", es: "Calibración", pt: "Calibração", it: "Calibrazione", zh: "校准", tr: "Kalibrasyon", ru: "Калибровка", pl: "Kalibracja"))
                        .font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        if printer.printerType == .singleNozzle {
                            // Opens the mesh map; measuring again is in there.
                            if printer.supports("BED_MESH_CALIBRATE") { BedMeshButton(printer: printer) }
                            if printer.supports("SCREWS_TILT_CALCULATE") {
                            ConfirmableButton(
                                label: lz(en: "Screw Tilt", de: "Schrauben", fr: "Réglage vis", es: "Inclinación", pt: "Inclinação dos Parafusos", it: "Inclinazione Viti", zh: "螺丝校平", tr: "Screw Tilt", ru: "Screw Tilt", pl: "Screw Tilt"),
                                icon: "arrow.up.and.down.and.arrow.left.and.right", color: .teal,
                                confirmTitle: lz(en: "Run Screw Tilt Adjust?", de: "Schrauben Abtasten starten?", fr: "Lancer réglage vis ?", es: "¿Ajustar inclinación?", pt: "Executar ajuste de inclinação dos parafusos?", it: "Eseguire la regolazione dell'inclinazione delle viti?", zh: "执行螺丝校平调整？", tr: "Screw Tilt Adjust çalıştırılsın mı?", ru: "Запустить Screw Tilt Adjust?", pl: "Uruchomić Screw Tilt Adjust?"),
                                confirmMessage: lz(en: "This may take several minutes.", de: "Dies kann mehrere Minuten dauern.", fr: "Cela peut prendre plusieurs minutes.", es: "Esto puede tardar varios minutos.", pt: "Isso pode levar vários minutos.", it: "Potrebbe richiedere diversi minuti.", zh: "这可能需要几分钟。", tr: "Bu birkaç dakika sürebilir.", ru: "Это может занять несколько минут.", pl: "Może to potrwać kilka minut."),
                                printer: printer) { printer.calibrateScrewTilt() }
                            }
                            if printer.supports("SHAPER_CALIBRATE") {
                            ConfirmableButton(
                                label: "Input Shaper X",
                                icon: "waveform.path", color: .orange,
                                confirmTitle: lz(en: "Run Input Shaper X?", de: "Input Shaper X starten?", fr: "Lancer Input Shaper X ?", es: "¿Ejecutar Input Shaper X?", pt: "Executar Input Shaper X?", it: "Eseguire Input Shaper X?", zh: "执行 X 轴输入整形？", tr: "Input Shaper X çalıştırılsın mı?", ru: "Запустить Input Shaper X?", pl: "Uruchomić Input Shaper X?"),
                                confirmMessage: lz(en: "This may take several minutes.", de: "Dies kann mehrere Minuten dauern.", fr: "Cela peut prendre plusieurs minutes.", es: "Esto puede tardar varios minutos.", pt: "Isso pode levar vários minutos.", it: "Potrebbe richiedere diversi minuti.", zh: "这可能需要几分钟。", tr: "Bu birkaç dakika sürebilir.", ru: "Это может занять несколько минут.", pl: "Może to potrwać kilka minut."),
                                printer: printer) { printer.calibrateShaperX() }
                            ConfirmableButton(
                                label: "Input Shaper Y",
                                icon: "waveform", color: .purple,
                                confirmTitle: lz(en: "Run Input Shaper Y?", de: "Input Shaper Y starten?", fr: "Lancer Input Shaper Y ?", es: "¿Ejecutar Input Shaper Y?", pt: "Executar Input Shaper Y?", it: "Eseguire Input Shaper Y?", zh: "执行 Y 轴输入整形？", tr: "Input Shaper Y çalıştırılsın mı?", ru: "Запустить Input Shaper Y?", pl: "Uruchomić Input Shaper Y?"),
                                confirmMessage: lz(en: "This may take several minutes.", de: "Dies kann mehrere Minuten dauern.", fr: "Cela peut prendre plusieurs minutes.", es: "Esto puede tardar varios minutos.", pt: "Isso pode levar vários minutos.", it: "Potrebbe richiedere diversi minuti.", zh: "这可能需要几分钟。", tr: "Bu birkaç dakika sürebilir.", ru: "Это может занять несколько минут.", pl: "Może to potrwać kilka minut."),
                                printer: printer) { printer.calibrateShaperY() }
                            }
                        } else {
                            ConfirmableButton(
                                label: lz(en: "Bed Mesh", de: "Bett-Mesh", fr: "Maillage lit", es: "Malla cama", pt: "Malha da Mesa", it: "Mesh del Piano", zh: "热床网格", tr: "Tabla ağı", ru: "Карта стола", pl: "Siatka stołu"),
                                icon: "grid", color: .blue,
                                confirmTitle: lz(en: "Bed Mesh Calibrate?", de: "Bett-Mesh kalibrieren?", fr: "Calibrer le maillage ?", es: "¿Calibrar malla cama?", pt: "Calibrar malha da mesa?", it: "Calibrare la mesh del piano?", zh: "校准热床网格？", tr: "Tabla ağı kalibre edilsin mi?", ru: "Откалибровать карту стола?", pl: "Skalibrować siatkę stołu?"),
                                confirmMessage: lz(en: "This may take several minutes.", de: "Dies kann mehrere Minuten dauern.", fr: "Cela peut prendre plusieurs minutes.", es: "Esto puede tardar varios minutos.", pt: "Isso pode levar vários minutos.", it: "Potrebbe richiedere diversi minuti.", zh: "这可能需要几分钟。", tr: "Bu birkaç dakika sürebilir.", ru: "Это может занять несколько минут.", pl: "Może to potrwać kilka minut."),
                                printer: printer) { printer.calibrateBedMesh() }
                            ConfirmableButton(
                                label: lz(en: "Home All", de: "Alle homen", fr: "Homing complet", es: "Homing total", pt: "Home Geral", it: "Home Generale", zh: "全部回零", tr: "Tümünü referansla", ru: "Парковка всех осей", pl: "Bazuj wszystkie"),
                                icon: "house.fill", color: .purple,
                                confirmTitle: lz(en: "Home all axes?", de: "Alle Achsen homen?", fr: "Homing de tous les axes ?", es: "¿Homear todos los ejes?", pt: "Fazer home de todos os eixos?", it: "Eseguire l'home di tutti gli assi?", zh: "所有轴回零？", tr: "Tüm eksenler referanslansın mı?", ru: "Выполнить парковку всех осей?", pl: "Bazować wszystkie osie?"),
                                confirmMessage: lz(en: "All axes will be homed (G28).", de: "Alle Achsen werden gehomt (G28).", fr: "Tous les axes vont être référencés (G28).", es: "Se iniciará el homing de todos los ejes (G28).", pt: "Todos os eixos serão referenciados (G28).", it: "Tutti gli assi verranno azzerati (G28).", zh: "所有轴将执行回零 (G28)。", tr: "Tüm eksenler referans noktasına gidecek (G28).", ru: "Все оси будут запаркованы (G28).", pl: "Wszystkie osie zostaną zbazowane (G28)."),
                                printer: printer) { printer.homeAxes() }
                            ConfirmableButton(
                                label: lz(en: "XYZ Calibrate", de: "XYZ Kalibrierung", fr: "Calibration XYZ", es: "Calibración XYZ", pt: "Calibrar XYZ", it: "Calibra XYZ", zh: "XYZ 校准", tr: "XYZ Kalibrasyonu", ru: "Калибровка XYZ", pl: "Kalibracja XYZ"),
                                icon: "move.3d", color: .green,
                                confirmTitle: lz(en: "XYZ Calibrate?", de: "XYZ Kalibrierung starten?", fr: "Calibrer XYZ ?", es: "¿Calibrar XYZ?", pt: "Calibrar XYZ?", it: "Calibrare XYZ?", zh: "执行 XYZ 校准？", tr: "XYZ kalibre edilsin mi?", ru: "Откалибровать XYZ?", pl: "Skalibrować XYZ?"),
                                confirmMessage: lz(en: "⚠️ Clean the nozzle thoroughly and remove the print plate before starting.", de: "⚠️ Düse gründlich reinigen und Druckplatte entfernen, bevor du startest.", fr: "⚠️ Nettoyer soigneusement la buse et retirer le plateau avant de démarrer.", es: "⚠️ Limpia bien la boquilla y retira la placa de impresión antes de empezar.", pt: "⚠️ Limpe bem o bico e remova a placa de impressão antes de iniciar.", it: "⚠️ Pulisci accuratamente l'ugello e rimuovi il piatto di stampa prima di iniziare.", zh: "⚠️ 开始前请彻底清洁喷嘴并取下打印板。", tr: "⚠️ Başlamadan önce nozulu iyice temizle ve baskı plakasını çıkar.", ru: "⚠️ Перед началом тщательно очистите сопло и снимите печатную пластину.", pl: "⚠️ Przed rozpoczęciem dokładnie wyczyść dyszę i zdejmij płytę."),
                                printer: printer) { printer.calibrateXYZ() }
                            ConfirmableButton(
                                label: "Input Shaper",
                                icon: "waveform", color: .orange,
                                confirmTitle: lz(en: "Run Input Shaper?", de: "Input Shaper starten?", fr: "Lancer Input Shaper ?", es: "¿Ejecutar Input Shaper?", pt: "Executar Input Shaper?", it: "Eseguire Input Shaper?", zh: "执行输入整形？", tr: "Input Shaper çalıştırılsın mı?", ru: "Запустить Input Shaper?", pl: "Uruchomić Input Shaper?"),
                                confirmMessage: lz(en: "This may take several minutes.", de: "Dies kann mehrere Minuten dauern.", fr: "Cela peut prendre plusieurs minutes.", es: "Esto puede tardar varios minutos.", pt: "Isso pode levar vários minutos.", it: "Potrebbe richiedere diversi minuti.", zh: "这可能需要几分钟。", tr: "Bu birkaç dakika sürebilir.", ru: "Это может занять несколько минут.", pl: "Może to potrwać kilka minut."),
                                printer: printer) { printer.calibrateShaper() }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }

        case .stats:
            glassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(lz(en: "Statistics", de: "Statistiken", fr: "Statistiques", es: "Estadísticas", pt: "Estatísticas", it: "Statistiche", zh: "统计", tr: "İstatistikler", ru: "Статистика", pl: "Statystyki"))
                        .font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary).textCase(.uppercase).tracking(1)

                    if printer.totalJobs == 0 {
                        HStack {
                            Spacer()
                            VStack(spacing: 6) {
                                Image(systemName: "chart.bar.fill")
                                    .font(.system(size: 24))
                                    .foregroundColor(.secondary.opacity(0.4))
                                Text(lz(en: "No data yet", de: "Noch keine Daten", fr: "Pas encore de données", es: "Sin datos aún", pt: "Ainda sem dados", it: "Nessun dato ancora", zh: "暂无数据", tr: "Henüz veri yok", ru: "Пока нет данных", pl: "Brak danych"))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            .padding(.vertical, 8)
                            Spacer()
                        }
                        .frame(maxHeight: .infinity)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            statCard(
                                icon: "printer.fill",
                                value: "\(printer.totalJobs)",
                                label: lz(en: "Total Prints", de: "Drucke gesamt", fr: "Impressions", es: "Impresiones", pt: "Total de Impressões", it: "Stampe Totali", zh: "总打印次数", tr: "Toplam baskı", ru: "Всего печатей", pl: "Wydruki łącznie"),
                                gradient: [Color(hex: "4facfe") ?? .blue, Color(hex: "00f2fe") ?? .cyan]
                            )
                            statCard(
                                icon: "clock.fill",
                                value: {
                                    let h = Int(printer.totalPrintTime) / 3600
                                    let m = (Int(printer.totalPrintTime) % 3600) / 60
                                    return h >= 100 ? "\(h)h" : (h > 0 ? "\(h)h \(m)m" : "\(m)m")
                                }(),
                                label: lz(en: "Print Time", de: "Druckzeit", fr: "Temps d'impression", es: "Tiempo total", pt: "Tempo de Impressão", it: "Tempo di Stampa", zh: "打印时间", tr: "Baskı süresi", ru: "Время печати", pl: "Czas druku"),
                                gradient: [Color(hex: "a18cd1") ?? .purple, Color(hex: "fbc2eb") ?? .pink]
                            )
                            statCard(
                                icon: "cylinder.fill",
                                value: {
                                    let m = printer.totalFilamentUsedMm / 1000
                                    return m >= 1000 ? String(format: "%.0fm", m) : String(format: "%.1fm", m)
                                }(),
                                label: lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament"),
                                gradient: [Color(hex: "fd7043") ?? .orange, Color(hex: "ff8a65") ?? .orange]
                            )
                            statCard(
                                icon: "trophy.fill",
                                value: {
                                    let h = Int(printer.longestPrintTime) / 3600
                                    let m = (Int(printer.longestPrintTime) % 3600) / 60
                                    return h > 0 ? "\(h)h \(m)m" : "\(m)m"
                                }(),
                                label: lz(en: "Longest Print", de: "Längster Druck", fr: "Plus long", es: "Más largo", pt: "Impressão Mais Longa", it: "Stampa Più Lunga", zh: "最长打印", tr: "En uzun baskı", ru: "Самая долгая печать", pl: "Najdłuższy druk"),
                                gradient: [Color(hex: "43e97b") ?? .green, Color(hex: "38f9d7") ?? .teal]
                            )
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
            }

        case .bed:
            if printer.printerType != .singleNozzle {
                // U1: laid out like the chamber tile beside it — header on top,
                // temperature and its line centred below, both numbers on one
                // height.
                glassCard {
                    VStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 12)).foregroundColor(.orange)
                            Text(lz(en: "Heated Bed", de: "Heizbett", fr: "Plateau", es: "Cama", pt: "Mesa", it: "Piano", zh: "热床", tr: "Isıtmalı Tabla", ru: "Нагреваемый стол", pl: "Podgrzewany stół"))
                                .font(.caption2).fontWeight(.semibold).foregroundColor(.secondary).textCase(.uppercase).tracking(1).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Image(systemName: "pencil").font(.system(size: 11)).foregroundColor(.secondary)
                        }
                        .frame(height: Self.smallTileHeaderHeight)
                        VStack(spacing: 4) {
                            tileTemperature(printer.bedTemp)
                            Text(printer.bedTarget > 0
                                 ? "→ \(Int(printer.bedTarget))°C"
                                 : lz(en: "Off", de: "Aus", fr: "Éteint", es: "Apagado", pt: "Desligado", it: "Spento", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."))
                                .font(.system(size: 12, weight: .medium)).foregroundColor(.secondary).lineLimit(1)
                                .frame(height: Self.smallTileLineHeight)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { bedTempInput = "\(Int(printer.bedTarget))"; showBedTempInput = true }
                }
            } else {
            glassCard {
                VStack(alignment: .leading, spacing: 6) {
                    // Header + temperature mirror the Extruder tile exactly, so
                    // both headers and both temperatures line up.
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 12)).foregroundColor(.orange)
                            Text(lz(en: "Heated Bed", de: "Heizbett", fr: "Plateau", es: "Cama", pt: "Mesa", it: "Piano", zh: "热床", tr: "Isıtmalı Tabla", ru: "Нагреваемый стол", pl: "Podgrzewany stół"))
                                .font(.caption2).fontWeight(.semibold).foregroundColor(.secondary).textCase(.uppercase).tracking(1).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "pencil").font(.system(size: 11)).foregroundColor(.secondary)
                        }
                        // The filament button moved to the Extruder tile: the
                        // temperature now sits in the middle of the free space.
                        VStack(spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(Int(printer.bedTemp))").font(.system(size: 36, weight: .bold, design: .rounded))
                                    .foregroundColor(.primary).minimumScaleFactor(0.5).lineLimit(1)
                                Text("°C").font(.system(size: 15, weight: .medium)).foregroundColor(.secondary)
                            }
                            Text(printer.bedTarget > 0
                                 ? "→ \(Int(printer.bedTarget))°C"
                                 : lz(en: "Off", de: "Aus", fr: "Éteint", es: "Apagado", pt: "Desligado", it: "Spento", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."))
                                .font(.system(size: 12, weight: .medium)).foregroundColor(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .contentShape(Rectangle())
                    .onTapGesture { bedTempInput = "\(Int(printer.bedTarget))"; showBedTempInput = true }

                }
            }
            } // end single-nozzle bed

        case .chamber:
            if printer.printerType == .singleNozzle || !(printer.hasChamber || printer.printerType == .snapmakerU1) {
                EmptyView()
            } else {
                glassCard {
                    VStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "cube.transparent.fill").font(.system(size: 12)).foregroundColor(.purple)
                            Text(lz(en: "Chamber", de: "Bauraum", fr: "Enceinte", es: "Cámara", pt: "Câmara", it: "Camera", zh: "腔体", tr: "Hazne", ru: "Камера", pl: "Komora"))
                                .font(.caption2).fontWeight(.semibold).foregroundColor(.secondary).textCase(.uppercase).tracking(1).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            if printer.supports("SET_LED LED=cavity_led") {
                                Button(action: { printer.toggleChamberLed() }) {
                                    Image(systemName: printer.chamberLedOn ? "lightbulb.fill" : "lightbulb")
                                        .font(.system(size: 14)).foregroundColor(printer.chamberLedOn ? .yellow : .secondary.opacity(0.5))
                                }.buttonStyle(.plain)
                            }
                        }
                        .frame(height: Self.smallTileHeaderHeight)
                        VStack(spacing: 4) {
                        tileTemperature(printer.chamberTemp)
                        if !printer.supports("SET_FAN_SPEED FAN=cavity_fan") {
                            // No chamber fan configured: no control for it.
                            Color.clear.frame(height: Self.smallTileLineHeight)
                        } else {
                        Button(action: {
                            fanSheetTitle = lz(en: "Cavity Fan", de: "Bauraum-Lüfter", fr: "Ventilateur enceinte", es: "Ventilador cámara", pt: "Ventoinha da Câmara", it: "Ventola della Camera", zh: "腔体风扇", tr: "Hazne fanı", ru: "Вентилятор камеры", pl: "Wentylator komory")
                            fanSheetValue = printer.cavityFanSpeed
                            fanSheetSetter = { printer.setCavityFanSpeed($0) }
                            showFanSheet = true
                        }) {
                            HStack(spacing: 3) {
                                Image(systemName: "fan.fill").font(.system(size: 11)).foregroundColor(.blue)
                                Text("\(Int(printer.cavityFanSpeed * 100))%").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                                if printer.purifierDetected {
                                    Image(systemName: "wind").font(.system(size: 10)).foregroundColor(.mint)
                                }
                            }
                            .frame(height: Self.smallTileLineHeight)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        }
                        }
                        // Centred in the tile below its header, on the same
                        // height as the bed temperature beside it.
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }

        case .preheat:
            if printer.printerType == .singleNozzle {
                PreheatTileView(printer: printer)
            } else {
                EmptyView()
            }

        case .speed:
            SpeedFlowTileView(printer: printer, compact: {
                let ews = effectiveWidthState(for: .tile(.speed))
                let content = pageWidth > 0 ? pageWidth - 32 : 360
                let tileW = ews == 0 ? content : (ews == 1 ? (content - 12) / 2 : (content - 24) / 3)
                return tileW < 260
            }())

        case .hardware:
            // Motor temperatures and current (U1) or MCU / Pi (single nozzle) —
            // used to be the bottom row of the status tile.
            glassCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "thermometer.medium").font(.system(size: 12)).foregroundColor(.orange)
                        Text(printer.printerType == .singleNozzle
                             ? lz(en: "Electronics", de: "Elektronik", fr: "Électronique", es: "Electrónica", pt: "Eletrônica", it: "Elettronica", zh: "电子", tr: "Elektronik", ru: "Электроника", pl: "Elektronika")
                             : lz(en: "Steppers", de: "Stepper", fr: "Pas à pas", es: "Paso a paso", pt: "Motores de passo", it: "Passo-passo", zh: "步进电机", tr: "Step motorlar", ru: "Шаговые моторы", pl: "Silniki krokowe"))
                            .font(.caption2).fontWeight(.semibold).foregroundColor(.secondary).textCase(.uppercase).tracking(1).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    // Fills the height a taller neighbour gives the row.
                    statusHardwareInfo.frame(maxHeight: .infinity)
                }
            }

        case .energyCost:
            EnergyCostTileView(baseURL: printer.baseURL, apiKey: printer.apiKey, printerType: printer.printerType,
                               isPrinting: printer.printState == "printing" || printer.printState == "paused")

        case .smartPlug:
            SmartPlugTileView(
                plugIP: printer.smartPlugIP,
                deviceID: printer.smartPlugDeviceID,
                localKey: printer.smartPlugLocalKey,
                plugType: printer.smartPlugType,
                isBusy: printer.isBusy
            )

        }
    }

    /// Heated bed / chamber (U1): fixed header and sub-line heights, so the
    /// two temperatures side by side sit exactly on one line.
    static let smallTileHeaderHeight: CGFloat = 18
    static let smallTileLineHeight: CGFloat = 16

    func tileTemperature(_ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("\(Int(value))").font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundColor(.primary).minimumScaleFactor(0.5).lineLimit(1)
            Text("°C").font(.system(size: 14, weight: .medium)).foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    func glassCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        // Top-aligned: in a row the shorter card stretches to its neighbour's
        // height, and centred content would drop its header below the taller
        // card's header. Top alignment keeps all tile headers on one line.
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16).fill(.thinMaterial)
            RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            content().padding(14)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    func actionTileButton(label: String, icon: String, color: Color, fullWidth: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: { haptic(); action() }) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if fullWidth { Spacer() }
            }
            .foregroundColor(.white)
            .frame(minWidth: 0, maxWidth: fullWidth ? .infinity : nil)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [color, color.opacity(0.75)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func filamentButton(label: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: { haptic(); action() }) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [color, color.opacity(0.65)],
                                         startPoint: .top, endPoint: .bottom))
                    .shadow(color: color.opacity(0.4), radius: 6, x: 0, y: 3)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func statCard(icon: String, value: String, label: String, gradient: [Color]) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: gradient.map { $0.opacity(0.22) },
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(LinearGradient(colors: gradient.map { $0.opacity(0.5) },
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                    Spacer()
                }
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    // White on the light pastel card was hard to read.
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)   // "Drucke gesamt" in a half-width tile
            }
            .padding(10)
        }
    }

    func hardwareInfoItem(label: String, value: String, icon: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 10)).foregroundColor(color)
            Text(value).font(.system(size: 12, weight: .bold))
            Text(label).font(.system(size: 9)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    func compactControlButton(label: String, icon: String, color: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(active ? .white : color)
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(active ? color : color.opacity(0.08)).cornerRadius(10)
        }
    }
}
