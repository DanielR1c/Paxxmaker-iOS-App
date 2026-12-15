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

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    var onSave: () -> Void
    @EnvironmentObject var printerServices: PrinterServicesManager
    @State private var showAddPrinter = false
    @State private var showNetworkScan = false
    /// Carries the "jump to Server Push" wish WITH the printer. A separate
    /// @State would be read stale on the first presentation — SwiftUI does not
    /// fully recompute the body when a sheet first appears, which is why this
    /// only ever worked on the second attempt.
    struct EditTarget: Identifiable {
        let printer: PrinterConfig
        var pushFirst: Bool = false
        var id: UUID { printer.id }
    }
    @State private var editingPrinter: EditTarget? = nil
    @EnvironmentObject var langStore: LanguageStore
    @State private var showAddCommand = false
    @State private var editingCommandIndex: Int? = nil
    @State private var draftCommand = CustomCommand(name: "", gcode: "")
    @State private var activeGroupID: String = "default"
    @AppStorage("show_nfc_tab") private var showNFCTab: Bool = true
    @AppStorage("show_slicer_tab") private var showSlicerTab: Bool = true
    @State private var showProgressInfo = false
    @AppStorage("show_timelapse_tab") private var showTimelapseTab: Bool = true
    @AppStorage("show_klipper_tab") private var showKlipperTab: Bool = true
    @AppStorage("show_files_tab") private var showFilesTab: Bool = true
    @AppStorage("printers_as_tabs") private var printersAsTabs: Bool = false
    @AppStorage("splitscreen_mode") private var splitscreenMode: Bool = false
    @AppStorage("expert_mode_enabled") private var expertModeEnabled: Bool = false
    @AppStorage("spoolman_enabled") private var spoolmanEnabled: Bool = false
    @AppStorage("progress_use_file") private var progressUseFile: Bool = false
    @AppStorage("spoolman_url") private var spoolmanURL: String = ""
    @State private var showResetConfirm = false
    @State private var showWhatsNewAgain = false
    /// Left behind by the popup's "Update now" button — open that printer,
    /// then clear it so it fires exactly once.
    @AppStorage("pending_push_printer") private var pendingPushPrinter: String = ""
    @Environment(\.editMode) private var editMode
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var donations = DonationManager()

    private var isIPad: Bool { horizontalSizeClass == .regular }

    /// Jump target of the popup's "Update now": open the printer whose Server
    /// Push needs reinstalling. A short delay lets the tab switch settle first —
    /// presenting a sheet while the tab is still changing drops it.
    private func openPendingPrinter() {
        let wanted = pendingPushPrinter
        guard !wanted.isEmpty,
              let printer = settings.printers.first(where: { $0.name == wanted }) else { return }
        pendingPushPrinter = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            editingPrinter = EditTarget(printer: printer, pushFirst: true)
        }
    }

    var body: some View {
        NavigationStack {
            settingsForm
                .iPadReadableColumn()
                .onAppear(perform: openPendingPrinter)
                .onChange(of: pendingPushPrinter) { _, _ in openPendingPrinter() }
                .navigationTitle(lz(en: "Settings", de: "Einstellungen", fr: "Paramètres", es: "Ajustes", pt: "Configurações", it: "Impostazioni", zh: "设置", tr: "Ayarlar", ru: "Настройки", pl: "Ustawienia"))
                .toolbar { AppEditButton() }
                .sheet(isPresented: $showAddPrinter) {
                    PrinterEditView(config: PrinterConfig(name: "", ip: "", type: .snapmakerU1)) { newPrinter in
                        settings.printers.append(newPrinter)
                        onSave()
                    }
                }
                .sheet(item: $editingPrinter) { target in
                    PrinterEditView(
                        config: target.printer,
                        scrollToPush: target.pushFirst,
                        onSave: { updated in
                            if let idx = settings.printers.firstIndex(where: { $0.id == updated.id }) {
                                settings.printers[idx] = updated
                                onSave()
                            }
                        },
                        service: printerServices.services.first(where: { $0.name == target.printer.name })
                    )
                }
                .sheet(isPresented: $showNetworkScan) {
                    NetworkScanView(settings: settings, onSave: onSave)
                }
                .sheet(isPresented: $showWhatsNewAgain) {
                    WhatsNewView(
                        showsServerPushNote: true,    // bridge 2.3: names the printer's fault on a pause
                        pushPrinterBaseURL: settings.printers.first { $0.pushMode == .cloudflare }?.effectiveBaseURL,
                        spoolLinkPrinterURLs: settings.printers
                            .filter { $0.type == .snapmakerU1 && UserDefaults.standard.bool(forKey: "fw_spoollink_\($0.name)") }
                            .map(\.effectiveBaseURL),
                        onOpenServerPush: {
                            // Opened from Settings this closure was missing, so the
                            // button did nothing at all. Here we are already in the
                            // right screen and can open the printer directly.
                            let target = settings.printers.first { $0.pushMode == .cloudflare }
                            showWhatsNewAgain = false
                            guard let target else { return }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                editingPrinter = EditTarget(printer: target, pushFirst: true)
                            }
                        }) {
                        showWhatsNewAgain = false
                    }
                }
        }
    }


    @ViewBuilder
    private var ipadSettingsDetail: some View {
        if showAddPrinter {
            PrinterEditView(
                config: PrinterConfig(name: "", ip: "", type: .snapmakerU1),
                onSave: { newPrinter in
                    settings.printers.append(newPrinter)
                    showAddPrinter = false
                    onSave()
                },
                onDismiss: { showAddPrinter = false }
            )
        } else if let target = editingPrinter {
            PrinterEditView(
                config: target.printer,
                scrollToPush: target.pushFirst,
                onSave: { updated in
                    if let idx = settings.printers.firstIndex(where: { $0.id == updated.id }) {
                        settings.printers[idx] = updated
                        onSave()
                    }
                    editingPrinter = nil
                },
                onDismiss: { editingPrinter = nil },
                service: printerServices.services.first(where: { $0.name == target.printer.name })
            )
        } else if showNetworkScan {
            NetworkScanView(
                settings: settings,
                onSave: { onSave(); showNetworkScan = false },
                onDismiss: { showNetworkScan = false }
            )
        } else {
            VStack(spacing: 16) {
                Image(systemName: "gearshape.2.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tertiary)
                Text(lz(en: "Select a setting on the left", de: "Links eine Einstellung wählen", fr: "Sélectionner un paramètre à gauche", es: "Seleccionar un ajuste a la izquierda", pt: "Selecione uma configuração à esquerda", it: "Seleziona un'impostazione a sinistra", zh: "请在左侧选择一项设置", tr: "Soldan bir ayar seç", ru: "Выберите параметр слева", pl: "Wybierz ustawienie po lewej"))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var settingsForm: some View {
        Form {
                Section(header: Text(lz(en: "Language", de: "Sprache", fr: "Langue", es: "Idioma", pt: "Idioma", it: "Lingua", zh: "语言", tr: "Dil", ru: "Язык", pl: "Język"))) {
                    HStack {
                        Image(systemName: "globe").foregroundColor(.blue).frame(width: 28)
                        Picker(lz(en: "Language", de: "Sprache", fr: "Langue", es: "Idioma", pt: "Idioma", it: "Lingua", zh: "语言", tr: "Dil", ru: "Язык", pl: "Język"), selection: $langStore.current) {
                            Text("🇬🇧 English").tag("en")
                            Text("🇩🇪 Deutsch").tag("de")
                            Text("🇫🇷 Français").tag("fr")
                            Text("🇪🇸 Español").tag("es")
                            Text("🇵🇹 Português").tag("pt")
                            Text("🇮🇹 Italiano").tag("it")
                            Text("🇨🇳 中文").tag("zh")
                            Text("🇹🇷 Türkçe").tag("tr")
                            Text("🇷🇺 Русский").tag("ru")
                            Text("🇵🇱 Polski").tag("pl")
                        }
                        .pickerStyle(.menu)
                    }
                }
                Section(header: Text(lz(en: "Display", de: "Anzeige", fr: "Affichage", es: "Visualización", pt: "Exibição", it: "Visualizzazione", zh: "显示", tr: "Görünüm", ru: "Отображение", pl: "Wyświetlanie"))) {
                    // Two honest definitions of "progress" that drift apart
                    // mid-print; let the user pick which one the app shows.
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "chart.bar.fill").foregroundColor(.orange).frame(width: 28)
                            Text(lz(en: "Progress", de: "Fortschritt", fr: "Progression", es: "Progreso", pt: "Progresso", it: "Avanzamento", zh: "进度", tr: "İlerleme", ru: "Прогресс", pl: "Postęp"))
                            // The explanation stays folded until asked for.
                            Button { withAnimation { showProgressInfo.toggle() } } label: {
                                Image(systemName: "info.circle").foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.borderless)
                            Spacer()
                            Picker("", selection: $progressUseFile) {
                                Text(lz(en: "Slicer", de: "Slicer", fr: "Slicer", es: "Slicer", pt: "Slicer", it: "Slicer", zh: "切片软件", tr: "Dilimleyici", ru: "Слайсер", pl: "Slicer")).tag(false)
                                Text(lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka")).tag(true)
                            }
                            .pickerStyle(.segmented).frame(width: 170)
                            .onChange(of: progressUseFile) { _, newValue in
                                // Tell the Watch right away; it polls the printer
                                // itself when the phone is out of reach and would
                                // otherwise keep using the old definition.
                                // The Live Activity is rendered by the widget
                                // extension, which can only read the app group.
                                UserDefaults(suiteName: "group.paxxmaker.u1")?
                                    .set(newValue, forKey: "progress_use_file")
                                if WCSession.isSupported(), WCSession.default.activationState == .activated {
                                    WCSession.default.transferUserInfo(["progressUseFile": newValue])
                                }
                            }
                        }
                        if showProgressInfo {
                        Text(progressUseFile
                             ? lz(en: "The value the printer itself shows — on its display and in the Klipper tab.",
                                  de: "Der Wert, den der Drucker selbst zeigt — auf dem Display und im Klipper-Tab.",
                                  fr: "La valeur affichée par l’imprimante elle-même — sur son écran et dans l’onglet Klipper.",
                                  es: "El valor que muestra la propia impresora: en su pantalla y en la pestaña Klipper.",
                                  pt: "O valor que a própria impressora mostra — no visor e na aba Klipper.",
                                  it: "Il valore mostrato dalla stampante stessa — sul display e nella scheda Klipper.",
                                  zh: "打印机自己显示的数值——屏幕上和 Klipper 标签页中。", tr: "Yazıcının kendisinin gösterdiği değer — ekranında ve Klipper sekmesinde.", ru: "Значение, которое показывает сам принтер — на своём экране и во вкладке Klipper.", pl: "Wartość, którą pokazuje sama drukarka — na swoim ekranie i w karcie Klipper.")
                             : lz(en: "The slicer's own estimate (M73) — the better basis for the remaining time, but it does not match the printer's display.",
                                  de: "Die Schätzung des Slicers (M73) — die bessere Grundlage für die Restzeit, stimmt aber nicht mit dem Druckerdisplay überein.",
                                  fr: "L’estimation du slicer (M73) — meilleure base pour le temps restant, mais ne correspond pas à l’écran de l’imprimante.",
                                  es: "La estimación del slicer (M73): mejor base para el tiempo restante, pero no coincide con la pantalla de la impresora.",
                                  pt: "A estimativa do slicer (M73) — melhor base para o tempo restante, mas não coincide com o visor da impressora.",
                                  it: "La stima dello slicer (M73) — base migliore per il tempo rimanente, ma non coincide con il display della stampante.",
                                  zh: "切片软件自己的估算（M73）——剩余时间的更佳依据，但与打印机屏幕不一致。", tr: "Dilimleyicinin kendi tahmini (M73) — kalan süre için daha iyi temel, ama yazıcının ekranıyla eşleşmez.", ru: "Собственная оценка слайсера (M73) — лучшая основа для оставшегося времени, но не совпадает с экраном принтера.", pl: "Własne oszacowanie slicera (M73) — lepsza podstawa dla pozostałego czasu, ale nie zgadza się z ekranem drukarki."))
                            .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    HStack {
                        Image(systemName: "rectangle.grid.1x2").foregroundColor(.indigo).frame(width: 28)
                        Toggle(lz(en: "Printers as Tabs", de: "Drucker als einzelne Tabs", fr: "Imprimantes en onglets", es: "Impresoras comme pestañas", pt: "Impressoras como Abas", it: "Stampanti come Schede", zh: "打印机以标签页显示", tr: "Yazıcılar sekme olarak", ru: "Принтеры как вкладки", pl: "Drukarki jako karty"), isOn: $printersAsTabs)
                    }
                    if isIPad {
                        HStack {
                            Image(systemName: "rectangle.split.2x1").foregroundColor(.teal).frame(width: 28)
                            Toggle(DuoState.shared.isFoldable
                                   ? lz(en: "Split Screen (unfolded)", de: "Splitscreen (aufgeklappt)", fr: "Écran partagé (déplié)", es: "Pantalla dividida (desplegado)", pt: "Tela Dividida (aberto)", it: "Schermo Diviso (aperto)", zh: "分屏（展开时）", tr: "Bölünmüş ekran (açıkken)", ru: "Разделённый экран (в разложенном виде)", pl: "Podzielony ekran (po rozłożeniu)")
                                   : lz(en: "Split Screen (iPad)", de: "Splitscreen (iPad)", fr: "Écran partagé (iPad)", es: "Pantalla dividida (iPad)", pt: "Tela Dividida (iPad)", it: "Schermo Diviso (iPad)", zh: "分屏（iPad）", tr: "Bölünmüş ekran (iPad)", ru: "Разделённый экран (iPad)", pl: "Podzielony ekran (iPad)"), isOn: $splitscreenMode)
                        }
                    }
                }
                Section(header: Text(lz(en: "Tabs", de: "Tabs", fr: "Onglets", es: "Pestañas", pt: "Abas", it: "Schede", zh: "标签页", tr: "Sekmeler", ru: "Вкладки", pl: "Karty"))) {
                    HStack {
                        Image(systemName: "wave.3.right").foregroundColor(.blue).frame(width: 28)
                        Toggle("NFC", isOn: $showNFCTab)
                    }
                    HStack {
                        Image(systemName: "cube.transparent").foregroundColor(.orange).frame(width: 28)
                        Toggle(lz(en: "PaxxMaker Slicer", de: "PaxxMaker-Slicer", fr: "PaxxMaker Slicer", es: "PaxxMaker Slicer", pt: "PaxxMaker Slicer", it: "PaxxMaker Slicer", zh: "PaxxMaker 切片", tr: "PaxxMaker Dilimleyici", ru: "PaxxMaker Slicer", pl: "PaxxMaker Slicer"), isOn: $showSlicerTab)
                    }

                    HStack {
                        Image(systemName: "record.circle.fill").foregroundColor(.pink).frame(width: 28)
                        Toggle("Spoolman", isOn: $spoolmanEnabled)
                    }
                    if spoolmanEnabled {
                        HStack {
                            Image(systemName: "network").foregroundColor(.pink).frame(width: 28)
                            TextField(lz(en: "Spoolman address e.g. 192.168.178.50:7912", de: "Spoolman-Adresse z.B. 192.168.178.50:7912", fr: "Adresse Spoolman p.ex. 192.168.178.50:7912", es: "Dirección Spoolman p.ej. 192.168.178.50:7912", pt: "Endereço Spoolman ex.: 192.168.178.50:7912", it: "Indirizzo Spoolman es. 192.168.178.50:7912", zh: "Spoolman 地址，例如 192.168.178.50:7912", tr: "Spoolman adresi örn. 192.168.178.50:7912", ru: "Адрес Spoolman, напр. 192.168.178.50:7912", pl: "Adres Spoolman, np. 192.168.178.50:7912"), text: $spoolmanURL)
                                .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                        }
                    }
                }
                Section(header: Text(lz(en: "Advanced", de: "Erweitert", fr: "Avancé", es: "Avanzado", pt: "Avançado", it: "Avanzate", zh: "高级", tr: "Gelişmiş", ru: "Дополнительно", pl: "Zaawansowane"))) {
                    // Files, Klipper and Timelapse are pages inside the printer view,
                    // not app tabs: they sit here, beside the firmware configuration.
                    // All off: the printer page has no Dashboard/Files/… bar at all.
                    HStack {
                        Image(systemName: "folder.fill").foregroundColor(.blue).frame(width: 28)
                        Toggle(lz(en: "Files", de: "Dateien", fr: "Fichiers", es: "Archivos", pt: "Arquivos", it: "File", zh: "文件", tr: "Dosyalar", ru: "Файлы", pl: "Pliki"), isOn: $showFilesTab)
                    }
                    HStack {
                        Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundColor(.green).frame(width: 28)
                        Toggle("Klipper", isOn: $showKlipperTab)
                    }
                    HStack {
                        Image(systemName: "video.badge.waveform").foregroundColor(.purple).frame(width: 28)
                        Toggle("Timelapse", isOn: $showTimelapseTab)
                    }
                    HStack {
                        Image(systemName: "lock.shield.fill").foregroundColor(.orange).frame(width: 28)
                        Toggle(lz(en: "Firmware Configuration", de: "Firmware-Konfiguration", fr: "Configuration Firmware", es: "Configuración Firmware", pt: "Configuração de Firmware", it: "Configurazione Firmware", zh: "固件配置", tr: "Yazılım Yapılandırması", ru: "Конфигурация прошивки", pl: "Konfiguracja oprogramowania"), isOn: $expertModeEnabled)
                    }
                }
                Section(header: Text(lz(en: "My Printers", de: "Meine Drucker", fr: "Mes imprimantes", es: "Mis impresoras", pt: "Minhas Impressoras", it: "Le mie Stampanti", zh: "我的打印机", tr: "Yazıcılarım", ru: "Мои принтеры", pl: "Moje drukarki"))) {
                    ForEach(settings.printers) { printer in
                        HStack(spacing: 0) {
                            Button(action: { editingPrinter = EditTarget(printer: printer) }) {
                                HStack(spacing: 12) {
                                    Image(printer.type.imageName)
                                        .resizable().scaledToFit()
                                        .frame(width: 28, height: 28)
                                        .opacity(printer.isVisible ? 1.0 : 0.35)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(printer.name).font(.subheadline).bold()
                                            .foregroundColor(printer.isVisible ? .primary : .secondary)
                                        Text(printer.connectionMode == .octoEverywhere ? printer.octoEverywhereURL : printer.ip)
                                            .font(.caption).foregroundColor(.secondary)
                                        HStack(spacing: 4) {
                                            Text(printer.type.rawValue).font(.caption2)
                                                .foregroundColor(printer.isVisible ? .blue : .secondary)
                                                .padding(.horizontal, 6).padding(.vertical, 1)
                                                .background((printer.isVisible ? Color.blue : Color.secondary).opacity(0.1))
                                                .cornerRadius(4)
                                            if printer.connectionMode == .octoEverywhere {
                                                Text("OctoEverywhere").font(.caption2).foregroundColor(.orange)
                                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                                    .background(Color.orange.opacity(0.1)).cornerRadius(4)
                                            }
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                                }
                                .padding(.vertical, 4)
                                // Make the WHOLE row tappable (Spacer gaps
                                // included), not just the rendered content.
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button(action: {
                                if let idx = settings.printers.firstIndex(where: { $0.id == printer.id }) {
                                    settings.printers[idx].isVisible.toggle()
                                    onSave()
                                }
                            }) {
                                Image(systemName: printer.isVisible ? "eye.fill" : "eye.slash.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(printer.isVisible ? .blue : .secondary)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onDelete { indices in
                        // Capture push config before removal for Cloudflare cleanup
                        let removed = indices.map { settings.printers[$0] }
                        let removedNames = removed.map { $0.name }
                        settings.printers.remove(atOffsets: indices)
                        if let defaults = UserDefaults(suiteName: "group.paxxmaker.u1"),
                           let data = defaults.data(forKey: "w_all_printers"),
                           var all = try? JSONDecoder().decode([PrinterWidgetEntryData].self, from: data) {
                            all.removeAll { removedNames.contains($0.id) }
                            if let encoded = try? JSONEncoder().encode(all) {
                                defaults.set(encoded, forKey: "w_all_printers")
                            }
                        }
                        // Clean up Cloudflare KV for push-enabled printers
                        for p in removed where p.pushMode == .cloudflare && !p.cloudflareNotifySecret.isEmpty {
                            let pid = p.name; let secret = p.cloudflareNotifySecret
                            Task {
                                await CloudflarePushService.shared.cleanupPrinter(
                                    workerURL: CloudflarePushService.workerURL,
                                    printerID: pid, secret: secret
                                )
                            }
                        }
                        for p in removed {
                            SSHCredentialStore.delete(for: p.name)
                            SSHUsernameStore.delete(for: p.name)
                        }
                        WidgetCenter.shared.reloadAllTimelines()
                        onSave()
                    }
                    .onMove { from, to in
                        settings.printers.move(fromOffsets: from, toOffset: to)
                        onSave()
                    }
                    Button(action: { showAddPrinter = true }) {
                        HStack {
                            Image(systemName: "plus.circle.fill").foregroundColor(.green)
                            Text(lz(en: "Add Printer", de: "Drucker hinzufügen", fr: "Ajouter une imprimante", es: "Agregar impresora", pt: "Adicionar Impressora", it: "Aggiungi Stampante", zh: "添加打印机", tr: "Yazıcı ekle", ru: "Добавить принтер", pl: "Dodaj drukarkę")).foregroundColor(.green)
                        }
                    }
                    Button(action: { showNetworkScan = true }) {
                        HStack {
                            Image(systemName: "magnifyingglass").foregroundColor(.blue)
                            Text(lz(en: "Search Network", de: "Im Netzwerk suchen", fr: "Chercher sur le réseau", es: "Buscar en la red", pt: "Buscar na Rede", it: "Cerca in Rete", zh: "搜索网络", tr: "Ağda ara", ru: "Поиск в сети", pl: "Szukaj w sieci")).foregroundColor(.blue)
                        }
                    }
                }
                // MARK: Custom Commands Section — one Section per tile group
                ForEach(settings.customCommandGroups) { group in
                    let groupIdx = settings.customCommandGroups.firstIndex(where: { $0.id == group.id })
                    Section(header: Text(lz(en: "My Commands / Macros", de: "Eigene Befehle / Makros", fr: "Mes commandes / Macros", es: "Mis comandos / Macros", pt: "Meus Comandos / Macros", it: "I miei Comandi / Macro", zh: "我的命令 / 宏", tr: "Komutlarım / Makrolar", ru: "Мои команды / макросы", pl: "Moje polecenia / makra"))) {
                        // Tile title — swipe left to delete the whole group
                        HStack(spacing: 8) {
                            Image(systemName: "pencil.line").foregroundColor(.secondary).frame(width: 24)
                            if let gi = groupIdx {
                                TextField(lz(en: "Tile title (optional)", de: "Kachelname (optional)", fr: "Titre de la tuile (optionnel)", es: "Título del mosaico (opcional)", pt: "Título do bloco (opcional)", it: "Titolo riquadro (opzionale)", zh: "卡片标题（可选）", tr: "Kutucuk başlığı (isteğe bağlı)", ru: "Заголовок плитки (необязательно)", pl: "Tytuł kafelka (opcjonalnie)"),
                                          text: $settings.customCommandGroups[gi].title)
                                    .font(.body)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                settings.customCommands.removeAll { $0.groupID == group.id }
                                settings.customCommandGroups.removeAll { $0.id == group.id }
                            } label: {
                                Label(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
                            }
                        }
                        // Commands in this group
                        let enumerated = Array(settings.customCommands.enumerated().filter { $0.element.groupID == group.id })
                        ForEach(enumerated, id: \.element.id) { idx, cmd in
                            Button(action: {
                                draftCommand = cmd
                                editingCommandIndex = idx
                                activeGroupID = group.id
                                showAddCommand = true
                            }) {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 7).fill(cmd.color).frame(width: 30, height: 30)
                                        Image(systemName: cmd.sfSymbol.isEmpty ? "terminal.fill" : cmd.sfSymbol)
                                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cmd.name).font(.body).foregroundColor(.primary)
                                        Text(cmd.gcode).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                                        Text(cmd.printerTarget.label).font(.caption2).foregroundColor(.secondary.opacity(0.7))
                                    }
                                    Spacer()
                                    Image(systemName: "pencil").font(.caption).foregroundColor(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            let globalIndices = offsets.map { enumerated[$0].offset }
                            settings.customCommands.remove(atOffsets: IndexSet(globalIndices))
                        }
                        Button(action: {
                            draftCommand = CustomCommand(name: "", gcode: "", printerTarget: .both, groupID: group.id)
                            editingCommandIndex = nil
                            activeGroupID = group.id
                            showAddCommand = true
                        }) {
                            HStack {
                                Image(systemName: "plus.circle.fill").foregroundColor(.purple)
                                Text(lz(en: "Add Command", de: "Befehl hinzufügen", fr: "Ajouter une commande", es: "Agregar comando", pt: "Adicionar Comando", it: "Aggiungi Comando", zh: "添加命令", tr: "Komut ekle", ru: "Добавить команду", pl: "Dodaj polecenie")).foregroundColor(.purple)
                            }
                        }
                    }
                }
                // Add another tile button
                Section {
                    Button(action: {
                        let newGroup = CustomCommandGroup()
                        settings.customCommandGroups.append(newGroup)
                    }) {
                        HStack {
                            Image(systemName: "plus.circle.fill").foregroundColor(.purple)
                            Text(lz(en: "Add another Tile", de: "Weitere Kachel hinzufügen", fr: "Ajouter une autre tuile", es: "Agregar otro mosaico", pt: "Adicionar outro bloco", it: "Aggiungi un altro riquadro", zh: "添加另一个卡片", tr: "Başka bir kutucuk ekle", ru: "Добавить ещё плитку", pl: "Dodaj kolejny kafelek")).foregroundColor(.purple)
                        }
                    }
                }
                .sheet(isPresented: $showAddCommand) {
                    CommandEditorSheet(
                        command: $draftCommand,
                        isNew: editingCommandIndex == nil,
                        onSave: {
                            let trimmed = CustomCommand(
                                id: draftCommand.id,
                                name: draftCommand.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                gcode: draftCommand.gcode.trimmingCharacters(in: .whitespacesAndNewlines),
                                printerTarget: draftCommand.printerTarget,
                                colorHex: draftCommand.colorHex,
                                sfSymbol: draftCommand.sfSymbol,
                                groupID: draftCommand.groupID
                            )
                            if let idx = editingCommandIndex {
                                settings.customCommands[idx] = trimmed
                            } else {
                                settings.customCommands.append(trimmed)
                            }
                            showAddCommand = false
                        },
                        onCancel: { showAddCommand = false }
                    )
                }

                // MARK: Donation Section
                Section(
                    header: Label(lz(en: "Support the App", de: "App unterstützen", fr: "Soutenir l'app", es: "Apoyar la app", pt: "Apoiar o App", it: "Supporta l'App", zh: "支持本应用", tr: "Uygulamayı destekle", ru: "Поддержать приложение", pl: "Wesprzyj aplikację"), systemImage: "heart.fill")
                        .foregroundStyle(.red),
                    footer: Text(lz(en: "PaxxMaker is a hobby project. A small tip helps cover the running costs and keeps development alive. I'm always open to suggestions and feedback — just send me a message!\n\nSubscriptions auto-renew unless cancelled at least 24 hours before the end of the current period. Manage or cancel in your Apple ID settings.", de: "PaxxMaker ist ein Hobbyprojekt. Eine kleine Spende hilft, die Eigenkosten zu decken und die Weiterentwicklung zu ermöglichen. Für Anregungen und Verbesserungsvorschläge bin ich jederzeit offen – schreib mir einfach!\n\nAbonnements verlängern sich automatisch, sofern sie nicht mindestens 24 Stunden vor Ende des aktuellen Zeitraums gekündigt werden. Verwalten oder kündigen in den Apple-ID-Einstellungen.", fr: "PaxxMaker est un projet hobby. Un petit pourboire aide à couvrir les coûts. Je suis toujours ouvert aux suggestions — écrivez-moi !\n\nLes abonnements se renouvellent automatiquement sauf annulation au moins 24 heures avant la fin de la période en cours. Gérez ou annulez dans les réglages de votre identifiant Apple.", es: "PaxxMaker es un proyecto hobby. Una propina ayuda a cubrir los costes. ¡Estoy abierto a sugerencias — escríbeme!\n\nLas suscripciones se renuevan automáticamente a menos que se cancelen al menos 24 horas antes del final del período actual. Gestiona o cancela en los ajustes de tu ID de Apple.", pt: "PaxxMaker é um projeto de hobby. Uma pequena contribuição ajuda a cobrir os custos operacionais e mantém o desenvolvimento vivo. Estou sempre aberto a sugestões e feedback — é só me enviar uma mensagem!\n\nAs assinaturas são renovadas automaticamente, a menos que sejam canceladas pelo menos 24 horas antes do fim do período atual. Gerencie ou cancele nas configurações da sua Apple ID.", it: "PaxxMaker è un progetto hobbistico. Un piccolo contributo aiuta a coprire i costi di gestione e mantiene vivo lo sviluppo. Sono sempre aperto a suggerimenti e feedback — scrivimi pure un messaggio!\n\nGli abbonamenti si rinnovano automaticamente a meno che non vengano annullati almeno 24 ore prima della fine del periodo corrente. Gestisci o annulla nelle impostazioni del tuo ID Apple.", zh: "PaxxMaker 是一个业余爱好项目。一点小小的赞助有助于支付运行成本，让开发得以持续。我随时欢迎建议和反馈——请随时给我留言！\n\n订阅会自动续订，除非在当前订阅周期结束前至少 24 小时取消。您可以在 Apple ID 设置中管理或取消订阅。", tr: "PaxxMaker bir hobi projesidir. Küçük bir bahşiş işletme maliyetlerini karşılamaya yardımcı olur ve geliştirmeyi sürdürür. Önerilere ve geri bildirimlere her zaman açığım — bana bir mesaj göndermen yeterli!\n\nAbonelikler, mevcut dönemin bitiminden en az 24 saat önce iptal edilmedikçe otomatik olarak yenilenir. Apple Kimliği ayarlarından yönet veya iptal et.", ru: "PaxxMaker — хобби-проект. Небольшие чаевые помогают покрывать текущие расходы и поддерживают разработку. Я всегда открыт для предложений и отзывов — просто напишите мне!\n\nПодписки продлеваются автоматически, если не отменить их минимум за 24 часа до конца текущего периода. Управлять подпиской или отменить её можно в настройках Apple ID.", pl: "PaxxMaker to projekt hobbystyczny. Mały napiwek pomaga pokryć bieżące koszty i utrzymać rozwój. Zawsze chętnie przyjmuję sugestie i opinie — po prostu napisz do mnie!\n\nSubskrypcje odnawiają się automatycznie, jeśli nie zostaną anulowane co najmniej 24 godziny przed końcem bieżącego okresu. Zarządzaj nimi lub anuluj je w ustawieniach Apple ID."))
                ) {
                    if donations.purchaseSuccess || donations.isSubscribed {
                        Label(lz(en: "Thank you for your support!", de: "Danke für deine Unterstützung!", fr: "Merci pour ton soutien !", es: "¡Gracias por tu apoyo!", pt: "Obrigado pelo seu apoio!", it: "Grazie per il tuo supporto!", zh: "感谢您的支持！", tr: "Desteğin için teşekkürler!", ru: "Спасибо за поддержку!", pl: "Dziękuję za wsparcie!"),
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }

                    if donations.isSubscribed {
                        Link(destination: URL(string: "https://apps.apple.com/account/subscriptions")!) {
                            Label(lz(en: "Manage Subscription", de: "Abonnement verwalten", fr: "Gérer l'abonnement", es: "Gestionar suscripción", pt: "Gerenciar Assinatura", it: "Gestisci Abbonamento", zh: "管理订阅", tr: "Aboneliği yönet", ru: "Управлять подпиской", pl: "Zarządzaj subskrypcją"),
                                  systemImage: "arrow.up.right.square")
                                .font(.subheadline)
                                .foregroundStyle(.blue)
                        }
                    }

                    if !donations.hasProducts && !donations.didFinishLoading {
                        HStack {
                            ProgressView().scaleEffect(0.8)
                            Text(lz(en: "Loading…", de: "Laden…", fr: "Chargement…", es: "Cargando…", pt: "Carregando…", it: "Caricamento…", zh: "加载中…", tr: "Yükleniyor…", ru: "Загрузка…", pl: "Ładowanie…"))
                                .foregroundStyle(.secondary)
                                .font(.subheadline)
                        }
                        .onAppear { Task { await donations.load() } }
                    } else if !donations.hasProducts && donations.didFinishLoading {
                        Text(lz(en: "In-App Purchases are currently unavailable.", de: "In-App-Käufe sind derzeit nicht verfügbar.", fr: "Les achats intégrés ne sont pas disponibles.", es: "Las compras no están disponibles.", pt: "As compras no app estão indisponíveis no momento.", it: "Gli acquisti in-app non sono al momento disponibili.", zh: "应用内购买当前不可用。", tr: "Uygulama içi satın almalar şu anda kullanılamıyor.", ru: "Встроенные покупки сейчас недоступны.", pl: "Zakupy w aplikacji są obecnie niedostępne."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        if donations.onetimeSmallProduct != nil || donations.onetimeLargeProduct != nil {
                            HStack(spacing: 12) {
                                if let small = donations.onetimeSmallProduct {
                                    Button {
                                        Task { await donations.purchase(small) }
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: "heart.fill")
                                                .font(.title3)
                                                .foregroundStyle(.red)
                                            Text(small.displayPrice)
                                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                            Text(lz(en: "Small Support", de: "Kleine Spende", fr: "Petit soutien", es: "Pequeño apoyo", pt: "Apoio Pequeno", it: "Supporto Piccolo", zh: "小额支持", tr: "Küçük destek", ru: "Небольшая поддержка", pl: "Małe wsparcie"))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                        .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(donations.isPurchasing)
                                }
                                if let large = donations.onetimeLargeProduct {
                                    Button {
                                        Task { await donations.purchase(large) }
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: "heart.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(.pink)
                                            Text(large.displayPrice)
                                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                            Text(lz(en: "Large Support", de: "Große Spende", fr: "Grand soutien", es: "Gran apoyo", pt: "Apoio Grande", it: "Supporto Grande", zh: "大额支持", tr: "Büyük destek", ru: "Большая поддержка", pl: "Duże wsparcie"))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(Color.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                        .foregroundStyle(.pink)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(donations.isPurchasing)
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        if let monthly = donations.monthlyProduct {
                            Button {
                                Task { await donations.purchase(monthly) }
                            } label: {
                                HStack {
                                    Image(systemName: "heart.circle.fill")
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(lz(en: "Monthly Supporter", de: "Monatlicher Unterstützer", fr: "Soutien mensuel", es: "Apoyo mensual", pt: "Apoiador Mensal", it: "Sostenitore Mensile", zh: "月度支持者", tr: "Aylık destekçi", ru: "Ежемесячная поддержка", pl: "Wsparcie miesięczne"))
                                            .font(.subheadline.weight(.semibold))
                                        Text(lz(en: "\(monthly.displayPrice)/month", de: "\(monthly.displayPrice)/Monat", fr: "\(monthly.displayPrice)/mois", es: "\(monthly.displayPrice)/mes", pt: "\(monthly.displayPrice)/mês", it: "\(monthly.displayPrice)/mese", zh: "\(monthly.displayPrice)/月", tr: "\(monthly.displayPrice)/ay", ru: "\(monthly.displayPrice)/месяц", pl: "\(monthly.displayPrice)/miesiąc"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if donations.activeSubscriptionID == DonationManager.monthlyID {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    } else {
                                        Text(donations.activeSubscriptionID == DonationManager.annualID
                                             ? lz(en: "Switch", de: "Wechseln", fr: "Changer", es: "Cambiar", pt: "Trocar", it: "Cambia", zh: "切换", tr: "Değiştir", ru: "Сменить", pl: "Zmień")
                                             : lz(en: "Subscribe", de: "Abonnieren", fr: "S'abonner", es: "Suscribirse", pt: "Assinar", it: "Abbonati", zh: "订阅", tr: "Abone ol", ru: "Подписаться", pl: "Subskrybuj"))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(.orange, in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(donations.isPurchasing || donations.activeSubscriptionID == DonationManager.monthlyID)
                        }

                        if let annual = donations.annualProduct {
                            Button {
                                Task { await donations.purchase(annual) }
                            } label: {
                                HStack {
                                    Image(systemName: "star.circle.fill")
                                        .foregroundStyle(.yellow)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(lz(en: "Annual Supporter", de: "Jährlicher Unterstützer", fr: "Soutien annuel", es: "Apoyo anual", pt: "Apoiador Anual", it: "Sostenitore Annuale", zh: "年度支持者", tr: "Yıllık destekçi", ru: "Ежегодная поддержка", pl: "Wsparcie roczne"))
                                            .font(.subheadline.weight(.semibold))
                                        Text(lz(en: "\(annual.displayPrice)/year", de: "\(annual.displayPrice)/Jahr", fr: "\(annual.displayPrice)/an", es: "\(annual.displayPrice)/año", pt: "\(annual.displayPrice)/ano", it: "\(annual.displayPrice)/anno", zh: "\(annual.displayPrice)/年", tr: "\(annual.displayPrice)/yıl", ru: "\(annual.displayPrice)/год", pl: "\(annual.displayPrice)/rok"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if donations.activeSubscriptionID == DonationManager.annualID {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    } else {
                                        Text(donations.activeSubscriptionID == DonationManager.monthlyID
                                             ? lz(en: "Switch", de: "Wechseln", fr: "Changer", es: "Cambiar", pt: "Trocar", it: "Cambia", zh: "切换", tr: "Değiştir", ru: "Сменить", pl: "Zmień")
                                             : lz(en: "Subscribe", de: "Abonnieren", fr: "S'abonner", es: "Suscribirse", pt: "Assinar", it: "Abbonati", zh: "订阅", tr: "Abone ol", ru: "Подписаться", pl: "Subskrybuj"))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(.yellow, in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(donations.isPurchasing || donations.activeSubscriptionID == DonationManager.annualID)
                        }
                    }
                    if let err = donations.errorMessage {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                    // Feedback row
                    Link(destination: URL(string: "mailto:paxxmaker@gmx.de")!) {
                        Label(lz(en: "Send Feedback / Suggestions", de: "Feedback & Anregungen senden", fr: "Envoyer des suggestions", es: "Enviar sugerencias", pt: "Enviar Feedback / Sugestões", it: "Invia Feedback / Suggerimenti", zh: "发送反馈/建议", tr: "Geri bildirim / öneri gönder", ru: "Отправить отзыв / предложение", pl: "Wyślij opinię / sugestię"),
                              systemImage: "envelope.fill")
                            .foregroundStyle(.blue)
                    }

                    Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                        Label(lz(en: "Terms of Use (EULA)", de: "Nutzungsbedingungen (EULA)", fr: "Conditions d'utilisation (EULA)", es: "Términos de uso (EULA)", pt: "Termos de Uso (EULA)", it: "Termini di Utilizzo (EULA)", zh: "使用条款（EULA）", tr: "Kullanım Koşulları (EULA)", ru: "Условия использования (EULA)", pl: "Warunki korzystania (EULA)"),
                              systemImage: "doc.text")
                            .foregroundStyle(.secondary)
                            .font(.footnote)
                    }

                    Link(destination: URL(string: "https://github.com/DanielR1c/paxxmaker-privacy/blob/main/Privacy%20Policy%20%E2%80%93%20PaxxMaker%20U1.md")!) {
                        Label(lz(en: "Privacy Policy", de: "Datenschutz", fr: "Politique de confidentialité", es: "Política de privacidad", pt: "Política de Privacidade", it: "Informativa sulla Privacy", zh: "隐私政策", tr: "Gizlilik Politikası", ru: "Политика конфиденциальности", pl: "Polityka prywatności"),
                              systemImage: "hand.raised")
                            .foregroundStyle(.secondary)
                            .font(.footnote)
                    }
                }

                // Above Reset so anyone who dismissed the popup too quickly can
                // read it again — it carries setup steps, not just news.
                Section {
                    Button { showWhatsNewAgain = true } label: {
                        HStack {
                            Image(systemName: "sparkles").foregroundColor(.orange).frame(width: 28)
                            Text(lz(en: "What's new", de: "Das ist neu", fr: "Nouveautés", es: "Novedades", pt: "Novidades", it: "Novità", zh: "新功能", tr: "Yenilikler", ru: "Что нового", pl: "Co nowego"))
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text(lz(en: "Reset", de: "Zurücksetzen", fr: "Réinitialiser", es: "Restablecer", pt: "Redefinir", it: "Ripristina", zh: "重置", tr: "Sıfırla", ru: "Сброс", pl: "Resetuj"))) {
                    Button(action: { showResetConfirm = true }) {
                        HStack {
                            Image(systemName: "arrow.counterclockwise").foregroundColor(.red)
                            Text(lz(en: "Reset Setup", de: "Einrichtung zurücksetzen", fr: "Réinitialiser la configuration", es: "Restablecer configuración", pt: "Redefinir Configuração", it: "Ripristina Configurazione", zh: "重置设置", tr: "Kurulumu sıfırla", ru: "Сбросить настройку", pl: "Zresetuj konfigurację")).foregroundColor(.red)
                        }
                    }
                    .confirmationDialog(
                        lz(en: "Reset Setup?", de: "Einrichtung zurücksetzen?", fr: "Réinitialiser la configuration ?", es: "¿Restablecer configuración?", pt: "Redefinir configuração?", it: "Ripristinare la configurazione?", zh: "重置设置？", tr: "Kurulum sıfırlansın mı?", ru: "Сбросить настройку?", pl: "Zresetować konfigurację?"),
                        isPresented: $showResetConfirm, titleVisibility: .visible
                    ) {
                        Button(lz(en: "Reset", de: "Zurücksetzen", fr: "Réinitialiser", es: "Restablecer", pt: "Redefinir", it: "Ripristina", zh: "重置", tr: "Sıfırla", ru: "Сброс", pl: "Resetuj"),
                               role: .destructive) {
                            let keysToRemove = [
                                "printers_config", "custom_commands", "custom_command_groups",
                                "custom_tile_title", "dashboard_tile_order", "hidden_tiles",
                                "selected_plate", "app_theme_color", "selected_printer_index",
                                "has_completed_onboarding", "has_shown_firmware_notice",
                                "has_accepted_disclaimer", "has_selected_language", "expert_mode_enabled",
                                "show_nfc_tab", "printers_as_tabs"
                            ]
                            for key in keysToRemove {
                                UserDefaults.standard.removeObject(forKey: key)
                            }
                            if let defaults = UserDefaults(suiteName: "group.paxxmaker.u1") {
                                defaults.removeObject(forKey: "w_all_printers")
                                defaults.removeObject(forKey: "watch_all_printers")
                                defaults.removeObject(forKey: "watch_complication")
                                defaults.removeObject(forKey: "watch_printer_configs")
                            }
                            WidgetCenter.shared.reloadAllTimelines()
                            settings.printers = []
                            settings.customCommands = []
                            settings.customCommandGroups = [CustomCommandGroup(id: "default", title: "")]
                            settings.hasCompletedOnboarding = false
                        }
                        Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
                    } message: {
                        Text(lz(en: "All printers and settings will be permanently deleted. This cannot be undone.", de: "Alle Drucker und Einstellungen werden unwiderruflich gelöscht.", fr: "Toutes les imprimantes et tous les réglages seront définitivement supprimés.", es: "Todas las impresoras y ajustes se eliminarán de forma permanente.", pt: "Todas as impressoras e configurações serão excluídas permanentemente. Isso não pode ser desfeito.", it: "Tutte le stampanti e le impostazioni verranno eliminate permanentemente. Questa azione non può essere annullata.", zh: "所有打印机和设置将被永久删除，且无法撤销。", tr: "Tüm yazıcılar ve ayarlar kalıcı olarak silinecek. Bu geri alınamaz.", ru: "Все принтеры и настройки будут безвозвратно удалены. Это нельзя отменить.", pl: "Wszystkie drukarki i ustawienia zostaną trwale usunięte. Tego nie można cofnąć."))
                    }
                }

                Section(header: Text(lz(en: "Legal", de: "Rechtliches", fr: "Mentions légales", es: "Legal", pt: "Jurídico", it: "Note legali", zh: "法律", tr: "Yasal", ru: "Правовая информация", pl: "Informacje prawne"))) {
                    NavigationLink {
                        OpenSourceLicensesView()
                    } label: {
                        HStack {
                            Image(systemName: "doc.text").foregroundColor(.secondary).frame(width: 28)
                            Text(lz(en: "Open Source Licenses", de: "Open-Source-Lizenzen", fr: "Licences open source", es: "Licencias de código abierto", pt: "Licenças de código aberto", it: "Licenze open source", zh: "开源许可", tr: "Açık kaynak lisansları", ru: "Лицензии открытого ПО", pl: "Licencje open source"))
                        }
                    }
                    if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                        HStack {
                            Text(lz(en: "Version", de: "Version", fr: "Version", es: "Versión", pt: "Versão", it: "Versione", zh: "版本", tr: "Sürüm", ru: "Версия", pl: "Wersja")).foregroundColor(.secondary)
                            Spacer()
                            Text(v).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
}
