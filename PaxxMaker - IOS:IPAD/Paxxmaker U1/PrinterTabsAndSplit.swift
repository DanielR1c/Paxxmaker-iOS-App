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

// MARK: - Printer Services Manager
class PrinterServicesManager: ObservableObject {
    @Published var services: [PrinterService] = []

    func update(from settings: SettingsStore) {
        var updated: [PrinterService] = []
        for config in settings.printers {
            let url = config.effectiveBaseURL
            let key = config.connectionMode == .octoEverywhere ? config.octoEverywhereAPIKey : ""
            if let existing = services.first(where: { $0.name == config.name }) {
                existing.baseURL = url
                existing.extruderCount = config.type.extruderCount
                existing.printerType = config.type
                existing.apiKey = key
                existing.pushMode = config.pushMode
                existing.cloudflareNotifySecret = config.cloudflareNotifySecret
                existing.smartPlugType = config.smartPlugType
                existing.smartPlugIP = config.smartPlugIP
                existing.smartPlugDeviceID = config.smartPlugDeviceID
                existing.smartPlugLocalKey = config.smartPlugLocalKey
                existing.energyTrackingEnabled = config.energyTrackingEnabled
                // Previously only set by the Dashboard view's onAppear, so a
                // printer never actually opened this session (e.g. right after
                // launch, before the user swiped to it) kept PrinterService's
                // "0A84FF" default (Apple system blue) — synced to the Watch
                // as soon as a print started polling, showing the wrong theme
                // color until the user happened to open that printer's tab.
                if let hex = Self.resolveThemeHex(config.themeColor) { existing.themeHex = hex }
                existing.startPolling()
                updated.append(existing)
            } else {
                let svc = PrinterService(baseURL: url, name: config.name,
                                         extruderCount: config.type.extruderCount,
                                         printerType: config.type, apiKey: key)
                svc.pushMode = config.pushMode
                svc.cloudflareNotifySecret = config.cloudflareNotifySecret
                svc.smartPlugType = config.smartPlugType
                svc.smartPlugIP = config.smartPlugIP
                svc.smartPlugDeviceID = config.smartPlugDeviceID
                svc.smartPlugLocalKey = config.smartPlugLocalKey
                svc.energyTrackingEnabled = config.energyTrackingEnabled
                if let hex = Self.resolveThemeHex(config.themeColor) { svc.themeHex = hex }
                updated.append(svc)
            }
        }
        services = updated
        pruneSharedCaches(printers: settings.printers)
    }

    // PrinterConfig.themeColor is a theme KEY ("green", "blue", …) or — for
    // custom colors — a raw hex string. themeHex consumers (widget, Watch)
    // need a hex; resolve exactly like the Dashboard's `themeColor` does.
    static func resolveThemeHex(_ keyOrHex: String) -> String? {
        guard !keyOrHex.isEmpty else { return nil }
        if Color(hex: keyOrHex) != nil { return keyOrHex }
        return appThemes.first { $0.key == keyOrHex }?.color.hexString
    }

    // Remove stale printers (renamed or deleted ones) from the app-group caches
    // that feed the widgets and the Apple Watch. Entries are merged by name and
    // were never cleaned up on rename — over time the Watch showed "ghost"
    // printers that no longer exist in the app.
    private func pruneSharedCaches(printers: [PrinterConfig]) {
        let validNames = Set(printers.map { $0.name })
        guard let defaults = UserDefaults(suiteName: "group.paxxmaker.u1") else { return }
        var didChange = false

        func pruneJSONArray(key: String) {
            guard let data = defaults.data(forKey: key),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
            let kept = arr.filter { validNames.contains(($0["id"] as? String) ?? "") }
            if kept.count != arr.count,
               let encoded = try? JSONSerialization.data(withJSONObject: kept) {
                defaults.set(encoded, forKey: key)
                didChange = true
            }
        }
        pruneJSONArray(key: "w_all_printers")
        pruneJSONArray(key: "watch_printer_configs")

        // Also sync each entry's push fields with the CURRENT config. The
        // entry is normally refreshed by the printer's own polling — but a
        // printer that is offline never polls successfully, so switching it to
        // Local left its old cfSecret/pushMode in the shared configs and the
        // widget/Watch kept hitting the Worker /status endpoint for a printer
        // that no longer has push at all.
        if let data = defaults.data(forKey: "watch_printer_configs"),
           var arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            var changed = false
            for i in arr.indices {
                guard let id = arr[i]["id"] as? String,
                      let cfg = printers.first(where: { $0.name == id }) else { continue }
                let pushOn = cfg.pushMode == .cloudflare && !cfg.cloudflareNotifySecret.isEmpty
                let wantSecret: String? = pushOn ? cfg.cloudflareNotifySecret : nil
                let wantMode: String? = pushOn ? "cloudflare" : nil
                if (arr[i]["cfSecret"] as? String) != wantSecret || (arr[i]["pushMode"] as? String) != wantMode {
                    arr[i]["cfSecret"] = wantSecret as Any?
                    arr[i]["pushMode"] = wantMode as Any?
                    changed = true
                }
            }
            if changed, let encoded = try? JSONSerialization.data(withJSONObject: arr) {
                defaults.set(encoded, forKey: "watch_printer_configs")
                didChange = true
            }
        }

        if var bgStates = defaults.dictionary(forKey: "bg_prev_print_states") as? [String: String] {
            let before = bgStates.count
            bgStates = bgStates.filter { validNames.contains($0.key) }
            if bgStates.count != before { defaults.set(bgStates, forKey: "bg_prev_print_states"); didChange = true }
        }

        // Only act when something was actually pruned. This method runs on
        // EVERY printer-list sync (app open, tab switches, settings saves) —
        // unconditionally reloading all widget timelines here made every such
        // sync refetch every widget instance, each of which may hit the
        // Cloudflare /status endpoint (that's where the mysterious request
        // bursts came from). Ghost cleanup is a rare event; reload only then.
        guard didChange else { return }

        // Push the cleaned list to the Watch right away so its own cache gets
        // replaced instead of keeping the ghosts until the next status update.
        if WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired {
            var ctx: [String: Any] = ["at": Date().timeIntervalSince1970]
            if let printers = defaults.data(forKey: "w_all_printers") { ctx["printers"] = printers }
            if let cfgs = defaults.data(forKey: "watch_printer_configs") { ctx["configs"] = cfgs }
            if ctx.count > 1 { try? WCSession.default.updateApplicationContext(ctx) }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Scrollable Printer Tab View
struct ScrollablePrinterTabView: View {
    let printers: [(PrinterConfig, PrinterService)]
    let allServices: [PrinterService]
    let showNFCTab: Bool
    var showSlicerTab: Bool = false
    let onSettingsSave: () -> Void

    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var printerServices: PrinterServicesManager
    // Persisted so relaunching the app returns to the tab that was last open.
    @AppStorage("last_printertab_index") private var selectedTab: Int = 0
    @AppStorage("splitscreen_mode") private var splitscreenMode: Bool = false
    @AppStorage("current_splitscreen_count") private var storedSplitscreenCount: Int = 1
    @AppStorage("spoolman_enabled") private var spoolmanEnabled: Bool = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var splitCurrentPage: Int = 0
    @ObservedObject private var landscapeSide = LandscapeSide.shared
    /// iPad upright with several printer tabs: the names need the room, so
    /// the tool tabs show only their symbol (else Slicer and Settings ended
    /// up behind the tab bar's overflow arrow).
    private var compactTools: Bool { landscapeSide.padNarrow && printers.count >= 2 }

    var nfcTabIndex: Int { printers.count }
    var spoolmanTabIndex: Int { printers.count + (showNFCTab ? 1 : 0) }
    var slicerTabIndex: Int { printers.count + (showNFCTab ? 1 : 0) + (spoolmanEnabled ? 1 : 0) }
    var settingsTabIndex: Int { slicerTabIndex + (showSlicerTab ? 1 : 0) }

    private var isSplitscreenInTabMode: Bool {
        splitscreenMode && horizontalSizeClass == .regular && printers.count >= 2
    }

    private var visibleSplitRange: Range<Int> {
        let count = max(storedSplitscreenCount, 1)
        return splitCurrentPage..<min(splitCurrentPage + count, printers.count)
    }

    // Whether the main content shows SplitscreenView (not NFC or Settings)
    private var showingSplitContent: Bool {
        isSplitscreenInTabMode && selectedTab < printers.count
    }

    var body: some View {
        mainContent
            .onGeometryChange(for: CGSize.self) { $0.size } action: { LandscapeSide.shared.setWindow($0) }
            .onAppear {
                // A restored tab index can be out of range (a printer was
                // removed, or NFC/Spoolman turned off since last launch) —
                // clamp it so we don't land on a blank/wrong tab.
                if selectedTab < 0 || selectedTab > settingsTabIndex { selectedTab = 0 }
            }
            // "Done" after sending a slice: show the printer that got the file.
            .onReceive(NotificationCenter.default.publisher(for: .paxxShowPrinter)) { note in
                guard let id = note.object as? String,
                      let idx = printers.firstIndex(where: { $0.0.id.uuidString == id }) else { return }
                // The slice sheet and the plate view are still closing (one
                // after the other); a switch during that is dropped by iOS and
                // one ended up on the slicer tab. So it is set again until
                // both are surely gone.
                for delay in [0.4, 0.9, 1.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        if selectedTab != idx { selectedTab = idx }
                        if isSplitscreenInTabMode { splitCurrentPage = min(idx, max(printers.count - 1, 0)) }
                    }
                }
            }
    }

    @ViewBuilder
    private var mainContent: some View {
        if isSplitscreenInTabMode {
            splitscreenWithTabBar
        } else if printers.count > 4 {
            contentView
                .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
        } else {
            TabView(selection: $selectedTab) {
                ForEach(Array(printers.enumerated()), id: \.0) { idx, pair in
                    PrintControlView(
                        printerService: pair.1,
                        printerID: pair.0.id.uuidString,
                        themeColorKey: pair.0.themeColor,
                        allServices: allServices
                    )
                    .tabItem { Label(pair.0.name, systemImage: pair.0.type.icon) }
                    .tag(idx)
                }
                if showNFCTab {
                    NFCView()
                        .tabItem { PadTabLabel(title: "NFC", systemImage: "wave.3.right", iconOnly: compactTools) }
                        .tag(nfcTabIndex)
                }
                if spoolmanEnabled {
                    SpoolmanView()
                        .tabItem { PadTabLabel(title: "Spoolman", systemImage: "record.circle.fill", iconOnly: compactTools) }
                        .tag(spoolmanTabIndex)
                }
                if showSlicerTab {
                    SlicerView()
                        .tabItem { PadTabLabel(title: slicerTabTitle(short: true), systemImage: "cube.transparent", iconOnly: compactTools) }
                        .tag(slicerTabIndex)
                }
                SettingsView(settings: settings, onSave: onSettingsSave)
                    .environmentObject(printerServices)
                    .tabItem {
                        PadTabLabel(title: lz(en: "Settings", de: "Einstellungen", fr: "Paramètres", es: "Ajustes", pt: "Configurações", it: "Impostazioni", zh: "设置", tr: "Ayarlar", ru: "Настройки", pl: "Ustawienia"),
                                    systemImage: "gearshape.fill", iconOnly: landscapeSide.padNarrow)
                    }
                    .tag(settingsTabIndex)
            }
        }
    }

    @ViewBuilder
    private var splitscreenWithTabBar: some View {
        if showingSplitContent {
            SplitscreenView(printers: printers, allServices: allServices, currentPage: $splitCurrentPage)
                .safeAreaInset(edge: .bottom, spacing: 0) { splitTabBar }
        } else if showNFCTab && selectedTab == nfcTabIndex {
            NFCView()
                .safeAreaInset(edge: .bottom, spacing: 0) { splitTabBar }
        } else if spoolmanEnabled && selectedTab == spoolmanTabIndex {
            SpoolmanView()
                .safeAreaInset(edge: .bottom, spacing: 0) { splitTabBar }
        } else if showSlicerTab && selectedTab == slicerTabIndex {
            SlicerView()
                .safeAreaInset(edge: .bottom, spacing: 0) { splitTabBar }
        } else {
            SettingsView(settings: settings, onSave: onSettingsSave)
                .environmentObject(printerServices)
                .safeAreaInset(edge: .bottom, spacing: 0) { splitTabBar }
        }
    }

    private var splitTabBar: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(printers.enumerated()), id: \.0) { idx, pair in
                        Button {
                            selectedTab = idx
                            splitCurrentPage = idx
                        } label: {
                            let isVisible = visibleSplitRange.contains(idx)
                            VStack(spacing: 2) {
                                Image(systemName: pair.0.type.icon)
                                    .font(.system(size: 21))
                                Text(pair.0.name)
                                    .font(.caption2)
                                    .lineLimit(1)
                                Capsule()
                                    .fill(isVisible ? Color.accentColor : Color.clear)
                                    .overlay(Capsule().stroke(Color.secondary.opacity(0.4), lineWidth: 0.5))
                                    .frame(width: 22, height: 4)
                            }
                            .foregroundStyle(isVisible ? Color.accentColor : Color.secondary)
                            .frame(minWidth: 60, maxWidth: 90)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                    if showNFCTab {
                        tabButton(icon: "wave.3.right", label: "NFC", tag: nfcTabIndex)
                    }
                    if spoolmanEnabled {
                        tabButton(icon: "record.circle.fill", label: "Spoolman", tag: spoolmanTabIndex)
                    }
                    if showSlicerTab {
                        tabButton(icon: "cube.transparent", label: lz(en: "PaxxMaker Slicer", de: "PaxxMaker-Slicer", fr: "PaxxMaker Slicer", es: "PaxxMaker Slicer", pt: "PaxxMaker Slicer", it: "PaxxMaker Slicer", zh: "PaxxMaker 切片", tr: "PaxxMaker Dilimleyici", ru: "PaxxMaker Slicer", pl: "PaxxMaker Slicer"), tag: slicerTabIndex)
                    }
                    tabButton(
                        icon: "gearshape.fill",
                        label: lz(en: "Settings", de: "Einstellungen", fr: "Paramètres", es: "Ajustes", pt: "Configurações", it: "Impostazioni", zh: "设置", tr: "Ayarlar", ru: "Настройки", pl: "Ustawienia"),
                        tag: settingsTabIndex
                    )
                }
                .padding(.horizontal, 8)
            }
            .frame(height: 58)
            .background(.bar)
        }
    }

    @ViewBuilder
    var contentView: some View {
        if selectedTab < printers.count {
            let pair = printers[selectedTab]
            PrintControlView(
                printerService: pair.1,
                printerID: pair.0.id.uuidString,
                themeColorKey: pair.0.themeColor,
                allServices: allServices
            )
        } else if showNFCTab && selectedTab == nfcTabIndex {
            NFCView()
        } else if spoolmanEnabled && selectedTab == spoolmanTabIndex {
            SpoolmanView()
        } else if showSlicerTab && selectedTab == slicerTabIndex {
            SlicerView()
        } else {
            SettingsView(settings: settings, onSave: onSettingsSave)
                .environmentObject(printerServices)
        }
    }

    var tabBar: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(printers.enumerated()), id: \.0) { idx, pair in
                        tabButton(icon: pair.0.type.icon, label: pair.0.name, tag: idx)
                    }
                    if showNFCTab {
                        tabButton(icon: "wave.3.right", label: "NFC", tag: nfcTabIndex)
                    }
                    if spoolmanEnabled {
                        tabButton(icon: "record.circle.fill", label: "Spoolman", tag: spoolmanTabIndex)
                    }
                    if showSlicerTab {
                        tabButton(icon: "cube.transparent", label: lz(en: "PaxxMaker Slicer", de: "PaxxMaker-Slicer", fr: "PaxxMaker Slicer", es: "PaxxMaker Slicer", pt: "PaxxMaker Slicer", it: "PaxxMaker Slicer", zh: "PaxxMaker 切片", tr: "PaxxMaker Dilimleyici", ru: "PaxxMaker Slicer", pl: "PaxxMaker Slicer"), tag: slicerTabIndex)
                    }
                    tabButton(
                        icon: "gearshape.fill",
                        label: lz(en: "Settings", de: "Einstellungen", fr: "Paramètres", es: "Ajustes", pt: "Configurações", it: "Impostazioni", zh: "设置", tr: "Ayarlar", ru: "Настройки", pl: "Ustawienia"),
                        tag: settingsTabIndex
                    )
                }
                .padding(.horizontal, 8)
            }
            .frame(height: 49)
            .background(.bar)
        }
    }

    @ViewBuilder
    func tabButton(icon: String, label: String, tag: Int) -> some View {
        Button { selectedTab = tag } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 21))
                Text(label)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .foregroundStyle(selectedTab == tag ? Color.accentColor : Color.secondary)
            .frame(minWidth: 60, maxWidth: 90)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

}

// MARK: - Splitscreen View
/// Where the split screen is scrolled to, in pages (0 = first printer at the
/// leading edge), straight from the scroll view. Only the side strip reads it
/// (Observation: the pages don't redraw on every scroll frame).
@MainActor @Observable final class SplitScrollState {
    var position: CGFloat = 0
    var visible: Int = 2
    @ObservationIgnored var lastPage: Int = 0
}

/// iPhone Duo: the side strip (camera, clock, tab bar) in the colour of the
/// printer whose page touches it — blended while a swipe passes from one
/// printer to the next.
struct SplitStripBackground: View {
    let printers: [(PrinterConfig, PrinterService)]
    let scroll: SplitScrollState

    private func gradient(_ i: Int) -> LinearGradient {
        let gkey = printers[safe: i]?.0.themeColor ?? "blue"
        let gc = Color(hex: gkey) ?? appThemes.first { $0.key == gkey }?.color ?? .blue
        return LinearGradient(colors: [gc.opacity(0.45), gc.opacity(0.15)], startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        let last = max(printers.count - 1, 0)
        let edge = DuoCoverInsets.coverSide == .leading
            ? scroll.position
            : scroll.position + CGFloat(scroll.visible - 1)
        let p = min(max(edge, 0), CGFloat(last))
        let i0 = Int(p.rounded(.down))
        let i1 = min(i0 + 1, last)
        ZStack {
            gradient(i0)
            gradient(i1).opacity(Double(p - CGFloat(i0)))
        }
        .background(Color(.systemBackground))
        .ignoresSafeArea()
    }
}

struct SplitscreenView: View {
    let printers: [(PrinterConfig, PrinterService)]
    let allServices: [PrinterService]
    @Binding var currentPage: Int
    @AppStorage("current_splitscreen_count") private var storedSplitscreenCount: Int = 1
    @ObservedObject private var duo = DuoState.shared
    @State private var scroll = SplitScrollState()

    /// Three printers side by side only where each still gets a phone's width
    /// (big iPad across); otherwise two, and the rest is a swipe away. The
    /// open iPhone Duo across showed three ~290 pt pages — all visible, so
    /// swiping was off.
    private func visibleCount(for width: CGFloat) -> Int {
        max(1, min(printers.count, width >= 1100 ? 3 : 2))
    }

    var body: some View {
        ZStack {
            if duo.isFoldable { SplitStripBackground(printers: printers, scroll: scroll) }
            splitPages
        }
    }

    private var splitPages: some View {
        GeometryReader { geo in
            let visible = visibleCount(for: geo.size.width)
            let printerWidth = geo.size.width / CGFloat(visible)
            // Turned or folded: built afresh for the width it really gets, so
            // the pages snap to their new size (back to `currentPage` on appear).
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(printers.enumerated()), id: \.0) { idx, pair in
                            PrintControlView(
                                printerService: pair.1,
                                printerID: pair.0.id.uuidString,
                                themeColorKey: pair.0.themeColor,
                                allServices: allServices
                            )
                            .environment(\.printerInSplit, true)
                            // iPhone Duo: a page (re)built here gets its insets
                            // set right away (see DuoCoverInsets).
                            .onAppear {
                                guard duo.isFoldable else { return }
                                DispatchQueue.main.async { DuoCoverInsets.apply() }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { DuoCoverInsets.apply() }
                            }
                            .frame(width: printerWidth)
                            .overlay(alignment: .leading) {
                                if idx > 0 {
                                    Rectangle()
                                        .fill(Color(UIColor.separator))
                                        .frame(width: 0.5)
                                }
                            }
                            .id(idx)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(height: geo.size.height)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollDisabled(printers.count <= visible)
                .onScrollGeometryChange(for: CGFloat.self) { g in
                    printerWidth > 0 ? (g.contentOffset.x + g.contentInsets.leading) / printerWidth : 0
                } action: { _, pos in
                    scroll.position = pos
                    let page = min(max(Int(pos.rounded()), 0), max(printers.count - visible, 0))
                    guard page != scroll.lastPage else { return }
                    scroll.lastPage = page
                    if page != currentPage { currentPage = page }
                    guard duo.isFoldable else { return }
                    for delay in [0.0, 0.2, 0.5] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { DuoCoverInsets.apply() }
                    }
                }
                // iPhone Duo: a page that came in from off screen still has the
                // inset meant for the system strip until the correction runs
                // again — once the scroll has come to rest.
                .onScrollPhaseChange { _, phase in
                    guard duo.isFoldable, phase == .idle else { return }
                    DuoCoverInsets.apply()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { DuoCoverInsets.apply() }
                }
                .onAppear {
                    scroll.visible = visible
                    storedSplitscreenCount = visible
                    // After the first layout, so the pages have their size.
                    if currentPage > 0 {
                        let target = currentPage
                        DispatchQueue.main.async { proxy.scrollTo(target, anchor: .leading) }
                    }
                }
                .onChange(of: visible) { _, new in
                    scroll.visible = new
                    storedSplitscreenCount = new
                }
                .onChange(of: currentPage) { _, target in
                    guard target != scroll.lastPage else { return }
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .leading) }
                }
            }
            .id(duo.isFoldable ? Int(geo.size.width) : 0)
        }
        // A scroll view reaches into the safe area — the page beyond the
        // last visible one showed under the side strip. Cut off at the sides
        // only (the bars keep reaching up and down).
        .mask(Rectangle().padding(.vertical, -2000))
        .ignoresSafeArea(edges: .bottom)
    }
}
