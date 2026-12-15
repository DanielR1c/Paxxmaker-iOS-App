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

// MARK: - ContentView
struct ContentView: View {
    @StateObject private var settings = SettingsStore()
    @StateObject private var printerServices = PrinterServicesManager()
    @StateObject private var langStore = LanguageStore()
    @AppStorage("show_nfc_tab") private var showNFCTab: Bool = true
    @AppStorage("show_slicer_tab") private var showSlicerTab: Bool = true
    @AppStorage("printers_as_tabs") private var printersAsTabs: Bool = false
    @AppStorage("splitscreen_mode") private var splitscreenMode: Bool = false
    @AppStorage("spoolman_enabled") private var spoolmanEnabled: Bool = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject private var landscapeSide = LandscapeSide.shared
    private var rootPhoneLandscape: Bool {
        landscapeSide.phoneLandscape
    }
    /// The tabs for the landscape rail — the same as the tab bar's.
    private func rootRailItems(_ current: PrinterConfig?) -> [RootSideRail.Item] {
        var items: [RootSideRail.Item] = []
        if isSplitscreenActive {
            items.append(.init(tag: "main", title: lz(en: "Split Screen", de: "Splitscreen", fr: "Écran partagé", es: "Pantalla dividida", pt: "Tela Dividida", it: "Schermo Diviso", zh: "分屏", tr: "Bölünmüş ekran", ru: "Разделённый экран", pl: "Podzielony ekran"), icon: "rectangle.split.2x1.fill"))
        } else {
            items.append(.init(tag: "main", title: current?.name ?? lz(en: "Printers", de: "Drucker", fr: "Imprimantes", es: "Impresoras", pt: "Impressoras", it: "Stampanti", zh: "打印机", tr: "Yazıcılar", ru: "Принтеры", pl: "Drukarki"), icon: current?.type.icon ?? "printer.fill"))
        }
        if showNFCTab { items.append(.init(tag: "nfc", title: "NFC", icon: "wave.3.right")) }
        if spoolmanEnabled { items.append(.init(tag: "spoolman", title: "Spoolman", icon: "record.circle.fill")) }
        if showSlicerTab { items.append(.init(tag: "slicer", title: slicerTabTitle(short: true), icon: "cube.transparent")) }
        items.append(.init(tag: "settings", title: lz(en: "Settings", de: "Einstellungen", fr: "Paramètres", es: "Ajustes", pt: "Configurações", it: "Impostazioni", zh: "设置", tr: "Ayarlar", ru: "Настройки", pl: "Ustawienia"), icon: "gearshape.fill"))
        return items
    }
    @AppStorage("has_shown_firmware_notice") private var hasShownFirmwareNotice: Bool = false
    @AppStorage("has_selected_language") private var hasSelectedLanguage: Bool = false
    @AppStorage("has_accepted_disclaimer") private var hasAcceptedDisclaimer: Bool = false
    @AppStorage("has_seen_whatsnew_28_space") private var hasSeenWhatsNewSL: Bool = false
    @State private var showWhatsNewSL = false
    /// Set when the popup's "Update now" is tapped; SettingsView opens
    /// that printer and clears it again.
    @AppStorage("pending_push_printer") private var pendingPushPrinter: String = ""
    @State private var showLanguagePicker: Bool = false
    @State private var showFirmwareNotice: Bool = false
    @State private var showDisclaimer: Bool = false
    // Persisted so relaunching the app returns to the tab that was last open.
    @AppStorage("last_root_tab") private var rootTabSel: String = "main"
    @ObservedObject private var duo = DuoState.shared
    @State private var pairingMessage: String? = nil
    /// Server Push printers whose script on the printer is older than this
    /// app expects — found at launch, shown as one note.
    @State private var outdatedBridges: [(name: String, version: String)] = []
    // Persisted so relaunching returns to the printer that was last swiped to.
    @AppStorage("last_printer_page") private var currentPrinterPage: Int = 0
    @State private var splitCurrentPage: Int = 0

    private var visiblePrinters: [(PrinterConfig, PrinterService)] {
        Array(zip(settings.printers, printerServices.services)).filter { $0.0.isVisible }
    }

    private var isSplitscreenActive: Bool {
        splitscreenMode && horizontalSizeClass == .regular && visiblePrinters.count >= 2
    }

    // Show the one-time "what's new" popup. Unlike the previous one this is not
    // gated on owning a U1: the Spoollink half is U1-only, but the thank-you for
    // the feedback is addressed to everyone.
    // Shows exactly once per update, then marks itself seen. Anyone who taps it
    // away too quickly finds it again under Settings › What's new.
    private let whatsNewAlwaysShow = false

    /// Reads the version marker of every Server Push printer (plain HTTP via
    /// Moonraker, no SSH). Unreachable printers and ones without the script
    /// are skipped. The note waits until no other sheet is open.
    private func checkBridgeVersions() async {
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        var found: [(name: String, version: String)] = []
        for p in settings.printers where p.pushMode == .cloudflare {
            guard let v = await paxxmakerBridgeVersion(baseURL: p.effectiveBaseURL) else { continue }
            if v.isEmpty || v.compare(paxxmakerExpectedBridgeVersion, options: .numeric) == .orderedAscending {
                found.append((p.name, v))
            }
        }
        guard !found.isEmpty else { return }
        // Not on top of the first-start sheets or the What's New popup.
        for _ in 0..<150 {
            if !(showLanguagePicker || showDisclaimer || showFirmwareNotice || showWhatsNewSL) { break }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        // Already on the way to reinstalling (What's New's button).
        guard pendingPushPrinter.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        outdatedBridges = found
    }

    private func maybeShowWhatsNew() {
        guard settings.hasCompletedOnboarding else { return }
        guard !hasSeenWhatsNewSL || whatsNewAlwaysShow else { return }
        showWhatsNewSL = true
    }

    var body: some View {
        Group {
            if !settings.hasCompletedOnboarding {
                OnboardingView(settings: settings) {
                    printerServices.update(from: settings)
                }
            } else {
                let currentConfig = visiblePrinters[safe: currentPrinterPage]?.0
                Group {
                    if printersAsTabs {
                        ScrollablePrinterTabView(
                            printers: visiblePrinters,
                            allServices: printerServices.services,
                            showNFCTab: showNFCTab,
                            showSlicerTab: showSlicerTab,
                            onSettingsSave: { printerServices.update(from: settings) }
                        )
                    } else {
                      // Phone on its side: the tabs as an upright rail on the left
                      // (as on the iPhone Duo) instead of a bar along the short edge.
                      ZStack(alignment: .trailing) {
                        TabView(selection: $rootTabSel) {
                            if isSplitscreenActive {
                                SplitscreenView(
                                    printers: visiblePrinters,
                                    allServices: printerServices.services,
                                    currentPage: $splitCurrentPage
                                )
                                // iPhone Duo: no white panel behind the side tab bar.
                                .toolbarBackground(duo.isFoldable ? .hidden : .automatic, for: .tabBar)
                                .modifier(LandscapeTabBarHidden())
                                .tabItem {
                                    Label(lz(en: "Split Screen", de: "Splitscreen", fr: "Écran partagé", es: "Pantalla dividida", pt: "Tela Dividida", it: "Schermo Diviso", zh: "分屏", tr: "Bölünmüş ekran", ru: "Разделённый экран", pl: "Podzielony ekran"),
                                          systemImage: "rectangle.split.2x1.fill")
                                }
                                .tag("main")
                            } else {
                                PrinterPagerView(
                                    printers: visiblePrinters,
                                    allServices: printerServices.services,
                                    currentPage: $currentPrinterPage
                                )
                                // iPhone Duo: no white panel behind the side tab bar —
                                // the printer colour runs through to the edge.
                                .toolbarBackground(duo.isFoldable ? .hidden : .automatic, for: .tabBar)
                                .modifier(LandscapeTabBarHidden())
                                .tabItem {
                                    Label(currentConfig?.name ?? lz(en: "Printers", de: "Drucker", fr: "Imprimantes", es: "Impresoras", pt: "Impressoras", it: "Stampanti", zh: "打印机", tr: "Yazıcılar", ru: "Принтеры", pl: "Drukarki"),
                                          systemImage: currentConfig?.type.icon ?? "printer.fill")
                                }
                                .tag("main")
                            }
                            if showNFCTab {
                                NFCView()
                                    .modifier(LandscapeTabBarHidden(lists: true, trailingFill: Color(.systemBackground)))
                                    .tabItem { Label("NFC", systemImage: "wave.3.right") }
                                    .tag("nfc")
                            }
                            if spoolmanEnabled {
                                SpoolmanView()
                                    .duoReadableWidth()
                                    .modifier(LandscapeTabBarHidden(lists: true))
                                    .tabItem { Label("Spoolman", systemImage: "record.circle.fill") }
                                    .tag("spoolman")
                            }
                            if showSlicerTab {
                                SlicerView()
                                    .duoReadableWidth()
                                    .modifier(LandscapeTabBarHidden(lists: true))
                                    .tabItem { Label(slicerTabTitle(short: true), systemImage: "cube.transparent") }
                                    .tag("slicer")
                            }
                            SettingsView(settings: settings) {
                                printerServices.update(from: settings)
                            }
                            .environmentObject(printerServices)
                            .duoReadableWidth()
                            .modifier(LandscapeTabBarHidden(lists: true))
                            .tabItem {
                                PadTabLabel(title: lz(en: "Settings", de: "Einstellungen", fr: "Paramètres", es: "Ajustes", pt: "Configurações", it: "Impostazioni", zh: "设置", tr: "Ayarlar", ru: "Настройки", pl: "Ustawienia"),
                                            systemImage: "gearshape.fill", iconOnly: landscapeSide.padNarrow)
                            }
                            .tag("settings")
                        }
                        // Over the pages (their colour runs beneath it); the
                        // pages keep clear of it (LandscapeTabBarHidden).
                        if rootPhoneLandscape {
                            RootSideRail(items: rootRailItems(currentConfig), selection: $rootTabSel)
                                .padding(.trailing, LandscapeMetrics.appRailX(landscapeSide.islandOnLeft))
                                // Measured from the screen edge, not the safe area.
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                                .ignoresSafeArea(.container, edges: .horizontal)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                      }
                      .animation(.smooth(duration: 0.3), value: landscapeSide.islandOnLeft)
                      .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                          LandscapeSide.shared.setWindow(size)
                          // The corners uncovered while turning: black, as in
                          // Apple's apps (they flashed white).
                          if let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
                             win.backgroundColor != .black { win.backgroundColor = .black }
                      }
                    }
                }
                .onAppear { printerServices.update(from: settings) }
                // Closed iPhone Duo: a tab opened for the first time gets the
                // trimmed side inset too (see DuoCoverInsets).
                .onChange(of: rootTabSel) { _, _ in
                    guard duo.isFoldable else { return }
                    DispatchQueue.main.async { DuoCoverInsets.apply() }
                }
                // "Done" after sending a slice: the printer tab with the
                // printer that got the file. (With printers as tabs,
                // ScrollablePrinterTabView does this itself.) Set again while
                // the slice sheet and the plate view are still closing.
                .onReceive(NotificationCenter.default.publisher(for: .paxxShowPrinter)) { note in
                    guard !printersAsTabs else { return }
                    let idx = (note.object as? String).flatMap { id in visiblePrinters.firstIndex { $0.0.id.uuidString == id } }
                    for delay in [0.4, 0.9, 1.5] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            if rootTabSel != "main" { rootTabSel = "main" }
                            if let idx, currentPrinterPage != idx { currentPrinterPage = idx }
                            // Split screen: scroll until that printer is in view.
                            if let idx, isSplitscreenActive {
                                let visible = max(1, min(visiblePrinters.count, UserDefaults.standard.integer(forKey: "current_splitscreen_count")))
                                let lead = min(idx, max(visiblePrinters.count - visible, 0))
                                if idx < splitCurrentPage || idx >= splitCurrentPage + visible, splitCurrentPage != lead {
                                    splitCurrentPage = lead
                                }
                            }
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                    printerServices.services.forEach { $0.writeWidgetData() }
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
        .environmentObject(langStore)
        .environmentObject(settings)
        .environmentObject(printerServices)
        // paxxmaker://connect?… from PaxxMaker-Connect's QR code, scanned with
        // the camera app: pair without typing the code.
        .onOpenURL { url in
            #if DEBUG
            // Testing aid, debug builds only (the simulator's taps are slow on
            // the iPhone Duo): paxxmaker://tab?name=main|nfc|spoolman|slicer|settings&sub=0…4
            if url.host == "tab" {
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let n = q.first(where: { $0.name == "name" })?.value { rootTabSel = n }
                if let s = q.first(where: { $0.name == "sub" })?.value.flatMap(Int.init) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NotificationCenter.default.post(name: .paxxDebugSubTab, object: s) }
                }
                return
            }
            #endif
            // paxxmaker://printer?name=… from the Live Activity: show that printer.
            if url.host == "printer" {
                let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
                let target = visiblePrinters.first { $0.0.name == name }?.0 ?? visiblePrinters.first?.0
                if let target {
                    if !printersAsTabs { rootTabSel = "main" }
                    NotificationCenter.default.post(name: .paxxShowPrinter, object: target.id.uuidString)
                }
                return
            }
            Task {
                if let msg = await ConnectPairing.handle(url) {
                    await MainActor.run { pairingMessage = msg; rootTabSel = "slicer" }
                }
            }
        }
        .alert(lz(en: "PaxxMaker-Connect", de: "PaxxMaker-Connect", fr: "PaxxMaker-Connect", es: "PaxxMaker-Connect", pt: "PaxxMaker-Connect", it: "PaxxMaker-Connect", zh: "PaxxMaker-Connect", tr: "PaxxMaker-Connect", ru: "PaxxMaker-Connect", pl: "PaxxMaker-Connect"),
               isPresented: Binding(get: { pairingMessage != nil }, set: { if !$0 { pairingMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(pairingMessage ?? "") }
        .onAppear {
            // Restored tab may no longer exist (its feature was turned off) —
            // fall back to the printer tab so the TabView isn't left blank.
            if (rootTabSel == "nfc" && !showNFCTab) || (rootTabSel == "spoolman" && !spoolmanEnabled) || (rootTabSel == "slicer" && !showSlicerTab) {
                rootTabSel = "main"
            }
            // Clamp the restored printer page if a printer was removed/hidden.
            // Only when printers are actually loaded — during the brief launch
            // window `visiblePrinters` is empty, and clamping then would wipe
            // the restored page back to 0.
            if !visiblePrinters.isEmpty && (currentPrinterPage < 0 || currentPrinterPage >= visiblePrinters.count) {
                currentPrinterPage = 0
            }
            if !hasSelectedLanguage {
                showLanguagePicker = true
            } else if !hasAcceptedDisclaimer {
                showDisclaimer = true
            } else if !hasShownFirmwareNotice {
                showFirmwareNotice = true
            } else if settings.hasCompletedOnboarding {
                maybeShowWhatsNew()
            }
        }
        // At every launch: is the Server Push script on each printer current?
        .task { await checkBridgeVersions() }
        .alert(lz(en: "Update the Server Push script", de: "Server-Push-Script aktualisieren", fr: "Mettre à jour le script Server Push", es: "Actualiza el script de Server Push", pt: "Atualize o script do Server Push", it: "Aggiorna lo script Server Push", zh: "更新服务器推送脚本", tr: "Sunucu Bildirimi betiğini güncelle", ru: "Обновите скрипт серверных push", pl: "Zaktualizuj skrypt push z serwera"),
               isPresented: Binding(get: { !outdatedBridges.isEmpty }, set: { if !$0 { outdatedBridges = [] } })) {
            Button(lz(en: "Reinstall", de: "Neu aufspielen", fr: "Réinstaller", es: "Reinstalar", pt: "Reinstalar", it: "Reinstalla", zh: "重新安装", tr: "Yeniden yükle", ru: "Переустановить", pl: "Zainstaluj ponownie")) {
                // SettingsView picks the marker up and opens that printer.
                pendingPushPrinter = outdatedBridges.first?.name ?? ""
                rootTabSel = "settings"
                outdatedBridges = []
            }
            Button(lz(en: "Later", de: "Später", fr: "Plus tard", es: "Más tarde", pt: "Mais tarde", it: "Più tardi", zh: "稍后", tr: "Sonra", ru: "Позже", pl: "Później"), role: .cancel) {}
        } message: {
            let list = outdatedBridges.map { b in
                b.version.isEmpty ? b.name : "\(b.name) (\(b.version))"
            }.joined(separator: ", ")
            let v = paxxmakerExpectedBridgeVersion
            Text(lz(en: "The script on \(list) is older than this app expects (\(v)). Reinstall it so notifications keep working and name the reason for a pause.",
                    de: "Das Script auf \(list) ist älter, als diese App erwartet (\(v)). Spiel es neu auf, damit die Mitteilungen weiter funktionieren und den Grund einer Pause nennen.",
                    fr: "Le script sur \(list) est plus ancien que ce qu'attend l'app (\(v)). Réinstalle-le pour que les notifications fonctionnent et indiquent la raison d'une pause.",
                    es: "El script en \(list) es más antiguo de lo que espera la app (\(v)). Reinstálalo para que las notificaciones sigan funcionando e indiquen el motivo de una pausa.",
                    pt: "O script em \(list) é mais antigo do que o app espera (\(v)). Reinstale-o para que as notificações continuem a funcionar e indiquem o motivo de uma pausa.",
                    it: "Lo script su \(list) è più vecchio di quanto l'app si aspetti (\(v)). Reinstallalo perché le notifiche continuino a funzionare e indichino il motivo di una pausa.",
                    zh: "\(list) 上的脚本比此应用所需的版本 (\(v)) 旧。请重新安装，以便通知正常工作并说明暂停原因。", tr: "\(list) üzerindeki betik bu uygulamanın beklediğinden daha eski (\(v)). Bildirimlerin çalışmaya devam etmesi ve bir duraklamanın nedenini belirtmesi için yeniden yükle.", ru: "Скрипт на \(list) старее, чем ожидает приложение (\(v)). Переустановите его, чтобы уведомления продолжали работать и называли причину паузы.", pl: "Skrypt na \(list) jest starszy, niż oczekuje ta aplikacja (\(v)). Zainstaluj go ponownie, aby powiadomienia nadal działały i podawały przyczynę pauzy."))
        }
        // New users reach the popup right after finishing onboarding.
        .onChange(of: settings.hasCompletedOnboarding) { _, done in
            if done && hasShownFirmwareNotice {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { maybeShowWhatsNew() }
            }
        }
        .sheet(isPresented: $showLanguagePicker) {
            LanguagePickerView(langStore: langStore) {
                hasSelectedLanguage = true
                showLanguagePicker = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if !hasAcceptedDisclaimer {
                        showDisclaimer = true
                    } else if !hasShownFirmwareNotice {
                        showFirmwareNotice = true
                    }
                }
            }
        }
        .sheet(isPresented: $showDisclaimer) {
            DisclaimerView {
                hasAcceptedDisclaimer = true
                showDisclaimer = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if !hasShownFirmwareNotice {
                        showFirmwareNotice = true
                    }
                }
            }
        }
        .sheet(isPresented: $showFirmwareNotice) {
            FirmwareNoticeView {
                hasShownFirmwareNotice = true
                showFirmwareNotice = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if settings.hasCompletedOnboarding {
                        maybeShowWhatsNew()
                    }
                }
            }
        }
        .sheet(isPresented: $showWhatsNewSL) {
            // The reinstall note only concerns printers actually on Server Push;
            // for everyone else it would be a confusing instruction.
            WhatsNewView(
                showsServerPushNote: true,    // bridge 2.3: names the printer's fault on a pause
                pushPrinterBaseURL: settings.printers.first { $0.pushMode == .cloudflare }?.effectiveBaseURL,
                spoolLinkPrinterURLs: settings.printers
                    .filter { $0.type == .snapmakerU1 && UserDefaults.standard.bool(forKey: "fw_spoollink_\($0.name)") }
                    .map(\.effectiveBaseURL),
                onOpenServerPush: {
                    // Remember which printer, switch to Settings, close the popup —
                    // SettingsView picks the marker up and opens that printer.
                    pendingPushPrinter = settings.printers.first { $0.pushMode == .cloudflare }?.name ?? ""
                    rootTabSel = "settings"
                    // Deliberately NOT marked as seen: whoever leaves through this
                    // button never reaches page two, and the request for a rating
                    // would be lost. It comes back on the next launch.
                    showWhatsNewSL = false
                }) {
                hasSeenWhatsNewSL = true; showWhatsNewSL = false
            }
        }
    }
}

// MARK: - What's New popup (slicer, colour mixing, Spoolman; then the rating page)
/// Version marker the installer writes into the notifier config — the only file
/// of a Server Push install that Moonraker serves. "" means the file exists
/// without a marker, i.e. an install from before markers existed.
func paxxmakerBridgeVersion(baseURL: String) async -> String? {
    for path in ["extended/moonraker/paxxmaker.cfg", "paxxmaker-moonraker.conf"] {
        guard let u = URL(string: "\(baseURL)/server/files/config/\(path)") else { continue }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        guard let (d, r) = try? await URLSession.shared.data(for: req),
              (r as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: d, encoding: .utf8) else { continue }
        var version = ""
        for line in text.split(separator: "\n") where line.contains("paxxmaker-version:") {
            version = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        return version
    }
    return nil
}

let paxxmakerExpectedBridgeVersion = "2.4.3"

struct WhatsNewView: View {
    var showsServerPushNote: Bool = false
    /// Base URL of the printer whose Server Push would be reinstalled — used to
    /// check whether it is outdated at all.
    var pushPrinterBaseURL: String? = nil
    /// U1 printers with SpoolLink firmware — checked for the old 4-colour hook.
    var spoolLinkPrinterURLs: [String] = []
    var onOpenServerPush: () -> Void = {}
    var onDismiss: () -> Void
    /// One of them still has the old 4-colour tracking, which SpoolLink made
    /// unnecessary — only then is the "can be removed" note shown.
    @State private var oldHookOnSpoolLink = false
    /// nil = not checked / unreachable. false means "already current" and is the
    /// only case in which the box is hidden — an unknown state still warns.
    @State private var pushOutdated: Bool? = nil
    /// Two pages: what changed, then the request for a rating. Keeping the ask
    /// on its own page means it isn't skimmed past together with the news.
    @State private var page = 1
    /// The rating page (page two): on — set to false to pause it for a release.
    static let showsRatingPage = true
    /// Drives the star wave on page two. Set once the page appears so the
    /// animation runs on arrival rather than silently before it.
    @State private var starsIn = false
    /// Heights of the text and of the button below it: the sheet is made
    /// exactly as tall as both (on the iPhone a sheet otherwise opens at
    /// nearly full height, with empty space above the text).
    @State private var textHeight: CGFloat = 0
    @State private var buttonHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // Scrolls only when the text is taller than the screen (very large
            // Dynamic Type); otherwise the sheet fits it exactly.
            ScrollView {
                currentPage
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)

            Button {
                if page == 1 && Self.showsRatingPage { withAnimation { page = 2 } } else { onDismiss() }
            } label: {
                Text(page == 1 && Self.showsRatingPage
                     ? lz(en: "Got it", de: "Verstanden", fr: "Compris", es: "Entendido", pt: "Entendi", it: "Ho capito", zh: "知道了", tr: "Anladım", ru: "Понятно", pl: "Rozumiem")
                     : "OK")
                    .fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Color.accentColor).foregroundColor(.white).cornerRadius(12)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
            .padding(.top, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonHeight = $0 }
        }
        .presentationDetents(textHeight > 0 ? [.height(textHeight + buttonHeight)] : [.medium])
        .presentationDragIndicator(.hidden)
        .task {
            // Only warn when the printer really has an older bridge. Unreachable
            // stays "unknown" and keeps the box — better one hint too many than
            // a missed reinstall.
            for raw in spoolLinkPrinterURLs where !oldHookOnSpoolLink {
                let base = raw.hasPrefix("http") ? raw : "http://\(raw)"
                guard let u = URL(string: "\(base)/printer/objects/query?gcode_macro%20_SPOOLMAN_MAP"),
                      let (d, _) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 6)),
                      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let st = (j["result"] as? [String: Any])?["status"] as? [String: Any],
                      let m = st["gcode_macro _SPOOLMAN_MAP"] as? [String: Any],
                      m["enabled"] != nil else { continue }
                await MainActor.run { oldHookOnSpoolLink = true }
            }
            guard showsServerPushNote, let base = pushPrinterBaseURL else { return }
            if let v = await paxxmakerBridgeVersion(baseURL: base) {
                // Older than this app expects (a newer bridge is fine).
                await MainActor.run { pushOutdated = v.compare(paxxmakerExpectedBridgeVersion, options: .numeric) == .orderedAscending }
            }
        }
        // Sheet height follows the content instead of filling the screen.
        .presentationSizing(.fitted)
    }

    @ViewBuilder
    private var currentPage: some View {
        if page == 1 { textBlock } else { ratingPage }
    }

    private var ratingPage: some View {
            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { i in
                        Image(systemName: "star.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(
                                LinearGradient(colors: [Color(red: 1.0, green: 0.84, blue: 0.25),
                                                        Color(red: 1.0, green: 0.65, blue: 0.0)],
                                               startPoint: .top, endPoint: .bottom))
                            .scaleEffect(starsIn ? 1 : 0.2)
                            .opacity(starsIn ? 1 : 0)
                            .offset(y: starsIn ? 0 : 18)
                            .rotationEffect(.degrees(starsIn ? 0 : -25))
                            // The stagger is what makes it read as a wave rather
                            // than five things appearing at once.
                            .animation(.spring(response: 0.45, dampingFraction: 0.55)
                                        .delay(Double(i) * 0.11), value: starsIn)
                    }
                }
                .padding(.top, 10)
                .onAppear { starsIn = true }
                Text(lz(
                    en: "If you like the app, I'd be really happy about a good App Store rating — it only takes a few seconds and means a lot.",
                    de: "Wenn dir die App gefällt, freue ich mich sehr über eine gute Bewertung im App Store — das dauert nur ein paar Sekunden, bedeutet mir aber viel.",
                    fr: "Si l'app te plaît, une bonne note sur l'App Store me ferait très plaisir — ça ne prend que quelques secondes et compte beaucoup pour moi.",
                    es: "Si te gusta la app, me alegraría mucho una buena valoración en el App Store: solo lleva unos segundos y significa mucho para mí.",
                    pt: "Se você gosta do app, ficaria muito feliz com uma boa avaliação na App Store — leva só alguns segundos e significa muito para mim.",
                    it: "Se l'app ti piace, mi farebbe molto piacere una buona recensione sull'App Store — bastano pochi secondi e per me conta tanto.",
                    zh: "如果你喜欢这款应用，欢迎在 App Store 给个好评——只需几秒钟，对我意义很大。", tr: "Uygulamayı beğendiysen App Store'da iyi bir puan beni çok mutlu eder — yalnızca birkaç saniye sürer ve çok şey ifade eder.", ru: "Если вам нравится приложение, я буду очень рад хорошей оценке в App Store — это займёт всего пару секунд и очень много для меня значит.", pl: "Jeśli podoba Ci się aplikacja, bardzo ucieszy mnie dobra ocena w App Store — to zajmie tylko kilka sekund, a wiele dla mnie znaczy."))
                    .font(.subheadline).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                // action=write-review opens the review sheet straight away
                // instead of dropping the user on the store page.
                Link(destination: URL(string: "https://apps.apple.com/app/id6770208998?action=write-review")!) {
                    Label(lz(en: "Write a review", de: "Zur App-Bewertung", fr: "Laisser un avis", es: "Escribir una valoración", pt: "Avaliar o app", it: "Scrivi una recensione", zh: "去评价", tr: "Değerlendirme yaz", ru: "Написать отзыв", pl: "Napisz recenzję"),
                          systemImage: "star.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 20)
    }

    private var textBlock: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles")
                .font(.system(size: 42)).foregroundColor(.accentColor).padding(.top, 10)
            Text(lz(en: "What's new", de: "Das ist neu", fr: "Nouveautés", es: "Novedades", pt: "Novidades", it: "Novità", zh: "新功能", tr: "Yenilikler", ru: "Что нового", pl: "Co nowego"))
                .font(.title2).bold().multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 14) {
                newsRow("storefront.fill", .indigo,
                        lz(en: "Snapmaker Space built in", de: "Snapmaker Space eingebaut", fr: "Snapmaker Space intégré", es: "Snapmaker Space integrado", pt: "Snapmaker Space integrado", it: "Snapmaker Space integrato", zh: "内置 Snapmaker Space", tr: "Snapmaker Space eklendi", ru: "Встроен Snapmaker Space", pl: "Wbudowany Snapmaker Space"),
                        lz(en: "Browse models in the slicer tab and tap \"Download 3MF\" — the project opens right in the app, sliced with the filaments in your heads.",
                           de: "Im Slicer-Tab Modelle durchstöbern und auf „Download 3MF“ tippen — das Projekt öffnet sich direkt in der App und wird mit den Filamenten in deinen Köpfen gesliced.",
                           fr: "Parcours les modèles dans l'onglet Slicer et touche « Download 3MF » — le projet s'ouvre directement dans l'app, tranché avec les filaments de tes têtes.",
                           es: "Explora modelos en la pestaña Slicer y toca «Download 3MF»: el proyecto se abre en la app y se lamina con los filamentos de tus cabezales.",
                           pt: "Explore modelos na aba Slicer e toque em “Download 3MF” — o projeto abre no app e é fatiado com os filamentos das suas cabeças.",
                           it: "Sfoglia i modelli nella scheda Slicer e tocca «Download 3MF» — il progetto si apre nell'app e viene affettato con i filamenti delle tue testine.",
                           zh: "在切片标签页浏览模型并点按“Download 3MF”——项目直接在应用中打开，并按喷头中的耗材切片。", tr: "Dilimleyici sekmesinde modellere göz at ve \"Download 3MF\"ye dokun — proje doğrudan uygulamada açılır ve kafalarındaki filamentlerle dilimlenir.", ru: "Просматривайте модели во вкладке слайсера и нажимайте \"Download 3MF\" — проект откроется прямо в приложении и будет нарезан с филаментами в ваших головках.", pl: "Przeglądaj modele w karcie slicera i stuknij \"Download 3MF\" — projekt otworzy się w aplikacji i zostanie pocięty z filamentami w Twoich głowicach."))
                newsRow("square.on.circle", .orange,
                        lz(en: "Shapes, text and part types", de: "Formen, Text und Teilarten", fr: "Formes, texte et types de pièces", es: "Formas, texto y tipos de pieza", pt: "Formas, texto e tipos de peça", it: "Forme, testo e tipi di parte", zh: "形状、文字和零件类型", tr: "Şekiller, metin ve parça türleri", ru: "Фигуры, текст и типы частей", pl: "Kształty, tekst i typy części"),
                        lz(en: "Add a cube, cylinder or text on the plate (+ → Shape or text). On a part it can be a positive part (e.g. raised letters in another colour), a negative part (hole, engraving) or a modifier — as in Orca. Needs PaxxMaker-Connect 1.8.1.",
                           de: "Würfel, Zylinder oder Text auf die Platte holen (+ → Form oder Text). Auf einem Teil wird daraus ein Positivteil (z. B. erhabene Schrift in anderer Farbe), ein Negativteil (Loch, Gravur) oder ein Modifier — wie in Orca. Braucht PaxxMaker-Connect 1.8.1.",
                           fr: "Ajoute un cube, un cylindre ou du texte sur le plateau (+ → Forme ou texte). Sur une pièce, il devient pièce positive (lettres en relief d'une autre couleur), pièce négative (trou, gravure) ou modificateur — comme dans Orca. Nécessite PaxxMaker-Connect 1.8.1.",
                           es: "Añade un cubo, cilindro o texto a la cama (+ → Forma o texto). Sobre una pieza puede ser pieza positiva (p. ej. letras en relieve de otro color), negativa (hueco, grabado) o modificador, como en Orca. Requiere PaxxMaker-Connect 1.8.1.",
                           pt: "Adicione cubo, cilindro ou texto à mesa (+ → Forma ou texto). Sobre uma peça vira peça positiva (ex.: letras em relevo de outra cor), negativa (furo, gravação) ou modificador — como no Orca. Requer PaxxMaker-Connect 1.8.1.",
                           it: "Aggiungi un cubo, un cilindro o un testo sul piano (+ → Forma o testo). Su una parte diventa parte positiva (es. lettere in rilievo di un altro colore), negativa (foro, incisione) o modificatore — come in Orca. Richiede PaxxMaker-Connect 1.8.1.",
                           zh: "在打印板上添加立方体、圆柱或文字（+ → 形状或文字）。放在零件上时可作为正零件（如另一种颜色的凸起文字）、负零件（孔、雕刻）或修改器——与 Orca 相同。需要 PaxxMaker-Connect 1.8.1。",
                           tr: "Tablaya küp, silindir veya metin ekle (+ → Şekil veya metin). Bir parçanın üstünde pozitif parça (ör. başka renkte kabartma yazı), negatif parça (delik, gravür) veya değiştirici olur — Orca'daki gibi. PaxxMaker-Connect 1.8.1 gerekir.",
                           ru: "Добавьте на стол куб, цилиндр или текст (+ → Фигура или текст). На детали это позитивная часть (например, выпуклые буквы другого цвета), негативная (отверстие, гравировка) или модификатор — как в Orca. Нужен PaxxMaker-Connect 1.8.1.",
                           pl: "Dodaj na stół sześcian, walec lub tekst (+ → Kształt lub tekst). Na części staje się częścią pozytywną (np. wypukłe litery w innym kolorze), negatywną (otwór, grawer) lub modyfikatorem — jak w Orce. Wymaga PaxxMaker-Connect 1.8.1."))
                newsRow("globe", .teal,
                        lz(en: "Three new languages", de: "Drei neue Sprachen", fr: "Trois nouvelles langues", es: "Tres idiomas nuevos", pt: "Três novos idiomas", it: "Tre nuove lingue", zh: "新增三种语言", tr: "Üç yeni dil", ru: "Три новых языка", pl: "Trzy nowe języki"),
                        lz(en: "PaxxMaker now also speaks Turkish, Russian and Polish — the app, widgets, Apple Watch and notifications. Change it under Settings → Language.",
                           de: "PaxxMaker spricht jetzt auch Türkisch, Russisch und Polnisch — App, Widgets, Apple Watch und Mitteilungen. Umstellen unter Einstellungen → Sprache.",
                           fr: "PaxxMaker parle désormais aussi turc, russe et polonais — app, widgets, Apple Watch et notifications. À changer dans Réglages → Langue.",
                           es: "PaxxMaker ahora también habla turco, ruso y polaco: app, widgets, Apple Watch y notificaciones. Cámbialo en Ajustes → Idioma.",
                           pt: "O PaxxMaker agora também fala turco, russo e polonês — app, widgets, Apple Watch e notificações. Altere em Ajustes → Idioma.",
                           it: "PaxxMaker ora parla anche turco, russo e polacco — app, widget, Apple Watch e notifiche. Cambia in Impostazioni → Lingua.",
                           zh: "PaxxMaker 现在还支持土耳其语、俄语和波兰语——应用、小组件、Apple Watch 和通知均已支持。可在设置 → 语言中更改。",
                           tr: "PaxxMaker artık Türkçe, Rusça ve Lehçe de konuşuyor — uygulama, widget'lar, Apple Watch ve bildirimler. Ayarlar → Dil altından değiştir.",
                           ru: "PaxxMaker теперь говорит также по-турецки, по-русски и по-польски — приложение, виджеты, Apple Watch и уведомления. Изменить можно в Настройки → Язык.",
                           pl: "PaxxMaker mówi teraz także po turecku, rosyjsku i polsku — aplikacja, widżety, Apple Watch i powiadomienia. Zmień w Ustawienia → Język."))
                if oldHookOnSpoolLink {
                    newsRow("trash.circle.fill", .red,
                            lz(en: "4-color tracking no longer needed", de: "4-Farben-Tracking nicht mehr nötig", fr: "Suivi 4 couleurs plus nécessaire", es: "Seguimiento 4 colores ya no necesario", pt: "Rastreamento 4 cores não é mais necessário", it: "Tracciamento 4 colori non più necessario", zh: "不再需要四色跟踪", tr: "4 renk takibi artık gerekli değil", ru: "4-цветный учёт больше не нужен", pl: "Śledzenie 4 kolorów nie jest już potrzebne"),
                            lz(en: "Your printer's firmware (SpoolLink) now deducts the filament per nozzle itself. The old 4-color tracking can be removed: tap the \"Active spool\" tile → \"Remove 4-color tracking\".",
                               de: "Die Firmware deines Druckers (SpoolLink) bucht das Filament jetzt selbst pro Düse ab. Das alte 4-Farben-Tracking kann gelöscht werden: Kachel „Aktive Spule“ antippen → „4-Farben-Tracking entfernen“.",
                               fr: "Le firmware de ton imprimante (SpoolLink) déduit désormais le filament par buse. L'ancien suivi 4 couleurs peut être retiré : tuile « Bobine active » → « Retirer le suivi 4 couleurs ».",
                               es: "El firmware de tu impresora (SpoolLink) ya descuenta el filamento por boquilla. Puedes eliminar el seguimiento 4 colores antiguo: mosaico «Bobina activa» → «Eliminar seguimiento 4 colores».",
                               pt: "O firmware da sua impressora (SpoolLink) agora desconta o filamento por bico. O rastreamento 4 cores antigo pode ser removido: bloco \"Bobina ativa\" → \"Remover rastreamento 4 cores\".",
                               it: "Il firmware della stampante (SpoolLink) ora scala il filamento per ugello da solo. Il vecchio tracciamento 4 colori si può rimuovere: riquadro «Bobina attiva» → «Rimuovi tracciamento 4 colori».",
                               zh: "打印机固件（SpoolLink）现已自行按喷嘴扣除耗材。旧的四色跟踪可以移除：点按“当前料盘”磁贴 →“移除四色跟踪”。", tr: "Yazıcının yazılımı (SpoolLink) artık filamenti nozul başına kendisi düşüyor. Eski 4 renk takibi kaldırılabilir: \"Aktif makara\" kutucuğuna dokun → \"4 renk takibini kaldır\".", ru: "Прошивка принтера (SpoolLink) теперь сама списывает филамент по каждому соплу. Старый 4-цветный учёт можно удалить: нажмите плитку \"Активная катушка\" → \"Удалить 4-цветный учёт\".", pl: "Oprogramowanie drukarki (SpoolLink) samo odlicza teraz filament dla każdej dyszy. Stare śledzenie 4 kolorów można usunąć: stuknij kafelek \"Aktywna szpula\" → \"Usuń śledzenie 4 kolorów\"."))
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 20)
    }

    private func newsRow(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline).bold()
                Text(text).font(.footnote).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Disclaimer
struct DisclaimerView: View {
    let onAccept: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: 36, height: 5)
                .padding(.top, 12)

            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(Color.blue.opacity(0.12))
                                .frame(width: 80, height: 80)
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 36))
                                .foregroundColor(.blue)
                        }
                        .padding(.top, 24)

                        Text(lz(en: "Legal Notice", de: "Rechtlicher Hinweis", fr: "Mentions légales", es: "Aviso legal", pt: "Aviso Legal", it: "Nota Legale", zh: "法律声明", tr: "Yasal Uyarı", ru: "Правовая информация", pl: "Informacja prawna"))
                            .font(.title2).bold()
                            .multilineTextAlignment(.center)

                        Text(lz(en: "Please read and accept the following before using PaxxMaker.", de: "Bitte lies und akzeptiere folgende Hinweise vor der Nutzung von PaxxMaker.", fr: "Veuillez lire et accepter les mentions suivantes avant d'utiliser PaxxMaker.", es: "Lee y acepta los siguientes avisos antes de usar PaxxMaker.", pt: "Leia e aceite o seguinte antes de usar o PaxxMaker.", it: "Leggi e accetta quanto segue prima di usare PaxxMaker.", zh: "使用 PaxxMaker 前，请阅读并接受以下内容。", tr: "PaxxMaker'ı kullanmadan önce lütfen aşağıdakileri oku ve kabul et.", ru: "Перед использованием PaxxMaker прочитайте и примите следующее.", pl: "Przed użyciem PaxxMaker przeczytaj i zaakceptuj poniższe."))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        disclaimerRow(
                            icon: "person.slash.fill", color: .blue,
                            title: lz(en: "Independent App", de: "Unabhängige App", fr: "Application indépendante", es: "Aplicación independiente", pt: "App Independente", it: "App Indipendente", zh: "独立应用", tr: "Bağımsız Uygulama", ru: "Независимое приложение", pl: "Niezależna aplikacja"),
                            text: lz(en: "PaxxMaker is an independent hobby project and is not affiliated with, endorsed by, or officially connected to Snapmaker in any way.", de: "PaxxMaker ist ein unabhängiges Hobbyprojekt und steht in keiner Verbindung zu Snapmaker. Die App ist weder von Snapmaker autorisiert noch wird sie von Snapmaker unterstützt.", fr: "PaxxMaker est un projet hobby indépendant, non affilié, approuvé ou connecté officiellement à Snapmaker de quelque manière que ce soit.", es: "PaxxMaker es un proyecto hobby independiente y no está afiliado, respaldado ni conectado oficialmente con Snapmaker de ninguna manera.", pt: "PaxxMaker é um projeto de hobby independente e não é afiliado, endossado ou oficialmente conectado à Snapmaker de forma alguma.", it: "PaxxMaker è un progetto hobbistico indipendente e non è affiliato, sponsorizzato o ufficialmente collegato a Snapmaker in alcun modo.", zh: "PaxxMaker 是一个独立的业余爱好项目，与 Snapmaker 没有任何隶属、认可或官方关联。", tr: "PaxxMaker bağımsız bir hobi projesidir ve Snapmaker ile hiçbir şekilde bağlantılı değildir, onun tarafından desteklenmemektedir veya resmi olarak ilişkili değildir.", ru: "PaxxMaker — независимый хобби-проект, который никак не связан со Snapmaker, не одобрен и официально не относится к нему.", pl: "PaxxMaker to niezależny projekt hobbystyczny, w żaden sposób niepowiązany ze Snapmaker, niepopierany przez niego ani oficjalnie z nim niezwiązany.")
                        )

                        disclaimerRow(
                            icon: "building.2.fill", color: .purple,
                            title: lz(en: "Trademark Notice", de: "Markenhinweis", fr: "Avis de marque", es: "Aviso de marca registrada", pt: "Aviso de Marca Registrada", it: "Nota sul Marchio", zh: "商标声明", tr: "Ticari Marka Bildirimi", ru: "Товарные знаки", pl: "Znaki towarowe"),
                            text: lz(en: "\"Snapmaker\" and related names are trademarks of Snapmaker Inc. These names are used solely to describe technical compatibility and do not imply any affiliation.", de: "\"Snapmaker\" und damit verbundene Namen sind Marken der Snapmaker Inc. Die Nennung dient ausschließlich der Beschreibung der technischen Kompatibilität und impliziert keinerlei Verbindung.", fr: "« Snapmaker » et les noms associés sont des marques de Snapmaker Inc. Ces noms sont utilisés uniquement pour décrire la compatibilité technique.", es: "\"Snapmaker\" y los nombres relacionados son marcas comerciales de Snapmaker Inc. Estos nombres se usan únicamente para describir la compatibilidad técnica.", pt: "\"Snapmaker\" e nomes relacionados são marcas registradas da Snapmaker Inc. Esses nomes são usados apenas para descrever a compatibilidade técnica e não implicam qualquer afiliação.", it: "\"Snapmaker\" e i nomi correlati sono marchi di Snapmaker Inc. Questi nomi sono utilizzati esclusivamente per descrivere la compatibilità tecnica e non implicano alcuna affiliazione.", zh: "\"Snapmaker\" 及相关名称是 Snapmaker Inc. 的商标。这些名称仅用于说明技术兼容性，并不意味着任何关联关系。", tr: "\"Snapmaker\" ve ilgili adlar Snapmaker Inc.'in ticari markalarıdır. Bu adlar yalnızca teknik uyumluluğu tanımlamak için kullanılır ve herhangi bir bağlantı anlamına gelmez.", ru: "\"Snapmaker\" и связанные названия являются товарными знаками Snapmaker Inc. Они используются только для описания технической совместимости и не означают какой-либо связи.", pl: "\"Snapmaker\" i powiązane nazwy są znakami towarowymi Snapmaker Inc. Są używane wyłącznie do opisu zgodności technicznej i nie oznaczają żadnego powiązania.")
                        )

                        disclaimerRow(
                            icon: "flag.2.crossed.fill", color: .green,
                            title: lz(en: "No Competition", de: "Kein Wettbewerb", fr: "Pas de concurrence", es: "Sin competencia", pt: "Sem Concorrência", it: "Nessuna Concorrenza", zh: "非竞争关系", tr: "Rekabet Yok", ru: "Не конкурент", pl: "Brak konkurencji"),
                            text: lz(en: "PaxxMaker does not compete with Snapmaker's official apps or services. It is a community tool built on the open Klipper/Moonraker API.", de: "PaxxMaker steht in keinem Wettbewerb zu offiziellen Snapmaker-Apps oder -Diensten. Die App ist ein Community-Tool auf Basis der offenen Klipper/Moonraker-API.", fr: "PaxxMaker ne concurrence pas les applications ou services officiels de Snapmaker. C'est un outil communautaire basé sur l'API ouverte Klipper/Moonraker.", es: "PaxxMaker no compite con las aplicaciones o servicios oficiales de Snapmaker. Es una herramienta comunitaria basada en la API abierta Klipper/Moonraker.", pt: "PaxxMaker não compete com os apps ou serviços oficiais da Snapmaker. É uma ferramenta da comunidade construída sobre a API aberta Klipper/Moonraker.", it: "PaxxMaker non compete con le app o i servizi ufficiali di Snapmaker. È uno strumento della community basato sull'API aperta Klipper/Moonraker.", zh: "PaxxMaker 不与 Snapmaker 的官方应用或服务竞争，它是基于开放的 Klipper/Moonraker API 构建的社区工具。", tr: "PaxxMaker, Snapmaker'ın resmi uygulamaları veya hizmetleriyle rekabet etmez. Açık Klipper/Moonraker API'si üzerine kurulmuş bir topluluk aracıdır.", ru: "PaxxMaker не конкурирует с официальными приложениями и сервисами Snapmaker. Это инструмент сообщества, построенный на открытом API Klipper/Moonraker.", pl: "PaxxMaker nie konkuruje z oficjalnymi aplikacjami ani usługami Snapmaker. To narzędzie społeczności zbudowane na otwartym API Klipper/Moonraker.")
                        )

                        disclaimerRow(
                            icon: "exclamationmark.shield.fill", color: .orange,
                            title: lz(en: "No Liability", de: "Haftungsausschluss", fr: "Absence de responsabilité", es: "Sin responsabilidad", pt: "Isenção de Responsabilidade", it: "Nessuna Responsabilità", zh: "免责声明", tr: "Sorumluluk Yok", ru: "Отказ от ответственности", pl: "Brak odpowiedzialności"),
                            text: lz(en: "Use of this app is at your own risk. The developer assumes no liability for damages, data loss, hardware damage, or any other issues arising from use of this app.", de: "Die Nutzung dieser App erfolgt auf eigene Gefahr. Der Entwickler übernimmt keine Haftung für Schäden, Datenverluste, Hardwareschäden oder sonstige Probleme, die durch die Nutzung entstehen.", fr: "L'utilisation de cette application se fait à vos propres risques. Le développeur décline toute responsabilité pour les dommages, pertes de données ou autres problèmes.", es: "El uso de esta aplicación es bajo tu propio riesgo. El desarrollador no asume responsabilidad por daños, pérdida de datos u otros problemas derivados del uso.", pt: "O uso deste app é por sua conta e risco. O desenvolvedor não assume nenhuma responsabilidade por danos, perda de dados, danos ao hardware ou quaisquer outros problemas decorrentes do uso deste app.", it: "L'uso di questa app è a proprio rischio. Lo sviluppatore non si assume alcuna responsabilità per danni, perdita di dati, danni hardware o qualsiasi altro problema derivante dall'uso di questa app.", zh: "使用本应用需自行承担风险。开发者对因使用本应用而产生的损坏、数据丢失、硬件损坏或任何其他问题概不负责。", tr: "Bu uygulamanın kullanımı kendi sorumluluğundadır. Geliştirici, bu uygulamanın kullanımından kaynaklanan hasarlar, veri kaybı, donanım hasarı veya diğer sorunlar için hiçbir sorumluluk kabul etmez.", ru: "Вы используете это приложение на свой страх и риск. Разработчик не несёт ответственности за ущерб, потерю данных, повреждение оборудования или иные проблемы, возникшие в результате использования приложения.", pl: "Korzystasz z tej aplikacji na własne ryzyko. Twórca nie ponosi odpowiedzialności za szkody, utratę danych, uszkodzenie sprzętu ani inne problemy wynikające z jej użycia.")
                        )
                    }
                    .padding(.horizontal, 4)

                    Button(action: onAccept) {
                        Text(lz(en: "Accept & Continue", de: "Akzeptieren & Weiter", fr: "Accepter & Continuer", es: "Aceptar & Continuar", pt: "Aceitar e Continuar", it: "Accetta e Continua", zh: "接受并继续", tr: "Kabul et ve devam et", ru: "Принять и продолжить", pl: "Akceptuj i kontynuuj"))
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(14)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 32)
                }
                .padding(.horizontal, 24)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled(true)
    }

    @ViewBuilder
    func disclaimerRow(icon: String, color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(color.opacity(0.12)).frame(width: 40, height: 40)
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).bold()
                Text(text).font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(14)
    }
}

// MARK: - Language Picker
struct LanguagePickerView: View {
    @ObservedObject var langStore: LanguageStore
    let onContinue: () -> Void
    @State private var selected: String

    init(langStore: LanguageStore, onContinue: @escaping () -> Void) {
        self.langStore = langStore
        self.onContinue = onContinue
        self._selected = State(initialValue: langStore.current)
    }

    let languages: [(key: String, flag: String, native: String)] = [
        ("de", "🇩🇪", "Deutsch"),
        ("en", "🇬🇧", "English"),
        ("fr", "🇫🇷", "Français"),
        ("es", "🇪🇸", "Español"),
        ("pt", "🇵🇹", "Português"),
        ("it", "🇮🇹", "Italiano"),
        ("zh", "🇨🇳", "中文"),
        ("tr", "🇹🇷", "Türkçe"),
        ("ru", "🇷🇺", "Русский"),
        ("pl", "🇵🇱", "Polski"),
    ]

    var continueLabel: String {
        switch selected {
        case "de": return "Weiter"
        case "fr": return "Continuer"
        case "es": return "Continuar"
        case "pt": return "Continuar"
        case "it": return "Continua"
        case "zh": return "继续"
        case "tr": return "Devam"
        case "ru": return "Продолжить"
        case "pl": return "Dalej"
        default:   return "Continue"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Scrollable so the whole list stays reachable at large Dynamic Type
            // sizes; the continue button is pinned below and never scrolls away.
            ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "globe")
                    .font(.system(size: 48))
                    .foregroundColor(.blue)
                    .padding(22)
                    .background(Color.blue.opacity(0.1))
                    .clipShape(Circle())
                    .padding(.top, 32)

                Text("Sprache / Language")
                    .font(.title2).bold()

                Text("Bitte wähle deine Sprache\nPlease select your language")
                    .font(.subheadline).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.bottom, 36)

            VStack(spacing: 12) {
                ForEach(languages, id: \.key) { lang in
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.15)) { selected = lang.key }
                        langStore.current = lang.key
                    }) {
                        HStack(spacing: 16) {
                            Text(lang.flag).font(.system(size: 34))
                            Text(lang.native).font(.system(size: 17, weight: .semibold))
                            Spacer()
                            if selected == lang.key {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue).font(.title3)
                            }
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(selected == lang.key ? Color.blue.opacity(0.09) : Color(.secondarySystemBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(selected == lang.key ? Color.blue.opacity(0.45) : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            }   // ScrollView

            Button(action: onContinue) {
                Text(continueLabel)
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                    .background(Color.blue).cornerRadius(14)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .interactiveDismissDisabled(true)
    }
}

// MARK: - Firmware Notice
struct FirmwareNoticeView: View {
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: 36, height: 5)
                .padding(.top, 12)

            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(Color.orange.opacity(0.12))
                                .frame(width: 80, height: 80)
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 36))
                                .foregroundColor(.orange)
                        }
                        .padding(.top, 24)

                        Text(lz(en: "Important Notice", de: "Wichtiger Hinweis", fr: "Avis important", es: "Aviso importante", pt: "Aviso Importante", it: "Avviso Importante", zh: "重要提示", tr: "Önemli Uyarı", ru: "Важное примечание", pl: "Ważna informacja"))
                            .font(.title2).bold()
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        noticeRow(
                            icon: "cpu.fill", color: .orange,
                            title: lz(en: "Custom Firmware required", de: "Custom Firmware erforderlich", fr: "Firmware personnalisé requis", es: "Firmware personalizado requerido", pt: "Firmware personalizado necessário", it: "È richiesto un firmware personalizzato", zh: "需要自定义固件", tr: "Özel yazılım gerekli", ru: "Требуется кастомная прошивка", pl: "Wymagane niestandardowe oprogramowanie"),
                            text: lz(en: "This app is designed exclusively for the Snapmaker U1 with the paxx12 custom firmware. Without this firmware the app will not work correctly or at all.", de: "Diese App ist ausschließlich für den Snapmaker U1 mit der paxx12 Custom Firmware entwickelt. Ohne diese Firmware funktioniert die App nicht korrekt oder gar nicht.", fr: "Cette application est conçue exclusivement pour le Snapmaker U1 avec le firmware personnalisé paxx12. Sans ce firmware, l'application ne fonctionnera pas correctement.", es: "Esta aplicación está diseñada exclusivamente para el Snapmaker U1 con el firmware personalizado paxx12. Sin este firmware, la aplicación no funcionará correctamente.", pt: "Este app foi projetado exclusivamente para o Snapmaker U1 com o firmware personalizado paxx12. Sem esse firmware, o app não funcionará corretamente ou não funcionará de forma alguma.", it: "Questa app è progettata esclusivamente per lo Snapmaker U1 con il firmware personalizzato paxx12. Senza questo firmware, l'app non funzionerà correttamente o non funzionerà affatto.", zh: "本应用专为搭载 paxx12 自定义固件的 Snapmaker U1 设计。没有该固件，应用将无法正常工作，甚至完全无法使用。", tr: "Bu uygulama yalnızca paxx12 özel yazılımlı Snapmaker U1 için tasarlanmıştır. Bu yazılım olmadan uygulama düzgün çalışmaz veya hiç çalışmaz.", ru: "Это приложение предназначено исключительно для Snapmaker U1 с кастомной прошивкой paxx12. Без неё приложение будет работать неправильно или не будет работать вовсе.", pl: "Ta aplikacja jest przeznaczona wyłącznie dla Snapmaker U1 z niestandardowym oprogramowaniem paxx12. Bez niego aplikacja nie będzie działać poprawnie lub wcale.")
                        )

                        noticeRow(
                            icon: "exclamationmark.shield.fill", color: .red,
                            title: lz(en: "Use at your own risk", de: "Nutzung auf eigene Gefahr", fr: "Utilisation à vos risques", es: "Uso bajo su propio riesgo", pt: "Use por sua conta e risco", it: "Usa a tuo rischio", zh: "使用风险自负", tr: "Kendi sorumluluğunda kullan", ru: "Используйте на свой страх и риск", pl: "Używasz na własne ryzyko"),
                            text: lz(en: "Custom firmware carries risks. Please inform yourself thoroughly before installation. I assume no liability for any damages or issues.", de: "Custom Firmware birgt Risiken. Bitte informiere dich vor der Installation gründlich. Ich übernehme keine Haftung für Schäden oder Probleme.", fr: "Un firmware personnalisé comporte des risques. Veuillez vous informer avant l'installation. Je décline toute responsabilité pour les dommages.", es: "El firmware personalizado conlleva riesgos. Infórmese antes de la instalación. No asumo responsabilidad por daños o problemas.", pt: "Firmware personalizado envolve riscos. Informe-se cuidadosamente antes da instalação. Não assumo nenhuma responsabilidade por quaisquer danos ou problemas.", it: "Il firmware personalizzato comporta dei rischi. Informati accuratamente prima dell'installazione. Non mi assumo alcuna responsabilità per eventuali danni o problemi.", zh: "自定义固件存在风险。安装前请仔细了解相关信息。对于由此产生的任何损坏或问题，本人概不负责。", tr: "Özel yazılım riskler taşır. Lütfen kurulumdan önce kapsamlı bilgi edin. Herhangi bir hasar veya sorun için sorumluluk kabul etmiyorum.", ru: "Кастомная прошивка связана с рисками. Тщательно изучите информацию перед установкой. Я не несу ответственности за любой ущерб или проблемы.", pl: "Niestandardowe oprogramowanie wiąże się z ryzykiem. Przed instalacją dokładnie się poinformuj. Nie ponoszę odpowiedzialności za żadne szkody ani problemy.")
                        )

                        noticeRow(
                            icon: "arrow.triangle.branch", color: .blue,
                            title: lz(en: "Installation", de: "Installation", fr: "Installation", es: "Instalación", pt: "Instalação", it: "Installazione", zh: "安装", tr: "Kurulum", ru: "Установка", pl: "Instalacja"),
                            text: lz(en: "Installation instructions and the latest firmware version can be found on GitHub.", de: "Installationsanleitung und die neueste Firmware-Version findest du auf GitHub.", fr: "Les instructions d'installation et la dernière version du firmware se trouvent sur GitHub.", es: "Las instrucciones de instalación y la última versión del firmware se encuentran en GitHub.", pt: "As instruções de instalação e a versão mais recente do firmware podem ser encontradas no GitHub.", it: "Le istruzioni di installazione e l'ultima versione del firmware sono disponibili su GitHub.", zh: "安装说明和最新固件版本可在 GitHub 上找到。", tr: "Kurulum talimatları ve en son yazılım sürümü GitHub'da bulunabilir.", ru: "Инструкции по установке и последняя версия прошивки — на GitHub.", pl: "Instrukcję instalacji i najnowszą wersję oprogramowania znajdziesz na GitHub.")
                        )
                    }
                    .padding(.horizontal, 4)

                    VStack(spacing: 12) {
                        Button(action: {
                            if let url = URL(string: "https://github.com/paxx12") {
                                UIApplication.shared.open(url)
                            }
                        }) {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.up.right.square")
                                Text("GitHub")
                            }
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color(red: 0.1, green: 0.1, blue: 0.1))
                            .cornerRadius(14)
                        }
                        .buttonStyle(.plain)

                        Button(action: onDismiss) {
                            Text(lz(en: "Understood", de: "Verstanden", fr: "Compris", es: "Entendido", pt: "Entendi", it: "Capito", zh: "知道了", tr: "Anladım", ru: "Понятно", pl: "Rozumiem"))
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.orange)
                                .foregroundColor(.white)
                                .cornerRadius(14)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, 8)

                    Button(action: {
                        if let url = URL(string: "https://github.com/paxx12") {
                            UIApplication.shared.open(url)
                        }
                    }) {
                        Text(lz(en: "Thanks for the great custom firmware", de: "Danke für die tolle custom firmware", fr: "Merci pour le super firmware personnalisé", es: "Gracias por el gran firmware personalizado", pt: "Obrigado pelo ótimo firmware personalizado", it: "Grazie per l'ottimo firmware personalizzato", zh: "感谢出色的自定义固件", tr: "Harika özel yazılım için teşekkürler", ru: "Спасибо за отличную кастомную прошивку", pl: "Dzięki za świetne niestandardowe oprogramowanie"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, 24)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled(true)
    }

    @ViewBuilder
    func noticeRow(icon: String, color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(color.opacity(0.12)).frame(width: 40, height: 40)
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).bold()
                Text(text).font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(14)
    }
}

// MARK: - OpenSpool NFC
