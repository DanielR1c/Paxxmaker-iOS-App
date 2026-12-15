import SwiftUI
import Combine

// MARK: - 3MF projects: open, slice with what is loaded, fine-tune, print
//
// A finished slicer project (e.g. the "Download 3MF" of Snapmaker Space) has
// model, painting, plate and every setting in it. Nothing is arranged on the
// phone: PaxxMaker-Connect slices the file as it is with Snapmaker Orca — only
// the filaments are replaced by what is really loaded in the heads (colour and
// material, so the temperatures fit). Afterwards a few settings can be changed
// and the file sliced again.

/// What Connect read out of an uploaded project.
struct ProjectInfo: Decodable {
    struct Filament: Decodable { var colour: String; var type: String; var profile: String }
    var project: String
    var usable: Bool
    var reason: String?
    var slicer_ok: Bool?
    var creator: String?
    var printer_model: String?
    var printer_profile: String?
    var process: String?
    var plates: Int?
    var filaments: [Filament]
    var enable_support: String?
    var sparse_infill_density: String?
    var wall_loops: String?
    var mixing: Bool?
    /// Snapmaker Orca's recipes of the mixed colours (see ProjectPrint+Mixing).
    var mixed_definitions: String?
    var thumbnail: String?
    /// A project made for another printer that Connect switches to the U1.
    var converted: Bool?
    var source_printer: String?
    var layer_height: String?
    var nozzle: String?
    /// Projects with several plates: each with its name and picture.
    struct Plate: Decodable { var index: Int; var name: String?; var objects: Int?; var thumbnail: String?; var used: [Int]? }
    var plate_list: [Plate]?
    /// The project's filaments that are really printed (0-based).
    var used_filaments: [Int]?
}

struct ProjectPrintView: View {
    let data: Data
    let fileName: String
    let printer: PrinterConfig
    @EnvironmentObject var printerServices: PrinterServicesManager
    @Environment(\.dismiss) var dismiss
    @AppStorage("app_language") var appLanguage: String = "en"

    /// ready: read and set up, not sliced yet — slicing waits for the button.
    enum Phase: Equatable { case reading, ready, slicing, done, failed(String), unsupported(String) }
    /// The slice running now, and its job on the computer (stopped when outdated).
    @State var sliceTask: Task<Void, Never>? = nil
    @State var restartTask: Task<Void, Never>? = nil
    @State var runningJob: String? = nil
    /// The explanations live behind "?" and "ⓘ" — the page itself stays clean.
    enum HelpTopic: String, Identifiable { case colours, converted; var id: String { rawValue } }
    @State var help: HelpTopic? = nil
    @State var phase: Phase = .reading
    @State var info: ProjectInfo? = nil
    @State var thumb: UIImage? = nil
    /// The plate pictures repainted in the printed colours (plate → picture).
    @State var recoloured: [Int: UIImage] = [:]
    @State var presets: [SlicerProfiles.Preset] = []
    /// Profile per project filament (= per head); "" keeps the project's own.
    @State var chosen: [String] = []
    /// Which head prints each of the project's filaments (slot → head 0…3).
    /// As in the project until changed — by hand or "Assign by colour".
    @State var headOf: [Int] = []
    /// The slot whose head is being picked.
    @State var headPick: HeadIndex? = nil
    /// Heads that just moved, highlighted for a moment.
    @State var moved: Set<Int> = []
    /// The row a head is being dragged over.
    @State var dropTarget: Int? = nil
    /// The head being dragged and where the finger is (in "paxxAssign").
    /// Own gesture instead of .draggable: in a List the system lifts the
    /// whole cell, not the chip.
    @State var dragHead: Int? = nil
    @State var dragPoint: CGPoint? = nil
    @State var rowFrames: [Int: CGRect] = [:]
    @GestureState var dragging = false
    /// The first project shows once how heads are moved: a short tip and a
    /// wiggle of the first head. Gone after the first drag (or ✕).
    @AppStorage("head_drag_tip_done") var dragTipDone = false
    @State var wiggle = 0
    /// "Already the best match" after the button changed nothing.
    @State var assignNote: String? = nil
    @Namespace var headSpace
    /// Heads whose profile the user picked himself — they are not re-matched
    /// when the printer reports another filament.
    @State var manual: [Bool] = []
    /// A colour set for a head here (hex without #); "" follows the printer.
    @State var colourOverride: [String] = []
    /// What the printer had loaded when last looked at (see `followPrinter`).
    @State var liveKey = ""
    /// Where the filament profiles come from ("orca" / "snapmaker_orca") — the
    /// same choice as in the STL slicer; the slicing itself is Snapmaker Orca's.
    @State var sources: [String] = []
    /// Version of PaxxMaker-Connect on the computer (for update hints).
    @State var connectVersion: String? = nil
    /// Where a profile without a colour of its own finds one: the filaments
    /// in Spoolman, and the profiles of the other slicer (by name).
    @State var spoolmanFilaments: [SpoolmanFilament] = []
    @State var otherPresets: [SlicerProfiles.Preset] = []
    @State var sourceNames: [String: String] = [:]
    @State var source = ""
    struct HeadIndex: Identifiable { let id: Int }
    /// The head whose colour is being picked.
    @State var colourEdit: HeadIndex? = nil
    @State var job: SliceJob? = nil
    @State var progress = 0.0
    @State var gcode: Data? = nil
    @State var showPreview = false
    @State var busy = false
    @State var sent: Bool? = nil          // true = started, false = only sent
    @State var sendError: String? = nil
    @State var askPrint = false
    // Fine tuning — the project's own values until changed.
    @State var support = false
    @State var infill = 15
    @State var walls = 2
    /// Layer height in mm, the project's own until changed.
    @State var layer = 0.2
    /// The plate sliced (projects with several plates).
    @State var plate = 1
    /// The project's own picture (plate 1), kept for switching back.
    @State var plateThumbs: [Int: UIImage] = [:]
    /// What the last slice was made with; a difference offers "slice again".
    @State var slicedKey = ""
    /// The colours the last slice was made with (preview and result show these).
    @State var slicedColours: [String] = []
    /// What each head was sliced for ("eSun PETG"), for the preview's legend.
    @State var slicedLabels: [String] = []

    var sourceName: String { sourceNames[source] ?? (source == "orca" ? "OrcaSlicer" : "Snapmaker Orca") }
    var svc: PrinterService? { printerServices.services.first { $0.name == printer.name } }
    var slots: Int { info?.filaments.count ?? 0 }
    /// More filaments than heads (a project spread over plates): each plate
    /// gets heads only for the colours it prints, -1 for the rest, and two
    /// colours may share a head.
    var wide: Bool { slots > 4 }
    /// The plate prints more colours than there are heads: some share one.
    var sharing: Bool { wide && shown.count > 4 }

    /// The filaments printed on the chosen plate — a project may carry
    /// colours no part uses; those are not shown.
    var shown: [Int] {
        let used = info?.plate_list?.first { $0.index == plate }?.used ?? info?.used_filaments
        let list = (used ?? Array(0..<slots)).filter { $0 < slots }
        return list.isEmpty ? Array(0..<slots) : list
    }

    var tuneKey: String {
        "\(plate)|\(support)|\(infill)|\(walls)|\(layer)|\(source)|\(headOf)|" + chosen.joined(separator: "|") + "|" + (0..<slots).map { colour($0) }.joined(separator: "|")
    }
    var changed: Bool { phase == .done && tuneKey != slicedKey }

    /// The project is readable (not refused, not failed while reading).
    private var ready: Bool {
        if case .unsupported = phase { return false }
        return info != nil
    }

    var body: some View {
        NavigationStack {
            // A wide page (iPad) shows two columns: the project and its colours
            // on the left, settings and slicing on the right. Narrow, one list.
            GeometryReader { g in
                if g.size.width >= 700, ready {
                    HStack(spacing: 0) {
                        Form {
                            headerSection
                            if (info?.plate_list?.count ?? 0) > 1 { plateSection }
                            filamentSection
                            mixSection
                        }
                        Form {
                            if phase != .reading { tuningSection }
                            resultSection
                        }
                    }
                } else {
                    singleColumn
                }
            }
            .navigationTitle(lz(en: "3MF project", de: "3MF-Projekt", fr: "Projet 3MF", es: "Proyecto 3MF", pt: "Projeto 3MF", it: "Progetto 3MF", zh: "3MF 项目", tr: "3MF projesi", ru: "Проект 3MF", pl: "Projekt 3MF"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij")) { dismiss() }
                }
            }
            .task { await start() }
            // The plate pictures in the colours really printed (see ThumbRecolour).
            .task(id: recolourKey) { await recolourThumbs() }
            // Changed while slicing: that slice is outdated — start over with
            // the changes (after a moment, so a few taps make one new slice).
            .onChange(of: tuneKey) { _, _ in
                guard phase == .slicing else { return }
                restartTask?.cancel()
                restartTask = Task {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if !Task.isCancelled, phase == .slicing { startSlice() }
                }
            }
            .onDisappear { stopSlice() }
            // The printer's heads are watched: another spool loaded while this
            // is open changes colour and profile here, and offers a new slice.
            .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in followPrinter() }
            .fullScreenCover(isPresented: $showPreview) {
                if let d = gcode {
                    GCodePreviewView(gcode: d, bed: BedSize.for(printer), printerName: printer.name,
                                     toolColorHexes: headColours, colorsFromSlicer: true, startByColour: true, toolLabels: slicedLabels,
                                     printerService: svc) { start in Task { await send(start: start) } }
                }
            }
            // The heads to choose from, as a small sheet from below.
            .sheet(item: $headPick) { pick in
                headPicker(for: pick.id)
                    .presentationDetents([.height(headPickerHeight)])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $help) { topic in
                helpSheet(topic)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $colourEdit) { head in
                SystemColourPicker(colour: colourBinding(head.id)).ignoresSafeArea()
            }
            .confirmationDialog(printer.name, isPresented: $askPrint, titleVisibility: .visible) {
                // A head the mix needs is empty or holds another material:
                // only stored on the printer, started there once it fits.
                if mixingBlock == nil {
                    Button(lz(en: "Send and print", de: "Senden und drucken", fr: "Envoyer et imprimer", es: "Enviar e imprimir", pt: "Enviar e imprimir", it: "Invia e stampa", zh: "发送并打印", tr: "Gönder ve yazdır", ru: "Отправить и печатать", pl: "Wyślij i drukuj")) { Task { await send(start: true) } }
                }
                Button(lz(en: "Send to printer only", de: "Nur an Drucker senden", fr: "Envoyer seulement", es: "Solo enviar a la impresora", pt: "Apenas enviar para a impressora", it: "Invia soltanto", zh: "仅发送到打印机", tr: "Yalnızca yazıcıya gönder", ru: "Только отправить на принтер", pl: "Tylko wyślij do drukarki")) { Task { await send(start: false) } }
                Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
            } message: {
                if let w = mixingBlock {
                    Text(w + " " + lz(en: "The file is only stored on the printer.", de: "Die Datei wird nur auf dem Drucker abgelegt.", fr: "Le fichier est seulement déposé sur l'imprimante.", es: "El archivo solo se guarda en la impresora.", pt: "O arquivo só é guardado na impressora.", it: "Il file viene solo salvato sulla stampante.", zh: "文件只保存到打印机。", tr: "Dosya yalnızca yazıcıda saklanır.", ru: "Файл только сохраняется на принтере.", pl: "Plik zostanie tylko zapisany na drukarce."))
                } else if !changedMixes.isEmpty {
                    Text(lz(en: "\(changedMixes.count) mixed colours will look different from the project with the spools loaded.",
                            de: "\(changedMixes.count) Mischfarben werden mit den eingelegten Spulen anders als im Projekt.",
                            fr: "\(changedMixes.count) couleurs mélangées seront différentes du projet avec les bobines chargées.",
                            es: "\(changedMixes.count) colores mezclados saldrán distintos al proyecto con las bobinas cargadas.",
                            pt: "\(changedMixes.count) cores misturadas ficarão diferentes do projeto com os carretéis carregados.",
                            it: "\(changedMixes.count) colori misti saranno diversi dal progetto con le bobine caricate.",
                            zh: "使用当前料卷，\(changedMixes.count) 种混合色将与项目不同。", tr: "\(changedMixes.count) karışık renk, yüklü makaralarla projeden farklı görünecek.", ru: "\(changedMixes.count) смешанных цветов с установленными катушками будут выглядеть иначе, чем в проекте.", pl: "\(changedMixes.count) mieszanych kolorów z załadowanymi szpulami będzie wyglądać inaczej niż w projekcie."))
                }
            }
        }
    }

    /// Everything in one list, top to bottom (iPhone, narrow windows).
    private var singleColumn: some View {
        Form {
            headerSection
            if case .unsupported(let text) = phase {
                Section { Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            } else if info != nil {
                if (info?.plate_list?.count ?? 0) > 1 { plateSection }
                filamentSection
                mixSection
                // First set everything up, then slice — top to bottom.
                if phase != .reading { tuningSection }
                resultSection
            } else if case .failed(let text) = phase {
                Section { Label(text, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            }
        }
    }

    /// "U1 · 0.20 mm Standard": the printer without the maker (the page is
    /// about the U1 anyway) and the process without "@Snapmaker U1 …".
    func projectSubtitle(_ i: ProjectInfo) -> String {
        let printer = (i.printer_model ?? "").replacingOccurrences(of: "Snapmaker ", with: "")
        var process = i.process?.components(separatedBy: " @").first ?? ""
        process = process.replacingOccurrences(of: #"(\d)mm"#, with: "$1 mm", options: .regularExpression)
        return [printer, process].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: sections

    var headerSection: some View {
        Section {
            HStack(spacing: 14) {
                Group {
                    if let shown = recoloured[plate] ?? thumb {
                        Image(uiImage: shown).resizable().scaledToFit()
                    } else {
                        Image(systemName: "shippingbox.fill").font(.system(size: 30)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 84, height: 84)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(fileName).font(.headline).lineLimit(2)
                    if let i = info {
                        Text(projectSubtitle(i))
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                        if i.mixing == true {
                            Label(lz(en: "Colour mixing", de: "Farbmischung", fr: "Mélange de couleurs", es: "Mezcla de colores", pt: "Mistura de cores", it: "Miscelazione colori", zh: "混色", tr: "Renk karıştırma", ru: "Смешивание цветов", pl: "Mieszanie kolorów"), systemImage: "paintpalette.fill")
                                .font(.caption).foregroundStyle(.purple)
                        }
                        if i.converted == true {
                            Button { help = .converted } label: {
                                HStack(spacing: 4) {
                                    Label(lz(en: "Switched to the U1", de: "Auf den U1 umgestellt", fr: "Adapté à la U1", es: "Adaptado a la U1", pt: "Adaptado à U1", it: "Adattato alla U1", zh: "已改为 U1", tr: "U1'e geçirildi", ru: "Переведено на U1", pl: "Przestawiono na U1"), systemImage: "arrow.triangle.2.circlepath")
                                    Image(systemName: "info.circle")
                                }
                                .font(.caption).foregroundStyle(.blue)
                            }
                            .buttonStyle(.borderless)
                        }
                    } else if phase == .reading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(lz(en: "Reading the project…", de: "Projekt wird gelesen…", fr: "Lecture du projet…", es: "Leyendo el proyecto…", pt: "Lendo o projeto…", it: "Leggo il progetto…", zh: "正在读取项目…", tr: "Proje okunuyor…", ru: "Чтение проекта…", pl: "Wczytywanie projektu…"))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Several plates: which one is printed.
    var plateSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(info?.plate_list ?? [], id: \.index) { p in
                        Button {
                            guard plate != p.index else { return }
                            plate = p.index
                            if let t = plateThumbs[p.index] { thumb = t }
                            // Other colours on this plate: heads for those.
                            if wide { fitHeadsToPlate() }
                        } label: {
                            VStack(spacing: 6) {
                                Group {
                                    if let img = recoloured[p.index] ?? plateThumbs[p.index] {
                                        Image(uiImage: img).resizable().scaledToFit()
                                    } else {
                                        Image(systemName: "square.dashed").font(.title2).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 72, height: 72)
                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(plate == p.index ? Color.accentColor : .clear, lineWidth: 2.5))
                                Text((p.name ?? "").isEmpty ? lz(en: "Plate \(p.index)", de: "Platte \(p.index)", fr: "Plateau \(p.index)", es: "Placa \(p.index)", pt: "Mesa \(p.index)", it: "Piatto \(p.index)", zh: "打印板 \(p.index)", tr: "Tabla \(p.index)", ru: "Стол \(p.index)", pl: "Płyta \(p.index)") : (p.name ?? ""))
                                    .font(.caption).lineLimit(1).frame(maxWidth: 80)
                                    .foregroundStyle(plate == p.index ? Color.accentColor : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(lz(en: "Plate", de: "Druckplatte", fr: "Plateau", es: "Placa", pt: "Mesa", it: "Piatto", zh: "打印板", tr: "Tabla", ru: "Стол", pl: "Płyta"))
        }
    }

    /// One row per project filament: what the file wanted → what is loaded.
    var filamentSection: some View {
        Section {
            // Slicing is always Snapmaker Orca's; the filament profiles may
            // come from OrcaSlicer too (many keep theirs only there) — Connect
            // takes over the settings Snapmaker Orca knows.
            if sources.count > 1 {
                Picker(lz(en: "Filament profiles from", de: "Filamentprofile aus", fr: "Profils de filament de", es: "Perfiles de filamento de", pt: "Perfis de filamento de", it: "Profili filamento da", zh: "耗材配置来源", tr: "Filament profilleri:", ru: "Профили филамента из", pl: "Profile filamentu z"), selection: $source) {
                    ForEach(sources, id: \.self) { Text(sourceNames[$0] ?? $0).tag($0) }
                }
                .onChange(of: source) { old, new in
                    guard !old.isEmpty, !new.isEmpty, old != new else { return }
                    UserDefaults.standard.set(new, forKey: "project_filament_source_\(printer.name)")
                    Task { await loadPresets() }
                }
            }
            if info?.mixing != true {
                assignBar
            }
            // All rows in one cell: a head moving to another row is animated.
            VStack(spacing: 0) {
                if !dragTipDone, info?.mixing != true, phase != .reading {
                    dragTip
                }
                ForEach(shown, id: \.self) { i in
                    filamentRow(i)
                    if i != shown.last { Divider().padding(.leading, 40) }
                }
                freeHeads
            }
            .padding(.vertical, 2)
            .coordinateSpace(.named("paxxAssign"))
            .overlay(alignment: .topLeading) {
                // The lifted head follows the finger, a little above it.
                if let h = dragHead, let p = dragPoint {
                    let look = chipLook(h)
                    headChipBody(head: h, colour: look.colour, title: look.title, grip: true)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.5))
                        .fixedSize()
                        .scaleEffect(1.1)
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                        .position(x: p.x, y: p.y - 28)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .onChange(of: dragging) { _, now in
                // Gesture over (also when cancelled): clear after onEnded ran.
                if !now { DispatchQueue.main.async { endDrag() } }
            }
        } header: {
            HStack {
                Text(lz(en: "Colours: project → head", de: "Farben: Projekt → Kopf", fr: "Couleurs : projet → tête", es: "Colores: proyecto → cabezal", pt: "Cores: projeto → cabeça", it: "Colori: progetto → testa", zh: "颜色：项目 → 喷头", tr: "Renkler: proje → kafa", ru: "Цвета: проект → головка", pl: "Kolory: projekt → głowica"))
                Spacer()
                Button { help = .colours } label: {
                    Image(systemName: "questionmark.circle").font(.body)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(lz(en: "Help", de: "Hilfe", fr: "Aide", es: "Ayuda", pt: "Ajuda", it: "Aiuto", zh: "帮助", tr: "Yardım", ru: "Справка", pl: "Pomoc"))
            }
        } footer: {
          VStack(alignment: .leading, spacing: 6) {
            if source != "snapmaker_orca", sources.contains("snapmaker_orca") {
                Text(lz(en: "Sliced with Snapmaker Orca, using your \(sourceName) filament profiles — every setting Snapmaker Orca knows is taken over.",
                        de: "Gesliced wird mit Snapmaker Orca, mit deinen Filamentprofilen aus \(sourceName) — übernommen wird alles, was Snapmaker Orca kennt.",
                        fr: "Tranché avec Snapmaker Orca, avec tes profils de filament de \(sourceName) — tout réglage que Snapmaker Orca connaît est repris.",
                        es: "Se lamina con Snapmaker Orca usando tus perfiles de filamento de \(sourceName): se adopta todo ajuste que Snapmaker Orca conoce.",
                        pt: "Fatiado com o Snapmaker Orca, com seus perfis de filamento do \(sourceName) — tudo o que o Snapmaker Orca conhece é aproveitado.",
                        it: "Slicing con Snapmaker Orca, con i tuoi profili filamento di \(sourceName) — viene ripresa ogni impostazione che Snapmaker Orca conosce.",
                        zh: "使用 Snapmaker Orca 切片，采用你在 \(sourceName) 中的耗材配置——会沿用 Snapmaker Orca 能识别的全部设置。", tr: "Snapmaker Orca ile, \(sourceName) filament profillerin kullanılarak dilimlendi — Snapmaker Orca'nın bildiği her ayar aktarılır.", ru: "Нарезано в Snapmaker Orca с вашими профилями филамента из \(sourceName) — переносятся все настройки, которые знает Snapmaker Orca.", pl: "Pocięto w Snapmaker Orca z Twoimi profilami filamentu z \(sourceName) — przejmowane są wszystkie ustawienia, które zna Snapmaker Orca."))
            }
            if sharing {
                // Which head prints more than one colour of this plate.
                let shared = (0..<4).filter { h in shown.filter { head($0) == h }.count > 1 }.map { String($0 + 1) }
                let list = shared.joined(separator: ", ")
                let one = shared.count == 1
                Text(lz(en: "This plate prints \(shown.count) colours on four heads. " + (shared.isEmpty ? "" : (one ? "Head \(list) prints several of them" : "Heads \(list) print several of them") + " — in the colour of the spool loaded there. ") + "Drag a head onto a colour to choose which ones share.",
                        de: "Diese Platte druckt \(shown.count) Farben mit vier Köpfen. " + (shared.isEmpty ? "" : (one ? "Kopf \(list) druckt mehrere davon" : "Die Köpfe \(list) drucken mehrere davon") + " — in der Farbe der Spule, die dort steckt. ") + "Zieh einen Kopf auf eine Farbe, um festzulegen, welche sich einen Kopf teilen.",
                        fr: "Ce plateau imprime \(shown.count) couleurs avec quatre têtes. " + (shared.isEmpty ? "" : (one ? "La tête \(list) en imprime plusieurs" : "Les têtes \(list) en impriment plusieurs") + " — dans la couleur de la bobine chargée. ") + "Glisse une tête sur une couleur pour choisir celles qui la partagent.",
                        es: "Esta placa imprime \(shown.count) colores con cuatro cabezales. " + (shared.isEmpty ? "" : (one ? "El cabezal \(list) imprime varios" : "Los cabezales \(list) imprimen varios") + ", con el color de la bobina cargada. ") + "Arrastra un cabezal sobre un color para elegir cuáles lo comparten.",
                        pt: "Esta mesa imprime \(shown.count) cores com quatro cabeças. " + (shared.isEmpty ? "" : (one ? "A cabeça \(list) imprime várias" : "As cabeças \(list) imprimem várias") + " — na cor do carretel carregado. ") + "Arraste uma cabeça para uma cor para escolher quais a compartilham.",
                        it: "Questo piatto stampa \(shown.count) colori con quattro teste. " + (shared.isEmpty ? "" : (one ? "La testa \(list) ne stampa più d'uno" : "Le teste \(list) ne stampano più d'uno") + " — nel colore della bobina caricata. ") + "Trascina una testa su un colore per scegliere quali la condividono.",
                        zh: "此打印板用四个喷头打印 \(shown.count) 种颜色。" + (shared.isEmpty ? "" : "喷头 \(list) 打印其中多种——使用所装料卷的颜色。") + "将喷头拖到颜色上可选择哪些颜色共用喷头。",
                        tr: "Bu tabla dört kafayla \(shown.count) renk basıyor. " + (shared.isEmpty ? "" : (one ? "Kafa \(list) bunlardan birkaçını basıyor" : "Kafa \(list) bunlardan birkaçını basıyor") + " — orada yüklü makaranın renginde. ") + "Hangilerinin bir kafayı paylaşacağını seçmek için bir kafayı bir rengin üzerine sürükle.",
                        ru: "Этот стол печатает \(shown.count) цветов четырьмя головками. " + (shared.isEmpty ? "" : (one ? "Головка \(list) печатает несколько из них" : "Головки \(list) печатают несколько из них") + " — цветом установленной там катушки. ") + "Перетащите головку на цвет, чтобы выбрать, какие цвета делят головку.",
                        pl: "Ta płyta drukuje \(shown.count) kolorów czterema głowicami. " + (shared.isEmpty ? "" : (one ? "Głowica \(list) drukuje kilka z nich" : "Głowice \(list) drukują kilka z nich") + " — w kolorze załadowanej tam szpuli. ") + "Przeciągnij głowicę na kolor, aby wybrać, które kolory dzielą głowicę."))
                    .foregroundStyle(.orange)
            }
            if presets.isEmpty {
                Text(lz(en: "No filament profiles were found in \(sourceName) on the computer (start it once and choose your filaments there). Until then the project's own filament settings are used — the colours are still yours.",
                        de: "Auf dem Computer wurden in \(sourceName) keine Filamentprofile gefunden (starte es einmal und wähle dort deine Filamente aus). Bis dahin gelten die Filament-Einstellungen aus dem Projekt — die Farben sind trotzdem deine.",
                        fr: "Aucun profil de filament trouvé dans \(sourceName) sur l'ordinateur (lance-le une fois et choisis-y tes filaments). D'ici là, les réglages de filament du projet s'appliquent — les couleurs restent les tiennes.",
                        es: "No se encontraron perfiles de filamento en \(sourceName) en el ordenador (inícialo una vez y elige allí tus filamentos). Hasta entonces se usan los ajustes de filamento del proyecto; los colores siguen siendo los tuyos.",
                        pt: "Nenhum perfil de filamento foi encontrado em \(sourceName) no computador (abra-o uma vez e escolha seus filamentos). Até lá valem os ajustes de filamento do projeto — as cores continuam sendo as suas.",
                        it: "Nessun profilo filamento trovato in \(sourceName) sul computer (avvialo una volta e scegli lì i tuoi filamenti). Fino ad allora valgono le impostazioni filamento del progetto — i colori restano i tuoi.",
                        zh: "电脑上的 \(sourceName) 中未找到耗材配置（请启动一次并在其中选择你的耗材）。在此之前将使用项目自带的耗材设置——颜色仍是你的。", tr: "Bilgisayardaki \(sourceName) içinde filament profili bulunamadı (bir kez başlat ve filamentlerini orada seç). O zamana kadar projenin kendi filament ayarları kullanılır — renkler yine seninkiler olur.", ru: "В \(sourceName) на компьютере не найдено профилей филамента (запустите его один раз и выберите там свои филаменты). До тех пор используются настройки филамента из проекта — цвета всё равно ваши.", pl: "W \(sourceName) na komputerze nie znaleziono profili filamentu (uruchom go raz i wybierz tam swoje filamenty). Do tego czasu używane są ustawienia filamentu z projektu — kolory i tak są Twoje."))
                    .foregroundStyle(.orange)
            }
            if info?.mixing == true {
                Text(lz(en: "This project mixes colours from the heads. Each colour goes onto the head with the closest spool, so the mixes keep working — shown below.",
                        de: "Dieses Projekt mischt Farben aus den Köpfen. Jede Farbe kommt auf den Kopf mit der passendsten Spule, damit die Mischungen stimmen — unten zu sehen.",
                        fr: "Ce projet mélange les couleurs des têtes. Chaque couleur va sur la tête à la bobine la plus proche, pour que les mélanges restent justes — voir ci-dessous.",
                        es: "Este proyecto mezcla colores de los cabezales. Cada color va al cabezal con la bobina más parecida para que las mezclas sigan funcionando; abajo se ven.",
                        pt: "Este projeto mistura cores das cabeças. Cada cor vai para a cabeça com o carretel mais parecido, para as misturas continuarem certas — veja abaixo.",
                        it: "Questo progetto mescola i colori delle teste. Ogni colore va sulla testa con la bobina più simile, così le miscele restano giuste — vedi sotto.",
                        zh: "此项目用各喷头混色。每种颜色会放到料卷最接近的喷头上，使混色保持正确——见下方。", tr: "Bu proje kafalardan renk karıştırıyor. Her renk en yakın makaranın olduğu kafaya gider, böylece karışımlar çalışmaya devam eder — aşağıda gösterilir.", ru: "Этот проект смешивает цвета из головок. Каждый цвет назначается головке с самой близкой катушкой, чтобы смеси продолжали работать — см. ниже.", pl: "Ten projekt miesza kolory z głowic. Każdy kolor trafia do głowicy z najbliższą szpulą, więc mieszanki nadal działają — pokazano poniżej."))
            }
          }
        }
    }

    @ViewBuilder var resultSection: some View {
        Section {
            switch phase {
            case .ready:
                // What the printer reports does not fit the mix yet: slicing
                // and storing it on the printer stay possible, starting not.
                if let w = mixingBlock {
                    Label(w + " " + lz(en: "You can slice it and send it to the printer — start it there once the right spool is in.",
                                       de: "Slicen und an den Drucker senden geht — starte den Druck dort, wenn die passende Spule drin ist.",
                                       fr: "Tu peux trancher et l'envoyer à l'imprimante — lance-le là-bas avec la bonne bobine.",
                                       es: "Puedes laminar y enviarlo a la impresora; inícialo allí cuando esté la bobina correcta.",
                                       pt: "Pode fatiar e enviar para a impressora — inicie lá quando o carretel certo estiver.",
                                       it: "Puoi fare lo slicing e inviarlo alla stampante — avvialo lì con la bobina giusta.",
                                       zh: "可以切片并发送到打印机——装好合适料卷后在打印机上开始。", tr: "Dilimleyip yazıcıya gönderebilirsin — doğru makara takılınca orada başlat.", ru: "Можно нарезать и отправить на принтер — запустите там печать, когда будет установлена нужная катушка.", pl: "Możesz pociąć i wysłać do drukarki — uruchom tam druk, gdy włożysz właściwą szpulę."),
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Button { startSlice() } label: {
                    ActionLabel(title: lz(en: "Slice", de: "Slicen", fr: "Découper", es: "Laminar", pt: "Fatiar", it: "Slicing", zh: "切片", tr: "Dilimle", ru: "Нарезать", pl: "Potnij"), icon: "square.stack.3d.up.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            case .slicing:
                VStack(alignment: .leading, spacing: 8) {
                    Text(lz(en: "Slicing on the computer…", de: "Wird auf dem Computer gesliced…", fr: "Découpage sur l'ordinateur…", es: "Laminando en el ordenador…", pt: "Fatiando no computador…", it: "Slicing sul computer…", zh: "正在电脑上切片…", tr: "Bilgisayarda dilimleniyor…", ru: "Нарезка на компьютере…", pl: "Cięcie na komputerze…"))
                        .font(.subheadline)
                    ProgressView(value: progress)
                    Text(lz(en: "Change something meanwhile and slicing starts over with it.",
                            de: "Änderst du währenddessen etwas, wird mit der Änderung neu gestartet.",
                            fr: "Si tu modifies quelque chose entre-temps, le découpage recommence avec la modification.",
                            es: "Si cambias algo mientras tanto, el laminado empieza de nuevo con el cambio.",
                            pt: "Se mudar algo entretanto, o fatiamento recomeça com a alteração.",
                            it: "Se cambi qualcosa nel frattempo, lo slicing riparte con la modifica.",
                            zh: "期间如有更改，将按更改重新开始切片。", tr: "Bu arada bir şey değiştirirsen dilimleme onunla yeniden başlar.", ru: "Если тем временем что-то изменить, нарезка начнётся заново с изменениями.", pl: "Jeśli w międzyczasie coś zmienisz, cięcie zacznie się od nowa z tą zmianą."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                Button(role: .cancel) { stopSlice() } label: {
                    ActionLabel(title: lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), icon: "xmark")
                }
                .buttonStyle(.bordered)
            case .failed(let text):
                Label(text, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                if let newer = ConnectUpdate.newer(than: connectVersion), let url = URL(string: newer.url) {
                    Link(destination: url) {
                        Label(lz(en: "Download PaxxMaker-Connect \(newer.version)", de: "PaxxMaker-Connect \(newer.version) laden", fr: "Télécharger PaxxMaker-Connect \(newer.version)", es: "Descargar PaxxMaker-Connect \(newer.version)", pt: "Baixar PaxxMaker-Connect \(newer.version)", it: "Scarica PaxxMaker-Connect \(newer.version)", zh: "下载 PaxxMaker-Connect \(newer.version)", tr: "PaxxMaker-Connect \(newer.version) indir", ru: "Скачать PaxxMaker-Connect \(newer.version)", pl: "Pobierz PaxxMaker-Connect \(newer.version)"),
                              systemImage: "arrow.down.circle")
                    }
                }
                Button(lz(en: "Try again", de: "Erneut versuchen", fr: "Réessayer", es: "Reintentar", pt: "Tentar de novo", it: "Riprova", zh: "重试", tr: "Tekrar dene", ru: "Повторить", pl: "Spróbuj ponownie")) { startSlice() }
            case .done:
                if let c = job?.result?.conflicts, !c.isEmpty {
                    let parts = c.map { "„\($0)“" }.joined(separator: " + ")
                    Label(lz(en: "The print paths of \(parts) cross — usually their supports. Sliced anyway: check those parts in the preview before printing.",
                             de: "Die Druckpfade von \(parts) kreuzen sich — meist ihre Stützen. Trotzdem gesliced: prüfe diese Teile vor dem Druck in der Vorschau.",
                             fr: "Les trajectoires de \(parts) se croisent — en général leurs supports. Découpé quand même : vérifie ces pièces dans l'aperçu avant d'imprimer.",
                             es: "Las trayectorias de \(parts) se cruzan, normalmente sus soportes. Laminado igualmente: revisa esas piezas en la vista previa antes de imprimir.",
                             pt: "Os percursos de \(parts) se cruzam — normalmente os suportes. Fatiado mesmo assim: confira essas peças na pré-visualização antes de imprimir.",
                             it: "I percorsi di \(parts) si incrociano — di solito i supporti. Elaborato comunque: controlla quei pezzi nell'anteprima prima di stampare.",
                             zh: "\(parts) 的打印路径相互交叉——通常是它们的支撑。已照常切片：打印前请在预览中检查这些零件。",
                             tr: "\(parts) baskı yolları kesişiyor — genellikle destekleri. Yine de dilimlendi: yazdırmadan önce bu parçaları önizlemede kontrol et.",
                             ru: "Траектории печати \(parts) пересекаются — обычно это их поддержки. Нарезано всё равно: перед печатью проверьте эти детали в предпросмотре.",
                             pl: "Ścieżki druku \(parts) się krzyżują — zwykle ich podpory. Pocięto mimo to: przed drukiem sprawdź te części w podglądzie."),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                }
                if let r = job?.result {
                    HStack {
                        Label(SliceSettingsSheet.duration(r.time_s ?? 0), systemImage: "clock")
                        Spacer()
                        Label(String(format: "%.0f g", r.filament_g ?? 0), systemImage: "scalemass")
                    }
                    .font(.headline)
                    if let tools = r.filament_g_tools, tools.count > 1 {
                        HStack(spacing: 14) {
                            ForEach(Array(tools.enumerated()), id: \.offset) { i, g in
                                if g > 0.05 {
                                    // Colour and head number: white and matte white
                                    // look alike, "T3" does not.
                                    HStack(spacing: 5) {
                                        ColorDot(hex: slicedColours[safe: i] ?? colour(i), size: 14)
                                        Text("T\(i + 1)").font(.subheadline.weight(.semibold))
                                        Text(String(format: "%.0f g", g)).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                }
                if changed {
                    Button { startSlice() } label: {
                        ActionLabel(title: lz(en: "Slice again with the changes", de: "Mit den Änderungen neu slicen", fr: "Redécouper avec les changements", es: "Laminar de nuevo con los cambios", pt: "Fatiar de novo com as alterações", it: "Nuovo slicing con le modifiche", zh: "按更改重新切片", tr: "Değişikliklerle yeniden dilimle", ru: "Нарезать заново с изменениями", pl: "Potnij ponownie ze zmianami"), icon: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    HStack(spacing: 12) {
                        Button { Task { await openPreview() } } label: {
                            ActionLabel(title: lz(en: "Preview", de: "Vorschau", fr: "Aperçu", es: "Vista previa", pt: "Pré-visualização", it: "Anteprima", zh: "预览", tr: "Önizleme", ru: "Предпросмотр", pl: "Podgląd"), icon: "eye")
                        }
                        .buttonStyle(.bordered)
                        Button { askPrint = true } label: {
                            ActionLabel(title: lz(en: "Print", de: "Drucken", fr: "Imprimer", es: "Imprimir", pt: "Imprimir", it: "Stampa", zh: "打印", tr: "Yazdır", ru: "Печать", pl: "Drukuj"), icon: "printer.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .disabled(busy)
                }
                if busy { ProgressView().frame(maxWidth: .infinity) }
                if let s = sent {
                    Label(s ? lz(en: "Print started.", de: "Druck gestartet.", fr: "Impression lancée.", es: "Impresión iniciada.", pt: "Impressão iniciada.", it: "Stampa avviata.", zh: "已开始打印。", tr: "Baskı başladı.", ru: "Печать начата.", pl: "Druk rozpoczęty.")
                            : lz(en: "Sent to the printer.", de: "An den Drucker gesendet.", fr: "Envoyé à l'imprimante.", es: "Enviado a la impresora.", pt: "Enviado para a impressora.", it: "Inviato alla stampante.", zh: "已发送到打印机。", tr: "Yazıcıya gönderildi.", ru: "Отправлено на принтер.", pl: "Wysłano do drukarki."),
                          systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if let e = sendError { Label(e, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            default: EmptyView()
            }
        }
    }

    var tuningSection: some View {
        Section {
            // Mixed colours are layers taking turns: their height is part of the
            // recipe — it stays as the project has it.
            if info?.mixing == true {
                LabeledContent(lz(en: "Layer height", de: "Schichthöhe", fr: "Hauteur de couche", es: "Altura de capa", pt: "Altura da camada", it: "Altezza layer", zh: "层高", tr: "Katman yüksekliği", ru: "Высота слоя", pl: "Wysokość warstwy"),
                               value: String(format: "%.2f mm", layer) + " · " + lz(en: "fixed for colour mixing", de: "fest für Farbmischung", fr: "fixe pour le mélange", es: "fija para la mezcla", pt: "fixa para a mistura", it: "fissa per la miscelazione", zh: "混色固定", tr: "renk karıştırma için sabit", ru: "зафиксировано для смешивания цветов", pl: "stałe dla mieszania kolorów"))
            } else {
                Picker(lz(en: "Layer height", de: "Schichthöhe", fr: "Hauteur de couche", es: "Altura de capa", pt: "Altura da camada", it: "Altezza layer", zh: "层高", tr: "Katman yüksekliği", ru: "Высота слоя", pl: "Wysokość warstwy"), selection: $layer) {
                    ForEach(layerChoices, id: \.self) { h in
                        Text(String(format: "%.2f mm", h) + (abs(h - (info.flatMap(projectLayer) ?? -1)) < 0.001 ? " · " + lz(en: "project", de: "Projekt", fr: "projet", es: "proyecto", pt: "projeto", it: "progetto", zh: "项目", tr: "proje", ru: "проект", pl: "projekt") : "")).tag(h)
                    }
                }
            }
            Toggle(lz(en: "Supports", de: "Stützen", fr: "Supports", es: "Soportes", pt: "Suportes", it: "Supporti", zh: "支撑", tr: "Destekler", ru: "Поддержки", pl: "Podpory"), isOn: $support)
            Stepper(value: $infill, in: 0...100, step: 5) {
                HStack { Text(lz(en: "Infill", de: "Füllung", fr: "Remplissage", es: "Relleno", pt: "Preenchimento", it: "Riempimento", zh: "填充", tr: "Dolgu", ru: "Заполнение", pl: "Wypełnienie")); Spacer(); Text("\(infill) %").foregroundStyle(.secondary) }
            }
            Stepper(value: $walls, in: 1...8) {
                HStack { Text(lz(en: "Walls", de: "Wände", fr: "Parois", es: "Paredes", pt: "Paredes", it: "Pareti", zh: "壁数", tr: "Duvarlar", ru: "Периметры", pl: "Ściany")); Spacer(); Text("\(walls)").foregroundStyle(.secondary) }
            }
        } header: {
            Text(lz(en: "Print settings", de: "Druckeinstellungen", fr: "Réglages d'impression", es: "Ajustes de impresión", pt: "Ajustes de impressão", it: "Impostazioni di stampa", zh: "打印设置", tr: "Baskı ayarları", ru: "Настройки печати", pl: "Ustawienia druku"))
        }
    }

    /// The project's layer height, if it says one.
    func projectLayer(_ i: ProjectInfo) -> Double? {
        guard let s = i.layer_height, let v = Double(s), v > 0 else { return nil }
        return (v * 100).rounded() / 100
    }

    /// Layer heights that suit the nozzle (from a quarter to three quarters
    /// of its width), plus the project's own.
    var layerChoices: [Double] {
        let nozzle = info?.nozzle.flatMap(Double.init) ?? 0.4
        var out: [Double] = []
        var h = max(0.04, (nozzle * 0.2 * 50).rounded() / 50)
        while h <= nozzle * 0.75 + 0.0001 { out.append((h * 100).rounded() / 100); h += nozzle <= 0.2 ? 0.02 : 0.04 }
        if let own = info.flatMap(projectLayer), !out.contains(where: { abs($0 - own) < 0.001 }) { out.append(own) }
        if !out.contains(where: { abs($0 - layer) < 0.001 }) { out.append(layer) }
        return out.sorted()
    }

    // MARK: logic

    /// Colours of the sliced file per head, for the preview.
    var headColours: [String] { (0..<4).map { slicedColours[safe: $0] ?? svc?.slotColorHexes[safe: $0] ?? "" } }

    /// Changes whenever a printed colour (or the set of pictures) changes.
    var recolourKey: String {
        (0..<(info?.filaments.count ?? 0)).map { colour($0) }.joined(separator: ",") + "|\(plateThumbs.count)|\(thumb != nil)"
    }

    func recolourThumbs() async {
        guard let info else { return }
        // Mixed colours too: as the project shows them → as the spools make them.
        let mx = mixes
        let from = info.filaments.map(\.colour) + mx.map { mixHex($0, printed: false) }
        let to = (0..<info.filaments.count).map { colour($0) } + mx.map { mixHex($0, printed: true) }
        var pics = plateThumbs
        if let thumb, pics[plate] == nil { pics[plate] = thumb }
        let result: [Int: UIImage] = await Task.detached(priority: .userInitiated) {
            var out: [Int: UIImage] = [:]
            for (k, img) in pics { if let r = ThumbRecolour.apply(img, from: from, to: to) { out[k] = r } }
            return out
        }.value
        if !Task.isCancelled { recoloured = result }
    }

    /// The head that prints the project's filament `i`.
    func head(_ i: Int) -> Int { headOf[safe: i] ?? i }

    /// The colour filament `i` is printed with (hex without #): set here,
    /// else what its head has loaded, else the project's own.
    func colour(_ i: Int) -> String {
        if let o = colourOverride[safe: i], o.count == 6 { return o }
        let h = head(i)
        if svc?.filamentSlots[safe: h]?.detected ?? false, let c = svc?.slotColorHexes[safe: h], c.count == 6 { return c }
        return (info?.filaments[safe: i]?.colour ?? "888888").replacingOccurrences(of: "#", with: "")
    }

    func colourBinding(_ i: Int) -> Binding<Color> {
        Binding(get: { Color(hex: colour(i)) ?? .gray },
                set: { new in
                    guard colourOverride.indices.contains(i) else { return }
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    guard UIColor(new).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
                    // Rounded and clamped: the colour handed in comes back unchanged.
                    func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
                    let h = String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
                    if h != colour(i).uppercased() { colourOverride[i] = h; syncHead(of: i) }
                })
    }

    /// What the printer reports in the head of filament `i` ("" when empty or unknown).
    func reportedMaterial(_ i: Int) -> String { loadedMaterial(head(i)) }

    /// What the printer reports in head `h`.
    func loadedMaterial(_ h: Int) -> String {
        guard svc?.filamentSlots[safe: h]?.detected ?? false else { return "" }
        let m = (svc?.slotMaterials[safe: h] ?? "").trimmingCharacters(in: .whitespaces)
        return m.uppercased() == "NONE" ? "" : m
    }

    /// Maker and material in head `h` ("eSun PLA"), "" when empty.
    func loadedLabel(_ h: Int) -> String {
        let m = loadedMaterial(h)
        guard !m.isEmpty else { return "" }
        let vendor = (svc?.slotVendors[safe: h] ?? "").trimmingCharacters(in: .whitespaces)
        return [vendor == "Generic" || vendor.uppercased() == "NONE" ? "" : vendor, m].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Vendor and material head `i` is sliced for — the preview's legend.
    func headLabel(_ i: Int) -> String {
        let preset = presets.first { $0.name == (chosen[safe: i] ?? "") }
        var vendor = (preset?.filament_vendor ?? "").trimmingCharacters(in: .whitespaces)
        if !(manual[safe: i] ?? false), !reportedMaterial(i).isEmpty, base(reportedMaterial(i)) == base(effectiveMaterial(i)) {
            vendor = (svc?.slotVendors[safe: head(i)] ?? "").trimmingCharacters(in: .whitespaces)
        }
        return [vendor == "Generic" || vendor.uppercased() == "NONE" ? "" : vendor, effectiveMaterial(i)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The row's title: what is in the head when nothing was picked by hand
    /// (the warnings below say when that is not what is sliced for).
    func shownLabel(_ i: Int) -> String {
        if manual[safe: i] ?? false { return headLabel(i) }
        let r = reportedMaterial(i)
        guard !r.isEmpty else { return headLabel(i) }
        let vendor = (svc?.slotVendors[safe: head(i)] ?? "").trimmingCharacters(in: .whitespaces)
        return [vendor == "Generic" || vendor.uppercased() == "NONE" ? "" : vendor, r].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The material head `i` is sliced for: the chosen profile's, else the
    /// project's own (no profile = the project's filament stays).
    func effectiveMaterial(_ i: Int) -> String {
        if let name = chosen[safe: i], !name.isEmpty, let t = presets.first(where: { $0.name == name })?.filament_type, !t.isEmpty { return t }
        return info?.filaments[safe: i]?.type ?? ""
    }

    var printerKey: String {
        guard let svc else { return "" }
        return (0..<4).map { "\(svc.filamentSlots[safe: $0]?.detected ?? false)/\(svc.slotColorHexes[safe: $0] ?? "")/\(svc.slotMaterials[safe: $0] ?? "")/\(svc.slotVendors[safe: $0] ?? "")" }.joined(separator: "|")
    }

    /// Another spool in a head: its profile is matched again (unless picked by hand).
    func followPrinter() {
        guard info != nil, phase != .reading else { return }
        svc?.fetchFilamentSlots()
        let k = printerKey
        guard k != liveKey else { return }
        liveKey = k
        for i in chosen.indices where !(manual[safe: i] ?? false) { chosen[i] = match(head: head(i)) }
    }

    /// Another profile source: its profiles, every head matched anew.
    func loadPresets() async {
        guard let cfg = ConnectConfig.load(), info != nil else { return }
        presets = (try? await ConnectClient(config: cfg).profiles(app: source))?.filament ?? []
        Task { await loadColourSources() }
        for i in chosen.indices {
            manual[i] = false; colourOverride[i] = ""; chosen[i] = match(head: head(i))
        }
    }

    func reset(_ i: Int) {
        guard chosen.indices.contains(i) else { return }
        manual[i] = false; colourOverride[i] = ""; chosen[i] = match(head: head(i))
        syncHead(of: i)
    }

    func base(_ t: String) -> String {
        var s = t.lowercased().trimmingCharacters(in: .whitespaces)
        while s.hasSuffix("+") { s.removeLast() }
        if let dash = s.firstIndex(of: "-") { s = String(s[..<dash]) }
        return s
    }

    /// Profiles of this printer (or of no printer in particular).
    func fits(_ p: SlicerProfiles.Preset) -> Bool {
        guard let list = p.compatible_printers, !list.isEmpty, let m = info?.printer_profile, !m.isEmpty else { return true }
        return list.contains(m)
    }

    func start() async {
        guard info == nil else { return }
        guard printer.type == .snapmakerU1 else {
            phase = .unsupported(lz(en: "3MF projects are for the Snapmaker U1 for now.", de: "3MF-Projekte gibt es vorerst nur für den Snapmaker U1.", fr: "Les projets 3MF sont pour l'instant réservés à la Snapmaker U1.", es: "Los proyectos 3MF son por ahora solo para la Snapmaker U1.", pt: "Por enquanto, projetos 3MF são só para a Snapmaker U1.", it: "Per ora i progetti 3MF sono solo per la Snapmaker U1.", zh: "3MF 项目目前仅支持 Snapmaker U1。", tr: "3MF projeleri şimdilik Snapmaker U1 içindir.", ru: "Проекты 3MF пока только для Snapmaker U1.", pl: "Projekty 3MF są na razie dla Snapmaker U1."))
            return
        }
        guard let cfg = ConnectConfig.load() else {
            phase = .failed(lz(en: "Pair with PaxxMaker-Connect on your computer first.", de: "Kopple zuerst mit PaxxMaker-Connect auf deinem Computer.", fr: "Associe d'abord PaxxMaker-Connect sur ton ordinateur.", es: "Primero vincula PaxxMaker-Connect en tu ordenador.", pt: "Primeiro pareie com o PaxxMaker-Connect no seu computador.", it: "Prima associa PaxxMaker-Connect sul tuo computer.", zh: "请先与电脑上的 PaxxMaker-Connect 配对。", tr: "Önce bilgisayarındaki PaxxMaker-Connect ile eşleştir.", ru: "Сначала выполните сопряжение с PaxxMaker-Connect на компьютере.", pl: "Najpierw sparuj z PaxxMaker-Connect na komputerze."))
            return
        }
        let client = ConnectClient(config: cfg)
        svc?.fetchFilamentSlots()      // what is loaded right now, not a minute ago
        do {
            let about = try await client.info()
            connectVersion = about.version
            if let why = about.project3mfProblem {
                phase = .unsupported(why)      // something to set up on the computer, not an error
                return
            }
            let i = try await client.uploadProject(data)
            RecentModels.noteUpload(name: fileName, id: i.project)
            if let b64 = i.thumbnail, let d = Data(base64Encoded: b64) { thumb = UIImage(data: d) }
            for p in i.plate_list ?? [] {
                if let b64 = p.thumbnail, let d = Data(base64Encoded: b64), let img = UIImage(data: d) { plateThumbs[p.index] = img }
            }
            if let t = thumb { plateThumbs[1] = plateThumbs[1] ?? t }
            // Many colours over several plates: start with a plate the four
            // heads can print without sharing.
            plate = (i.filaments.count > 4 ? i.plate_list?.first { ($0.used?.count ?? 99) <= 4 } : nil)?.index
                ?? i.plate_list?.first?.index ?? 1
            if let t = plateThumbs[plate] { thumb = t }
            info = i
            guard i.usable else {
                let made = [(i.source_printer ?? "").isEmpty ? i.printer_model : i.source_printer, i.creator?.components(separatedBy: "-").first?.replacingOccurrences(of: "_", with: " ")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                phase = .unsupported(lz(en: "This file is set up for another printer (\(made)) and could not be switched to the Snapmaker U1 — it needs more than four colours, or Snapmaker Orca's U1 profiles are missing on the computer.",
                                        de: "Diese Datei ist für einen anderen Drucker eingerichtet (\(made)) und ließ sich nicht auf den Snapmaker U1 umstellen — sie braucht mehr als vier Farben, oder auf dem Computer fehlen die U1-Profile von Snapmaker Orca.",
                                        fr: "Ce fichier est prévu pour une autre imprimante (\(made)) et n'a pas pu être adapté à la Snapmaker U1 — il demande plus de quatre couleurs, ou les profils U1 de Snapmaker Orca manquent sur l'ordinateur.",
                                        es: "Este archivo está preparado para otra impresora (\(made)) y no se pudo adaptar a la Snapmaker U1: necesita más de cuatro colores o faltan los perfiles U1 de Snapmaker Orca en el ordenador.",
                                        pt: "Este arquivo foi preparado para outra impressora (\(made)) e não pôde ser adaptado à Snapmaker U1 — precisa de mais de quatro cores, ou faltam os perfis U1 do Snapmaker Orca no computador.",
                                        it: "Questo file è preparato per un'altra stampante (\(made)) e non è stato possibile adattarlo alla Snapmaker U1 — richiede più di quattro colori, oppure sul computer mancano i profili U1 di Snapmaker Orca.",
                                        zh: "此文件是为另一台打印机准备的（\(made)），无法改为 Snapmaker U1——它需要四种以上颜色，或电脑上缺少 Snapmaker Orca 的 U1 配置。", tr: "Bu dosya başka bir yazıcı için ayarlanmış (\(made)) ve Snapmaker U1'e geçirilemedi — dörtten fazla renk gerektiriyor veya bilgisayarda Snapmaker Orca'nın U1 profilleri eksik.", ru: "Этот файл настроен для другого принтера (\(made)), и его не удалось перевести на Snapmaker U1 — нужно больше четырёх цветов или на компьютере нет профилей U1 из Snapmaker Orca.", pl: "Ten plik jest przygotowany dla innej drukarki (\(made)) i nie dało się go przestawić na Snapmaker U1 — wymaga więcej niż czterech kolorów albo na komputerze brakuje profili U1 ze Snapmaker Orca."))
                return
            }
            if i.filaments.count > 4, !(about.features?.contains("shared_heads") ?? false) {
                phase = .unsupported(lz(en: "The project has \(i.filaments.count) colours. Spread over several plates it can be printed on the U1's four heads — that needs PaxxMaker-Connect 1.7 or newer on your computer.", de: "Das Projekt hat \(i.filaments.count) Farben. Auf mehrere Platten verteilt lässt es sich mit den vier Köpfen des U1 drucken — dafür braucht es PaxxMaker-Connect 1.7 oder neuer auf deinem Computer.", fr: "Le projet a \(i.filaments.count) couleurs. Réparti sur plusieurs plateaux, il s'imprime avec les quatre têtes de la U1 — il faut PaxxMaker-Connect 1.7 ou plus récent sur ton ordinateur.", es: "El proyecto tiene \(i.filaments.count) colores. Repartido en varias placas se puede imprimir con los cuatro cabezales de la U1; hace falta PaxxMaker-Connect 1.7 o posterior en tu ordenador.", pt: "O projeto tem \(i.filaments.count) cores. Dividido em várias mesas, pode ser impresso com as quatro cabeças da U1 — é preciso o PaxxMaker-Connect 1.7 ou mais recente no seu computador.", it: "Il progetto ha \(i.filaments.count) colori. Diviso su più piatti si stampa con le quattro teste della U1 — serve PaxxMaker-Connect 1.7 o più recente sul tuo computer.", zh: "该项目有 \(i.filaments.count) 种颜色。分布在多个打印板上时可用 U1 的四个喷头打印——需要电脑上安装 PaxxMaker-Connect 1.7 或更新版本。", tr: "Projede \(i.filaments.count) renk var. Birkaç tablaya dağıtılarak U1'in dört kafasında yazdırılabilir — bunun için bilgisayarında PaxxMaker-Connect 1.7 veya daha yenisi gerekir.", ru: "В проекте \(i.filaments.count) цветов. Если распределить их по нескольким столам, его можно напечатать на четырёх головках U1 — для этого нужен PaxxMaker-Connect 1.7 или новее на компьютере.", pl: "Projekt ma \(i.filaments.count) kolorów. Rozłożony na kilka płyt może być wydrukowany na czterech głowicach U1 — wymaga to PaxxMaker-Connect 1.7 lub nowszego na komputerze."))
                return
            }
            // The profile source picked for this printer, else the computer's choice.
            sources = about.apps
            sourceNames = about.app_names ?? [:]
            // Filament profiles: the source last picked for projects on this
            // printer (its own choice — not the slice sheet's "Slice with"),
            // else the computer's first one.
            let mine = UserDefaults.standard.string(forKey: "project_filament_source_\(printer.name)") ?? ""
            source = about.apps.contains(mine) ? mine : (about.apps.first ?? "snapmaker_orca")
            presets = (try? await client.profiles(app: source))?.filament ?? []
            Task { await loadColourSources() }
            // Just started: give the printer a moment to say what is loaded.
            for _ in 0..<20 where svc?.slotMaterials.allSatisfy({ $0.isEmpty }) ?? false {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            headOf = Array(0..<i.filaments.count)
            if i.filaments.count > 4 {
                // Heads only for this plate's colours, in order; matched by colour below.
                headOf = Array(repeating: -1, count: i.filaments.count)
                for (k, f) in shown.enumerated() { headOf[f] = k % 4 }
            }
            chosen = (0..<i.filaments.count).map { match(head: head($0)) }
            manual = Array(repeating: false, count: i.filaments.count)
            colourOverride = Array(repeating: "", count: i.filaments.count)
            liveKey = printerKey
            support = i.enable_support == "1"
            infill = Int((i.sparse_infill_density ?? "15").replacingOccurrences(of: "%", with: "")) ?? 15
            walls = Int(i.wall_loops ?? "2") ?? 2
            layer = projectLayer(i) ?? 0.2
            // Not sliced yet: heads, profiles and settings first, then "Slice".
            phase = .ready
            // Many colours: heads for this plate's. Mixed colours: each project
            // colour onto the closest spool, so the recipes keep working.
            if i.filaments.count > 4 || i.mixing == true { assignByColour(quiet: true) }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Slices with what is set now; a slice still running is given up
    /// (and stopped on the computer).
    func startSlice() {
        restartTask?.cancel(); restartTask = nil
        sliceTask?.cancel()
        dropRunningJob()
        sliceTask = Task { await slice() }
    }

    /// Stops slicing (button, closing, a new start): back to what was there.
    func stopSlice() {
        restartTask?.cancel(); restartTask = nil
        guard sliceTask != nil || runningJob != nil else { return }
        sliceTask?.cancel(); sliceTask = nil
        dropRunningJob()
        if phase == .slicing { phase = (job != nil && !slicedKey.isEmpty) ? .done : .ready }
    }

    func dropRunningJob() {
        guard let id = runningJob else { return }
        runningJob = nil
        if let cfg = ConnectConfig.load() { Task { await ConnectClient(config: cfg).cancelJob(id) } }
    }

    func slice() async {
        guard let i = info, let cfg = ConnectConfig.load() else { return }
        phase = .slicing; progress = 0.05; gcode = nil; sent = nil; sendError = nil
        let key = tuneKey
        var over: [String: Any] = [:]
        if support != (i.enable_support == "1") { over["enable_support"] = support }
        if infill != (Int((i.sparse_infill_density ?? "").replacingOccurrences(of: "%", with: "")) ?? infill) { over["sparse_infill_density"] = infill }
        if walls != (Int(i.wall_loops ?? "") ?? walls) { over["wall_loops"] = walls }
        if let own = projectLayer(i), abs(layer - own) > 0.001 { over["layer_height"] = layer }
        let colours: [String] = (0..<i.filaments.count).map { colour($0) }
        let labels: [String] = (0..<i.filaments.count).map { headLabel($0) }
        var spec: [String: Any] = ["project": i.project, "plate": plate, "filaments": chosen, "filament_app": source, "filament_colours": colours, "overrides": over]
        // Crossing print paths (supports of parts close together) do not stop
        // the slice: Connect 1.8 slices anyway and names the parts, the app
        // warns. Older Connect versions ignore the key and report the error.
        spec["allow_conflicts"] = true
        // Filaments on other heads than their own: Connect renumbers the tools.
        let map = (0..<i.filaments.count).map { head($0) }
        if map != Array(0..<map.count) {
            spec["tool_map"] = map
            spec["head_types"] = (0..<4).map { loadedMaterial($0) }
            spec["head_colours"] = (0..<4).map { svc?.slotColorHexes[safe: $0] ?? "" }
        }
        // What each head prints, for the result and the preview.
        var byHead = (0..<4).map { svc?.slotColorHexes[safe: $0] ?? "" }
        var labelsByHead = (0..<4).map { loadedLabel($0) }
        for (n, h) in map.enumerated() where h >= 0 && h < 4 {
            byHead[h] = colours[safe: n] ?? byHead[h]
            labelsByHead[h] = labels[safe: n] ?? labelsByHead[h]
        }
        let client = ConnectClient(config: cfg)
        do {
            var j = try await client.createJob(spec)
            // Given up while the job was being created: stop it right away.
            if Task.isCancelled { await client.cancelJob(j.id); return }
            runningJob = j.id
            while j.state == "queued" || j.state == "running" {
                progress = max(progress, j.progress)
                try await Task.sleep(nanoseconds: 900_000_000)
                j = try await client.job(j.id)
            }
            guard !Task.isCancelled else { return }
            runningJob = nil
            job = j
            if j.state == "done" { slicedKey = key; slicedColours = byHead; slicedLabels = labelsByHead; phase = .done }
            else {
                var text = SliceJob.explain(code: j.error_code, message: j.error)
                // Crossing paths with an older Connect: 1.8 slices them anyway.
                if j.error_code == -64 || j.error_code == -101, !ConnectUpdate.slicesCrossingPaths(connectVersion) {
                    text += "\n\n" + lz(en: "PaxxMaker-Connect 1.8 slices such projects anyway and only warns. Update it on the computer (version \(connectVersion ?? "?") is installed).",
                                         de: "PaxxMaker-Connect 1.8 sliced solche Projekte trotzdem und warnt nur. Aktualisiere es am Computer (installiert ist Version \(connectVersion ?? "?")).",
                                         fr: "PaxxMaker-Connect 1.8 découpe quand même ces projets et avertit seulement. Mets-le à jour sur l'ordinateur (version \(connectVersion ?? "?") installée).",
                                         es: "PaxxMaker-Connect 1.8 lamina estos proyectos igualmente y solo avisa. Actualízalo en el ordenador (está instalada la versión \(connectVersion ?? "?")).",
                                         pt: "O PaxxMaker-Connect 1.8 fatia esses projetos mesmo assim e só avisa. Atualize-o no computador (está instalada a versão \(connectVersion ?? "?")).",
                                         it: "PaxxMaker-Connect 1.8 elabora comunque questi progetti e avvisa soltanto. Aggiornalo sul computer (è installata la versione \(connectVersion ?? "?")).",
                                         zh: "PaxxMaker-Connect 1.8 会照常切片此类项目，只给出警告。请在电脑上更新（当前安装的是 \(connectVersion ?? "?") 版）。",
                                         tr: "PaxxMaker-Connect 1.8 bu tür projeleri yine de dilimler ve yalnızca uyarır. Bilgisayarda güncelle (yüklü sürüm \(connectVersion ?? "?")).",
                                         ru: "PaxxMaker-Connect 1.8 всё равно нарезает такие проекты и только предупреждает. Обновите его на компьютере (установлена версия \(connectVersion ?? "?")).",
                                         pl: "PaxxMaker-Connect 1.8 mimo to tnie takie projekty i tylko ostrzega. Zaktualizuj go na komputerze (zainstalowana jest wersja \(connectVersion ?? "?")).")
                }
                phase = .failed(text)
            }
        } catch {
            // A slice given up (new settings, cancel, closed) says nothing.
            guard !Task.isCancelled else { return }
            runningJob = nil
            phase = .failed(error.localizedDescription)
        }
    }

    func fetch() async throws -> Data {
        if let d = gcode { return d }
        guard let cfg = ConnectConfig.load(), let j = job else { throw ConnectError.decode }
        let d = try await ConnectClient(config: cfg).gcode(j.id)
        gcode = d
        return d
    }

    func openPreview() async {
        busy = true; sendError = nil
        defer { busy = false }
        do { _ = try await fetch(); showPreview = true } catch { sendError = error.localizedDescription }
    }

    func send(start: Bool) async {
        guard let svc else { return }
        busy = true; sendError = nil; sent = nil
        defer { busy = false }
        do {
            var d = try await fetch()
            // The slicer cannot draw a picture without a screen — the project's
            // own plate picture becomes the one the printer shows.
            if let pic = recoloured[plate] ?? thumb { d = PlateThumbnail.inject(into: d, image: pic) }
            d = SliceSettingsSheet.matchFilamentTypes(d, printerTypes: svc.slotMaterials)
            var parts = [fileName.replacingOccurrences(of: ".3mf", with: "", options: .caseInsensitive).asPrintFileName]
            if (info?.plate_list?.count ?? 0) > 1 { parts.append("P\(plate)") }
            if let secs = job?.result?.time_s, secs > 0 { parts.append(SliceSettingsSheet.duration(secs)) }
            let stem = parts.joined(separator: "_")
            var name = stem + ".gcode"
            var n = 2
            while svc.files.contains(where: { $0.filename == name }) { name = "\(stem)_\(n).gcode"; n += 1 }
            let ok = await withCheckedContinuation { cont in svc.uploadFileData(filename: name, data: d) { cont.resume(returning: $0) } }
            guard ok else {
                sendError = lz(en: "Upload to the printer failed.", de: "Upload zum Drucker fehlgeschlagen.", fr: "Échec de l'envoi à l'imprimante.", es: "Error al subir a la impresora.", pt: "Falha no envio para a impressora.", it: "Invio alla stampante non riuscito.", zh: "上传到打印机失败。", tr: "Yazıcıya yükleme başarısız oldu.", ru: "Не удалось загрузить на принтер.", pl: "Przesyłanie do drukarki nie powiodło się.")
                return
            }
            if start { svc.startPrint(filename: name) }
            svc.fetchFiles()
            sent = start
        } catch {
            sendError = error.localizedDescription
        }
    }
}

/// The system colour picker as a sheet of its own (SwiftUI's ColorPicker is
/// only a small well that opens it).
private struct SystemColourPicker: UIViewControllerRepresentable {
    @Binding var colour: Color

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let vc = UIColorPickerViewController()
        vc.supportsAlpha = false
        vc.selectedColor = UIColor(colour)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIColorPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        let parent: SystemColourPicker
        init(_ parent: SystemColourPicker) { self.parent = parent }
        func colorPickerViewController(_ vc: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
            if !continuously { parent.colour = Color(color) }
        }
        func colorPickerViewControllerDidFinish(_ vc: UIColorPickerViewController) {
            parent.colour = Color(vc.selectedColor)
        }
    }
}

/// A button's symbol and title as plain views side by side. A Label
/// stretched across a button sometimes lost its symbol on iOS 26 (an empty
/// gap left of "Print") — an Image placed by hand always stays.
private struct ActionLabel: View {
    let title: String
    let icon: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .imageScale(.medium)
                .frame(minWidth: 20)
                .accessibilityHidden(true)
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}
