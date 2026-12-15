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

// MARK: - Files View
struct FilesView: View {
    @ObservedObject var printer: PrinterService
    var allServices: [PrinterService] = []
    @State private var fileToDelete: PrinterFile? = nil
    @State private var fileToStart: PrinterFile? = nil
    @State private var searchText: String = ""
    @State private var fileToCopy: PrinterFile? = nil
    @State private var showCopyPicker = false
    @State private var isCopying = false
    @State private var copyResultMessage: String? = nil
    @State private var showCopyResult = false
    @State private var showTypeMismatchWarning = false
    @State private var pendingCopyTarget: PrinterService? = nil
    // G-code preview of a file on the printer, drawn like the slicer's.
    @State private var previewLoading: PrinterFile? = nil
    @State private var preview: GCodePreviewItem? = nil
    struct GCodePreviewItem: Identifiable { let id = UUID(); let file: PrinterFile; let data: Data }

    var otherServices: [PrinterService] {
        allServices.filter { $0.baseURL != printer.baseURL }
    }

    private var previewLabel: String { lz(en: "Preview", de: "Vorschau", fr: "Aperçu", es: "Vista previa", pt: "Pré-visualização", it: "Anteprima", zh: "预览", tr: "Önizleme", ru: "Предпросмотр", pl: "Podgląd") }

    // One file of the list. Row, context menu and swipe buttons are separate
    // builders: in one expression the type checker gives up.
    @ViewBuilder private func fileRow(_ file: PrinterFile) -> some View {
        HStack(spacing: 10) {
            if let thumbURL = printer.fileThumbnails[file.filename] {
                AsyncImage(url: thumbURL) { img in
                    img.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.secondary.opacity(0.15)
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                // No thumbnail in the file (or not loaded yet): same space, so
                // the names of all rows line up.
                Image(systemName: "cube.transparent")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, height: 52)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(file.displayName).font(.subheadline).bold().lineLimit(1)
                HStack {
                    Label(file.formattedSize, systemImage: "doc").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Text(file.formattedDate).font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(.ultraThinMaterial)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.2), lineWidth: 1))
        .contextMenu { fileContextMenu(file) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { fileSwipeButtons(file) }
    }

    @ViewBuilder private func fileContextMenu(_ file: PrinterFile) -> some View {
        Button { fileToStart = file } label: {
            Label(lz(en: "Print", de: "Drucken", fr: "Imprimer", es: "Imprimir", pt: "Imprimir", it: "Stampa", zh: "打印", tr: "Yazdır", ru: "Печать", pl: "Drukuj"), systemImage: "play.fill")
        }
        Button { openPreview(file) } label: { Label(previewLabel, systemImage: "cube.transparent") }
        if !otherServices.isEmpty {
            if otherServices.count == 1 {
                Button {
                    requestCopy(file, to: otherServices[0])
                } label: {
                    Label(lz(en: "Send to \(otherServices[0].name)", de: "Senden an \(otherServices[0].name)", fr: "Envoyer à \(otherServices[0].name)", es: "Enviar a \(otherServices[0].name)", pt: "Enviar para \(otherServices[0].name)", it: "Invia a \(otherServices[0].name)", zh: "发送到 \(otherServices[0].name)", tr: "\(otherServices[0].name) cihazına gönder", ru: "Отправить на \(otherServices[0].name)", pl: "Wyślij do \(otherServices[0].name)"), systemImage: "arrow.right.circle")
                }
            } else {
                Button {
                    fileToCopy = file
                    showCopyPicker = true
                } label: {
                    Label(lz(en: "Send to printer…", de: "Senden an Drucker…", fr: "Envoyer à imprimante…", es: "Enviar a impresora…", pt: "Enviar para a impressora…", it: "Invia alla stampante…", zh: "发送到打印机…", tr: "Yazıcıya gönder…", ru: "Отправить на принтер…", pl: "Wyślij do drukarki…"), systemImage: "arrow.right.circle")
                }
            }
        }
        Divider()
        Button(role: .destructive) { fileToDelete = file } label: {
            Label(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
        }
    }

    @ViewBuilder private func fileSwipeButtons(_ file: PrinterFile) -> some View {
        Button(role: .destructive) { fileToDelete = file } label: { Label(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), systemImage: "trash") }
        Button { fileToStart = file } label: { Label(lz(en: "Print", de: "Drucken", fr: "Imprimer", es: "Imprimir", pt: "Imprimir", it: "Stampa", zh: "打印", tr: "Yazdır", ru: "Печать", pl: "Drukuj"), systemImage: "play.fill") }.tint(.green)
        Button { openPreview(file) } label: { Label(previewLabel, systemImage: "cube.transparent") }.tint(.blue)
    }

    /// The G-code viewer for a file on the printer; "Print" starts it right away.
    private func previewView(_ item: GCodePreviewItem) -> some View {
        let cfg = PrinterConfig(name: printer.name, ip: printer.baseURL, type: printer.printerType)
        let colours: [String] = printer.printerType == .snapmakerU1 ? printer.slotColorHexes : [printer.singleNozzleFilamentColorHex]
        return GCodePreviewView(gcode: item.data, bed: BedSize.for(cfg), printerName: printer.name,
                                toolColorHexes: colours, printerService: printer, offerSendOnly: false) { _ in
            printer.startPrint(filename: item.file.filename)
        }
    }

    private func openPreview(_ file: PrinterFile) {
        previewLoading = file
        printer.downloadFileData(filename: file.filename) { data in
            previewLoading = nil
            if let data, !data.isEmpty {
                preview = GCodePreviewItem(file: file, data: data)
            } else {
                copyResultMessage = lz(en: "Could not load the G-code from the printer.", de: "Der G-Code konnte nicht vom Drucker geladen werden.", fr: "Impossible de charger le G-code depuis l'imprimante.", es: "No se pudo cargar el G-code de la impresora.", pt: "Não foi possível carregar o G-code da impressora.", it: "Impossibile caricare il G-code dalla stampante.", zh: "无法从打印机加载 G-code。", tr: "G-code yazıcıdan yüklenemedi.", ru: "Не удалось загрузить G-code с принтера.", pl: "Nie można wczytać G-code z drukarki.")
                showCopyResult = true
            }
        }
    }

    func copyFile(_ file: PrinterFile, to target: PrinterService) {
        isCopying = true
        printer.downloadFileData(filename: file.filename) { data in
            guard let data = data else {
                isCopying = false
                copyResultMessage = lz(en: "Download failed.", de: "Download fehlgeschlagen.", fr: "Échec du téléchargement.", es: "Error al descargar.", pt: "Falha no download.", it: "Download non riuscito.", zh: "下载失败。", tr: "İndirme başarısız.", ru: "Загрузка не удалась.", pl: "Pobieranie nie powiodło się.")
                showCopyResult = true
                return
            }
            target.uploadFileData(filename: file.filename, data: data) { success in
                isCopying = false
                copyResultMessage = success
                    ? lz(en: "'\(file.displayName)' copied to \(target.name).", de: "'\(file.displayName)' nach \(target.name) kopiert.", fr: "'\(file.displayName)' copié vers \(target.name).", es: "'\(file.displayName)' copiado a \(target.name).", pt: "'\(file.displayName)' copiado para \(target.name).", it: "'\(file.displayName)' copiato su \(target.name).", zh: "「\(file.displayName)」已复制到 \(target.name)。", tr: "'\(file.displayName)' \(target.name) cihazına kopyalandı.", ru: "'\(file.displayName)' скопирован на \(target.name).", pl: "'\(file.displayName)' skopiowano do \(target.name).")
                    : lz(en: "Upload to \(target.name) failed.", de: "Upload zu \(target.name) fehlgeschlagen.", fr: "Échec de l'envoi vers \(target.name).", es: "Error al enviar a \(target.name).", pt: "Falha ao enviar para \(target.name).", it: "Caricamento su \(target.name) non riuscito.", zh: "上传到 \(target.name) 失败。", tr: "\(target.name) cihazına yükleme başarısız.", ru: "Не удалось загрузить на \(target.name).", pl: "Przesyłanie do \(target.name) nie powiodło się.")
                showCopyResult = true
                if success { target.fetchFiles() }
            }
        }
    }

    func requestCopy(_ file: PrinterFile, to target: PrinterService) {
        if printer.printerType == .singleNozzle || printer.printerType != target.printerType {
            fileToCopy = file
            pendingCopyTarget = target
            showTypeMismatchWarning = true
        } else {
            copyFile(file, to: target)
        }
    }

    var filteredFiles: [PrinterFile] {
        searchText.isEmpty ? printer.files : printer.files.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if printer.isLoadingFiles {
                Spacer(); ProgressView(lz(en: "Loading files...", de: "Lade Dateien...", fr: "Chargement...", es: "Cargando archivos...", pt: "Carregando arquivos...", it: "Caricamento file...", zh: "正在加载文件...", tr: "Dosyalar yükleniyor...", ru: "Загрузка файлов...", pl: "Wczytywanie plików...")); Spacer()
            } else if let error = printer.fileError {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
                    Text(error).foregroundColor(.secondary).multilineTextAlignment(.center)
                    Button(lz(en: "Retry", de: "Erneut versuchen", fr: "Réessayer", es: "Reintentar", pt: "Repetir", it: "Riprova", zh: "重试", tr: "Tekrar dene", ru: "Повторить", pl: "Ponów")) { printer.fetchFiles() }.buttonStyle(.borderedProminent)
                }
                .padding(); Spacer()
            } else if printer.files.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "doc.badge.plus").font(.largeTitle).foregroundColor(.secondary)
                    Text(lz(en: "No G-Code Files", de: "Keine G-Code Dateien", fr: "Pas de fichiers G-Code", es: "Sin archivos G-Code", pt: "Nenhum arquivo G-Code", it: "Nessun file G-Code", zh: "没有 G-Code 文件", tr: "G-Code dosyası yok", ru: "Нет файлов G-Code", pl: "Brak plików G-Code")).foregroundColor(.secondary)
                }
                Spacer()
            } else {
                List {
                    // The search field is the list's first row: it scrolls with
                    // the files, so the Dashboard/Files bar above can slide away
                    // without leaving a gap over a field that stays put.
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        TextField(lz(en: "Search files...", de: "Datei suchen...", fr: "Rechercher...", es: "Buscar archivos...", pt: "Buscar arquivos...", it: "Cerca file...", zh: "搜索文件...", tr: "Dosya ara...", ru: "Поиск файлов...", pl: "Szukaj plików..."), text: $searchText)
                    }
                    .padding(10).background(.ultraThinMaterial).cornerRadius(10)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    ForEach(filteredFiles) { file in
                        fileRow(file)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { printer.fetchFiles() }
            }
        }
        .onAppear { printer.fetchFiles() }
        .alert(lz(en: "Delete File?", de: "Datei löschen?", fr: "Supprimer le fichier ?", es: "¿Eliminar archivo?", pt: "Excluir arquivo?", it: "Eliminare il file?", zh: "删除文件？", tr: "Dosya silinsin mi?", ru: "Удалить файл?", pl: "Usunąć plik?"), isPresented: Binding(get: { fileToDelete != nil }, set: { if !$0 { fileToDelete = nil } })) {
            Button(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), role: .destructive) { if let f = fileToDelete { printer.deleteFile(filename: f.filename) }; fileToDelete = nil }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) { fileToDelete = nil }
        } message: { Text("\(fileToDelete?.displayName ?? "") \(lz(en: "really delete?", de: "wirklich löschen?", fr: "vraiment supprimer ?", es: "¿realmente eliminar?", pt: "excluir mesmo?", it: "eliminare davvero?", zh: "确定删除？", tr: "gerçekten silinsin mi?", ru: "действительно удалить?", pl: "na pewno usunąć?"))") }
        .alert(lz(en: "Start Print?", de: "Druck starten?", fr: "Lancer l'impression ?", es: "¿Iniciar impresión?", pt: "Iniciar impressão?", it: "Avviare la stampa?", zh: "开始打印？", tr: "Baskı başlatılsın mı?", ru: "Начать печать?", pl: "Rozpocząć druk?"), isPresented: Binding(get: { fileToStart != nil }, set: { if !$0 { fileToStart = nil } })) {
            Button(lz(en: "Start", de: "Starten", fr: "Démarrer", es: "Iniciar", pt: "Iniciar", it: "Avvia", zh: "开始", tr: "Başlat", ru: "Начать", pl: "Start")) { if let f = fileToStart { printer.startPrint(filename: f.filename) }; fileToStart = nil }
            Button(previewLabel) { if let f = fileToStart { openPreview(f) }; fileToStart = nil }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) { fileToStart = nil }
        } message: { Text("\(fileToStart?.displayName ?? "") \(lz(en: "start printing?", de: "drucken?", fr: "lancer ?", es: "¿imprimir?", pt: "iniciar impressão?", it: "avviare la stampa?", zh: "开始打印？", tr: "yazdırma başlatılsın mı?", ru: "начать печать?", pl: "rozpocząć drukowanie?"))") }
        .fullScreenCover(item: $preview) { item in previewView(item) }
        .alert(lz(en: "Result", de: "Ergebnis", fr: "Résultat", es: "Resultado", pt: "Resultado", it: "Risultato", zh: "结果", tr: "Sonuç", ru: "Результат", pl: "Wynik"), isPresented: $showCopyResult) {
            Button("OK", role: .cancel) { copyResultMessage = nil }
        } message: { Text(copyResultMessage ?? "") }
        .alert(lz(en: "Different Printer Type", de: "Anderer Druckertyp", fr: "Type d'imprimante différent", es: "Tipo de impresora diferente", pt: "Tipo de impressora diferente", it: "Tipo di stampante diverso", zh: "不同的打印机类型", tr: "Farklı Yazıcı Türü", ru: "Другой тип принтера", pl: "Inny typ drukarki"), isPresented: $showTypeMismatchWarning) {
            Button(lz(en: "Send anyway", de: "Trotzdem senden", fr: "Envoyer quand même", es: "Enviar de todos modos", pt: "Enviar mesmo assim", it: "Invia comunque", zh: "仍然发送", tr: "Yine de gönder", ru: "Всё равно отправить", pl: "Wyślij mimo to")) {
                if let file = fileToCopy, let target = pendingCopyTarget {
                    copyFile(file, to: target)
                }
                pendingCopyTarget = nil
            }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {
                fileToCopy = nil
                pendingCopyTarget = nil
            }
        } message: {
            Text(lz(en: "The G-Code is not modified. The print may not work correctly on a different printer type.", de: "Der G-Code wird nicht angepasst. Der Druck funktioniert auf einem anderen Druckertyp möglicherweise nicht korrekt.", fr: "Le G-Code n'est pas modifié. L'impression peut ne pas fonctionner correctement sur un type d'imprimante différent.", es: "El G-Code no se modifica. La impresión puede no funcionar correctamente en un tipo de impresora diferente.", pt: "O G-Code não é modificado. A impressão pode não funcionar corretamente em um tipo de impressora diferente.", it: "Il G-Code non viene modificato. La stampa potrebbe non funzionare correttamente su un tipo di stampante diverso.", zh: "G-Code 不会被修改。在不同类型的打印机上可能无法正常打印。", tr: "G-Code değiştirilmez. Baskı farklı bir yazıcı türünde doğru çalışmayabilir.", ru: "G-Code не изменяется. На принтере другого типа печать может пойти неправильно.", pl: "G-Code nie jest modyfikowany. Druk na innym typie drukarki może nie działać poprawnie."))
        }
        .sheet(isPresented: $showCopyPicker) {
            NavigationView {
                List(otherServices, id: \.baseURL) { target in
                    Button(action: {
                        showCopyPicker = false
                        if let file = fileToCopy {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                requestCopy(file, to: target)
                            }
                        }
                    }) {
                        HStack(spacing: 14) {
                            Image(systemName: "printer.fill").foregroundColor(.blue).frame(width: 28)
                            Text(target.name).font(.subheadline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
                .navigationTitle(lz(en: "Send to printer", de: "Senden an Drucker", fr: "Envoyer à", es: "Enviar a", pt: "Enviar para a impressora", it: "Invia alla stampante", zh: "发送到打印机", tr: "Yazıcıya gönder", ru: "Отправить на принтер", pl: "Wyślij do drukarki"))
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarItems(trailing: Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj")) {
                    showCopyPicker = false
                })
            }
            .presentationDetents([.medium])
        }
        .overlay {
            if isCopying || previewLoading != nil {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView().scaleEffect(1.4).tint(.white)
                        Text(isCopying ? lz(en: "Copying…", de: "Kopieren…", fr: "Copie en cours…", es: "Copiando…", pt: "Copiando…", it: "Copia in corso…", zh: "正在复制…", tr: "Kopyalanıyor…", ru: "Копирование…", pl: "Kopiowanie…")
                                       : lz(en: "Loading G-code…", de: "G-Code wird geladen…", fr: "Chargement du G-code…", es: "Cargando G-code…", pt: "Carregando G-code…", it: "Carico il G-code…", zh: "正在加载 G-code…", tr: "G-code yükleniyor…", ru: "Загрузка G-code…", pl: "Wczytywanie G-code…"))
                            .font(.subheadline).foregroundColor(.white)
                    }
                    .padding(32)
                    .background(Color(.systemGray5).opacity(0.95))
                    .cornerRadius(16)
                }
            }
        }
    }
}

// MARK: - Firmware Config View (Expert Mode)
struct FirmwareConfigView: View {
    let baseURL: String

    var body: some View {
        if let url = URL(string: baseURL + "/firmware-config/") {
            WebView(url: url)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

// MARK: - PrintControlView
/// Phone on its side: emergency stop, input lock and edit at the foot of the
/// printer's side rail.
struct RailActions: View {
    @ObservedObject var printer: PrinterService
    var body: some View {
        VStack(spacing: 2) {
            if (printer.printState == "printing" || printer.printState == "paused") && !printer.isViaLiveActivity {
                railButton(icon: "exclamationmark.octagon.fill", label: lz(en: "Emergency stop", de: "Not-Aus", fr: "Arrêt d'urgence", es: "Parada de emergencia", pt: "Parada de emergência", it: "Arresto di emergenza", zh: "紧急停止", tr: "Acil durdurma", ru: "Аварийная остановка", pl: "Zatrzymanie awaryjne"), tint: .red) {
                    printer.emergencyRequest += 1
                }
            }
            railButton(icon: printer.inputLocked ? "lock.fill" : "lock.open",
                       label: printer.inputLocked
                        ? lz(en: "Unlock input", de: "Eingabe entsperren", fr: "Déverrouiller la saisie", es: "Desbloquear entrada", pt: "Desbloquear entrada", it: "Sblocca input", zh: "解锁输入", tr: "Girişin kilidini aç", ru: "Разблокировать ввод", pl: "Odblokuj wprowadzanie")
                        : lz(en: "Lock input", de: "Eingabe sperren", fr: "Verrouiller la saisie", es: "Bloquear entrada", pt: "Bloquear entrada", it: "Blocca input", zh: "锁定输入", tr: "Girişi kilitle", ru: "Заблокировать ввод", pl: "Zablokuj wprowadzanie"),
                       tint: printer.inputLocked ? .orange : nil) {
                haptic(printer.inputLocked ? .light : .medium)
                withAnimation(.easeInOut(duration: 0.2)) { printer.inputLocked.toggle() }
            }
            railButton(icon: printer.dashEditing ? "checkmark" : "ellipsis.circle",
                       label: printer.dashEditing
                        ? lz(en: "Done", de: "Fertig", fr: "Terminé", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")
                        : lz(en: "Edit", de: "Bearbeiten", fr: "Modifier", es: "Editar", pt: "Editar", it: "Modifica", zh: "编辑", tr: "Düzenle", ru: "Изменить", pl: "Edytuj"),
                       selected: printer.dashEditing) {
                printer.dashEditing.toggle()
            }
        }
        .padding(4)
        .modifier(RailGlass())
    }

    private func railButton(icon: String, label: String, selected: Bool = false, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint ?? (selected ? Color.accentColor : Color.primary))
                .frame(width: 42, height: 40)
                .background { if selected { Capsule().fill(Color.primary.opacity(0.1)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct PrintControlView: View {
    let printerService: PrinterService
    var printerID: String = ""
    var themeColorKey: String = "blue"
    var allServices: [PrinterService] = []
    // Restored per printer on relaunch (Dashboard / Files / Klipper / …), like
    // the root tab and the printer page already are. A plain @State reset to
    // the dashboard every time the app was closed.
    @State private var selectedTab = 0
    @State private var restoredTab = false
    @State private var pickerWidth: CGFloat = 0
    @AppStorage("expert_mode_enabled") private var expertModeEnabled: Bool = false
    @AppStorage("show_timelapse_tab") private var showTimelapseTab: Bool = true
    @AppStorage("show_klipper_tab") private var showKlipperTab: Bool = true
    @AppStorage("show_files_tab") private var showFilesTab: Bool = true

    private var showFirmwareTab: Bool {
        expertModeEnabled && printerService.printerType == .snapmakerU1
    }

    /// A phone on its side (not the Duo, not an iPad): height is short, so the
    /// title bar and the Dashboard/Files/… bar give way to a rail on the side.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject private var landscapeSide = LandscapeSide.shared
    private var phoneLandscape: Bool {
        landscapeSide.phoneLandscape
    }
    /// iPhone Duo half open, lying like a laptop: the upright half is all
    /// camera — no title row and no Dashboard/Files/… bar (lock and emergency
    /// stop move onto the camera picture, see DashboardView.tabletopMonitor).
    @ObservedObject private var duoPose = DuoState.shared
    private var tabletop: Bool { duoPose.tabletop || duoPose.standing }

    private struct SubTab: Identifiable { let id: Int; let title: String; let icon: String }
    private var subTabs: [SubTab] {
        var t = [SubTab(id: 0, title: "Dashboard", icon: "square.grid.2x2.fill")]
        if showFilesTab { t.append(SubTab(id: 1, title: lz(en: "Files", de: "Dateien", fr: "Fichiers", es: "Archivos", pt: "Arquivos", it: "File", zh: "文件", tr: "Dosyalar", ru: "Файлы", pl: "Pliki"), icon: "folder.fill")) }
        if showKlipperTab { t.append(SubTab(id: 2, title: "Klipper", icon: "chevron.left.forwardslash.chevron.right")) }
        if showTimelapseTab { t.append(SubTab(id: 3, title: "Timelapse", icon: "video.fill")) }
        if showFirmwareTab { t.append(SubTab(id: 4, title: lz(en: "Config", de: "Konfiguration", fr: "Config", es: "Config", pt: "Configuração", it: "Configurazione", zh: "配置", tr: "Config", ru: "Config", pl: "Config"), icon: "gearshape.fill")) }
        return t
    }

    /// Landscape: the page's own controls on the side, upright — the pages
    /// (Dashboard, Files, …) on top, the dashboard's buttons (emergency stop,
    /// input lock, edit) below.
    private var sideRail: some View {
        VStack(spacing: 10) {
            // Emergency stop, lock and edit on top, the Dashboard/Files/… tabs below.
            if selectedTab == 0 {
                // Its own view: PrintControlView doesn't watch the printer
                // (it would redraw on every status poll), these buttons must.
                RailActions(printer: printerService)
            }
            Spacer(minLength: 0)
            if hasSubTabs {
                VStack(spacing: 2) {
                    ForEach(subTabs) { t in
                        railButton(icon: t.icon, label: t.title, selected: selectedTab == t.id) {
                            haptic(.light); selectedTab = t.id
                        }
                    }
                }
                .padding(4)
                .modifier(RailGlass())
            }
        }
        .padding(.vertical, 8)
        .padding(.trailing, 6)
    }

    private func railButton(icon: String, label: String, selected: Bool = false, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint ?? (selected ? Color.accentColor : Color.primary))
                .frame(width: 42, height: 40)
                .background { if selected { Capsule().fill(Color.primary.opacity(0.1)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Only the dashboard left (Files, Klipper, Timelapse, Config all off in
    /// Settings → Advanced): then there is no bar to choose from at all.
    private var hasSubTabs: Bool { showFilesTab || showKlipperTab || showTimelapseTab || showFirmwareTab }

    /// A segment of the Dashboard/Files/… picker. On the closed iPhone Duo the
    /// cover display beside its camera strip leaves too little room for the
    /// words ("Dashb…", "Timelap…") — there they become symbols.
    @ViewBuilder private func subTab(_ title: String, icon: String) -> some View {
        // iPhone: with all five pages the words were cut off too
        // ("Dashbo…", "Konfigur…").
        if DuoState.shared.isFoldable || subTabs.count >= 5, pickerWidth > 0, pickerWidth < 390 {
            Image(systemName: icon).accessibilityLabel(title)
        } else {
            Text(title)
        }
    }

    var themeColor: Color {
        if let c = Color(hex: themeColorKey) { return c }
        return appThemes.first { $0.key == themeColorKey }?.color ?? .blue
    }

    // The Dashboard/Files/… bar lies over the page and slides up with the
    // finger, point for point, as Safari's bars do: nothing below it moves or
    // jumps (taking it out of the layout made the page jump by its height).
    // Let go half-way and it settles fully in or out; at the top it is always in.
    @State private var pickerHeight: CGFloat = 0
    /// The side margins the system already gives this page (phone on its
    /// side: the island's width, on both sides) — the rail room is added
    /// only beyond them, not on top.
    @State private var systemSides = EdgeInsets()
    @State private var pickerShift: CGFloat = 0
    @State private var lastScrollY: CGFloat = 0
    @State private var pickerBottom: CGFloat = 0

    private func scrolled(_ y: CGFloat) {
        let d = y - lastScrollY
        lastScrollY = y
        if y <= 0 { if pickerShift != 0 { pickerShift = 0 }; return }
        let shift = min(max(pickerShift + d, 0), pickerHeight)
        if shift != pickerShift { pickerShift = shift }
    }

    private func scrollStopped() {
        guard pickerShift > 0, pickerShift < pickerHeight else { return }
        withAnimation(.snappy(duration: 0.22)) {
            pickerShift = pickerShift > pickerHeight / 2 ? pickerHeight : 0
        }
    }

    var body: some View {
        NavigationView {
            ZStack(alignment: .top) {
                if selectedTab == 0 || tabletop { DashboardView(printer: printerService, printerID: printerID, barBottom: tabletop ? 0 : pickerBottom, onScroll: scrolled, onScrollIdle: scrollStopped) }
                else if selectedTab == 1 && showFilesTab { FilesView(printer: printerService, allServices: allServices)
                    .modifier(ReportScroll(onScroll: scrolled, onIdle: scrollStopped))
                    .safeAreaPadding(.top, pickerHeight) }
                else if selectedTab == 2 && showKlipperTab {
                    if let klipperURL = URL(string: printerService.baseURL) {
                        WebView(url: klipperURL)
                            .ignoresSafeArea(edges: .bottom)
                            .padding(.top, pickerHeight)
                    }
                } else if selectedTab == 3 && showTimelapseTab {
                    TimelapseView(baseURL: printerService.baseURL, apiKey: printerService.apiKey)
                        .modifier(ReportScroll(onScroll: scrolled, onIdle: scrollStopped))
                        .safeAreaPadding(.top, pickerHeight)
                } else if selectedTab == 4 && showFirmwareTab {
                    FirmwareConfigView(baseURL: printerService.baseURL)
                        .safeAreaPadding(.top, pickerHeight)
                } else {
                    DashboardView(printer: printerService, printerID: printerID, barBottom: pickerBottom, onScroll: scrolled, onScrollIdle: scrollStopped)
                        .onAppear { selectedTab = 0 }
                }
                ZStack(alignment: .top) {
                  if hasSubTabs && !phoneLandscape && !tabletop {
                        Picker("", selection: $selectedTab) {
                            subTab("Dashboard", icon: "square.grid.2x2.fill").tag(0)
                            if showFilesTab {
                                subTab(lz(en: "Files", de: "Dateien", fr: "Fichiers", es: "Archivos", pt: "Arquivos", it: "File", zh: "文件", tr: "Dosyalar", ru: "Файлы", pl: "Pliki"), icon: "folder.fill").tag(1)
                            }
                            if showKlipperTab {
                                subTab("Klipper", icon: "chevron.left.forwardslash.chevron.right").tag(2)
                            }
                            if showTimelapseTab {
                                subTab("Timelapse", icon: "video.fill").tag(3)
                            }
                            if showFirmwareTab {
                                subTab(lz(en: "Config", de: "Konfiguration", fr: "Config", es: "Config", pt: "Configuração", it: "Configurazione", zh: "配置", tr: "Config", ru: "Config", pl: "Config"), icon: "gearshape.fill").tag(4)
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pickerWidth = $0 }
                        .pickerStyle(.segmented)
                        // Liquid glass, as Safari's bars: the page runs beneath it.
                        .modifier(TabBarGlass())
                        // Tight under the title bar so the tiles get the room.
                        .padding(.horizontal).padding(.top, 2).padding(.bottom, 8)
                        .onAppear {
                            guard !restoredTab else { return }
                            restoredTab = true
                            let saved = UserDefaults.standard.integer(forKey: "last_subtab_\(printerID)")
                            // Only a tab that still exists (its feature may have been switched off).
                            let ok = saved == 0 || (saved == 1 && showFilesTab) || (saved == 2 && showKlipperTab)
                                || (saved == 3 && showTimelapseTab) || (saved == 4 && showFirmwareTab)
                            if ok { selectedTab = saved }
                        }
                        #if DEBUG
                        // Testing aid (debug builds only): paxxmaker://tab?sub=N
                        .onReceive(NotificationCenter.default.publisher(for: .paxxDebugSubTab)) { n in
                            if let i = n.object as? Int { selectedTab = i }
                        }
                        #endif
                        .onChange(of: selectedTab) { _, v in
                            UserDefaults.standard.set(v, forKey: "last_subtab_\(printerID)")
                        }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pickerHeight = $0 }
                    .offset(y: -pickerShift)
                    .opacity(pickerHeight > 0 ? 1 - Double(pickerShift / pickerHeight) : 1)
                    .allowsHitTesting(pickerShift < pickerHeight / 2)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { pickerBottom = $0 }
            }
            // The page reaches up under the title bar (the Dashboard/Files
            // bar lies over it), so iOS's own soft edge never sees the bar —
            // scrolled tiles ran sharp under the printer name. A soft blur
            // of our own there, once the page is scrolled.
            .overlay(alignment: .top) {
                if !phoneLandscape && !tabletop {
                    GeometryReader { g in
                        Rectangle().fill(.ultraThinMaterial)
                            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                         .init(color: .black, location: 0.5),
                                                         .init(color: .clear, location: 1)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(height: g.safeAreaInsets.top + 28)
                            .ignoresSafeArea(edges: .top)
                    }
                    .opacity(lastScrollY > 4 ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: lastScrollY > 4)
                    .allowsHitTesting(false)
                }
            }
            .onChange(of: selectedTab) { _, _ in pickerShift = 0; lastScrollY = 0 }
            // Bar gone: no room kept for it, and back to the dashboard.
            .onChange(of: hasSubTabs, initial: true) { _, has in
                if !has { pickerHeight = 0; pickerShift = 0; selectedTab = 0 }
            }
            // On its side the bar moves into the side rail: no room kept on top.
            .onChange(of: phoneLandscape, initial: true) { _, land in
                if land { pickerHeight = 0; pickerShift = 0 }
            }
            .onChange(of: tabletop, initial: true) { _, t in
                if t { pickerHeight = 0; pickerShift = 0 }
            }
            .safeAreaInset(edge: .leading, spacing: 0) {
                if phoneLandscape {
                    sideRail.transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            // On its side the page gets no side insets from the pager: the
            // room is laid out here — the app rail on the right, the camera
            // cut-out only on its own side, the rest used to the edge.
            .safeAreaPadding(.leading, phoneLandscape ? max(8, LandscapeMetrics.pageRailGap(landscapeSide.islandOnLeft) - systemSides.leading) : 0)
            .safeAreaPadding(.trailing, phoneLandscape ? max(0, LandscapeMetrics.contentTrailing(landscapeSide.islandOnLeft) - systemSides.trailing) : 0)
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { systemSides = $0 }
            // A little air at the screen's top and bottom edges (no status bar there).
            .safeAreaPadding(.vertical, phoneLandscape ? 8 : 0)
            .animation(.smooth(duration: 0.3), value: landscapeSide.islandOnLeft)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                printerService.themeHex = themeColor.hexString
                printerService.writeWidgetData()
                WidgetCenter.shared.reloadAllTimelines()
            }
            .onChange(of: themeColorKey) {
                printerService.themeHex = themeColor.hexString
                printerService.writeWidgetData()
                WidgetCenter.shared.reloadAllTimelines()
            }
            .background(
                ZStack {
                    LinearGradient(
                        colors: [themeColor.opacity(0.45), themeColor.opacity(0.15)],
                        startPoint: .top, endPoint: .bottom
                    )
                    LinearGradient(
                        colors: [Color.white.opacity(0.04), Color.clear],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                }
                .ignoresSafeArea()
            )
            .modifier(PrinterTitle(printer: printerService))
            // Phone on its side: no title bar — its buttons are in the side rail.
            .toolbar(phoneLandscape || tabletop ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .modifier(SoftTopEdge())
        }
        .navigationViewStyle(.stack)
        .tint(readableTint)
    }

    /// Tint for text and buttons. A very light theme colour (yellow, light
    /// green …) is darkened in light mode — yellow text on the light dialogs
    /// and tiles was hard to read. Dark mode keeps the colour as it is; the
    /// page background keeps `themeColor` either way.
    private var readableTint: Color {
        let base = UIColor(themeColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a) else { return themeColor }
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        guard lum > 0.55 else { return themeColor }
        var h: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0
        base.getHue(&h, saturation: &sat, brightness: &bri, alpha: &a)
        let darker = UIColor(hue: h, saturation: min(1, sat * 1.05), brightness: bri * 0.45 / lum, alpha: 1)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? base : darker })
    }
}

/// Printer name in the bar as before (20 pt bold, the orange lock line
/// underneath while locked) — but centred on the SCREEN. A principal item is
/// only centred between the bar buttons, and the right side has two of them;
/// so the view measures where it landed and shifts itself to the middle.
extension EnvironmentValues {
    /// A page of the split screen: the tab bar shows "Splitscreen", not this
    /// printer, so the page keeps its own name in the bar.
    @Entry var printerInSplit: Bool = false
}

struct PrinterTitle: ViewModifier {
    @ObservedObject var printer: PrinterService
    /// iPhone Duo: this printer's page (global) — the name is centred on it,
    /// as the phone centres it on its screen.
    @State private var pageFrame: CGRect? = nil
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.printerInSplit) private var inSplit
    /// iPad, full width: the floating tab bar at the top already shows this
    /// printer's name (the selected tab). The title row under it only
    /// repeated it — and after turning the iPad iOS put it into the tab
    /// bar's row, hidden behind it. (The lock button shows the lock.)
    private var nameInTabBar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && hSize == .regular && !DuoState.shared.isFoldable && !inSplit
    }
    /// iPad: the bar sometimes moves up into the floating tab bar's row
    /// (seen after turning, and on some printer pages). In the middle the name
    /// would then sit behind the tab bar — so there it moves to the left.
    /// Whichever slot shows it measures the row; the row's height doesn't
    /// depend on the slot, so this can't flip back and forth.
    @State private var barInTabRow = false
    private var rowProbe: some View {
        Color.clear.onGeometryChange(for: Bool.self) { $0.frame(in: .global).midY < 72 } action: { v in
            if v != barInTabRow { barInTabRow = v }
        }
    }
    func body(content: Content) -> some View {
        content
            .navigationTitle(nameInTabBar ? "" : printer.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !nameInTabBar || !barInTabRow {
                    ToolbarItem(placement: .principal) {
                        PrinterTitleView(printer: printer, pageFrame: pageFrame)
                            .background { if nameInTabBar { rowProbe } }
                    }
                } else if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) { PrinterTitleView(printer: printer).background { rowProbe } }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { PrinterTitleView(printer: printer).background { rowProbe } }
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                guard DuoState.shared.isFoldable else { return }
                if let f = pageFrame, abs(f.minX - r.minX) < 0.5, abs(f.width - r.width) < 0.5 { return }
                pageFrame = r
            }
    }
}

/// A bar title centred on a given x (global) instead of where the bar puts
/// it. The bar gives a title only its own width, so there is no slot to
/// measure: the title measures itself (outside its offset, so the shift
/// doesn't feed back) and moves by the difference — kept between `minX` and
/// `maxX` (e.g. clear of the bar buttons) when they are given.
struct CentredBarTitle<Content: View>: View {
    let targetMidX: CGFloat?
    var minX: CGFloat? = nil
    var maxX: CGFloat? = nil
    @ViewBuilder var content: Content
    @State private var own: CGRect = .zero

    /// Shrinks the title (down to 60 %) when it is wider than the room between
    /// minX and maxX — in a narrow split page it otherwise ran under a button.
    private var scale: CGFloat {
        guard let lo = minX, let hi = maxX, own.width > 0 else { return 1 }
        return min(1, max(0.6, (hi - lo) / own.width))
    }

    private var shift: CGFloat {
        guard let t = targetMidX, own.width > 0 else { return 0 }
        let half = own.width * scale / 2          // scaleEffect keeps the centre
        var s = t - own.midX
        if let hi = maxX { s = min(s, hi - (own.midX + half)) }
        if let lo = minX { s = max(s, lo - (own.midX - half)) }
        return s
    }

    var body: some View {
        content
            .fixedSize()
            .scaleEffect(scale)
            .offset(x: shift)
            .background {
                Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                    if abs(r.minX - own.minX) > 0.5 || abs(r.width - own.width) > 0.5 || abs(r.minY - own.minY) > 0.5 { own = r }
                }
            }
    }
}

struct PrinterTitleView: View {
    @ObservedObject var printer: PrinterService
    var pageFrame: CGRect? = nil
    /// Natural width of the name (iPhone), to shrink it beside the bar buttons.
    @State private var titleWidth: CGFloat = 0
    @ObservedObject private var barMetrics = DuoBarMetrics.shared
    @AppStorage("app_language") private var appLanguage: String = "en"

    var body: some View {
        // The iPad's bar is wide enough that the two buttons on the right
        // barely move the middle — and the greedy height the measuring needs
        // pushed the name onto a line of its own below them. So the trick
        // stays where it is needed: on the iPhone.
        // iPhone Duo: its camera strip makes the window's middle the wrong
        // middle — centred on the printer's own page instead (with two
        // printers side by side, each in the middle of its half).
        if DuoState.shared.isFoldable {
            // Kept clear of the button capsule at the page's right edge (its
            // width measured on the dashboard; a typical one until then).
            let reserve = (barMetrics.trailingWidth[ObjectIdentifier(printer)] ?? 120) + 16 + 10
            CentredBarTitle(targetMidX: pageFrame?.midX,
                            // clear of the round emergency-stop button on the left
                            minX: pageFrame.map { $0.minX + 16 + 52 },
                            maxX: pageFrame.map { $0.maxX - reserve }) { titleStack }
        } else if UIDevice.current.userInterfaceIdiom == .pad {
            titleStack.fixedSize()
                .animation(.easeInOut(duration: 0.2), value: printer.inputLocked)
        } else {
            centredOnScreen
        }
    }

    private var titleStack: some View {
        VStack(spacing: 0) {
            Text(printer.name)
                .font(.system(size: printer.inputLocked ? 18 : 20, weight: .bold))
                .lineLimit(1)
            if printer.inputLocked {
                HStack(spacing: 3) {
                    Image(systemName: "lock.fill")
                    Text(lz(en: "Input lock active", de: "Eingabesperre aktiv", fr: "Verrouillage de la saisie actif", es: "Bloqueo de entrada activo", pt: "Bloqueio de entrada ativo", it: "Blocco input attivo", zh: "输入锁定已启用", tr: "Giriş kilidi etkin", ru: "Блокировка ввода включена", pl: "Blokada wprowadzania aktywna"))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.orange)
                .lineLimit(1)
            }
        }
    }

    private var centredOnScreen: some View {
        GeometryReader { g in
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.bounds
                ?? UIScreen.main.bounds
            let screenMid = window.midX
            // Room around the screen's middle between the emergency-stop button
            // (left, ~67 pt) and the lock/menu capsule (right, ~135 pt). On a
            // 6.1" iPhone "Snapmaker U1" ran into the capsule — shrink it a
            // little (never below 70 %) instead; it stays centred.
            let half = max(0, min(screenMid - 67, window.width - 135 - screenMid))
            let scale: CGFloat = titleWidth > 0 ? min(1, max(0.7, 2 * half / titleWidth)) : 1
            titleStack
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                    if abs(w - titleWidth) > 0.5 { titleWidth = w }
                }
                .scaleEffect(scale)
            .frame(width: g.size.width, height: g.size.height)
            .offset(x: screenMid - g.frame(in: .global).midX)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.2), value: printer.inputLocked)
    }
}

// MARK: - Printer Pager (home-screen swipe between printers)
struct PrinterPagerView: View {
    let printers: [(PrinterConfig, PrinterService)]
    let allServices: [PrinterService]
    @Binding var currentPage: Int
    @ObservedObject private var duo = DuoState.shared
    /// The paged view's own width — the key it is rebuilt by (see below).
    @State private var pagerWidth: CGFloat = 0
    /// iPad: the width the pages were last built for (see the `.id` below).
    @State private var padPagerWidth: CGFloat = 0
    /// Phone on its side: like the Duo — side insets respected (camera
    /// cut-out, the tab rail), the printer's colour running under them.
    @ObservedObject private var landscapeSide = LandscapeSide.shared
    private var phoneLandscape: Bool { landscapeSide.phoneLandscape }
    /// Only the Duo: the phone keeps its pages across the whole screen (the
    /// page lays out its own side room) and is not rebuilt when turned —
    /// that rebuild made turning jerky.
    private var sideAware: Bool { duo.isFoldable }

    var body: some View {
        ZStack {
            // The printer's colour behind the pages — also under the hidden
            // tab bar's strip of a phone on its side.
            if sideAware || phoneLandscape {
                // The side strip (camera, clock, tab bar) in the printer's colour.
                let cfg = printers[safe: currentPage]?.0
                let gkey = cfg?.themeColor ?? "blue"
                let gc = Color(hex: gkey) ?? appThemes.first { $0.key == gkey }?.color ?? .blue
                // Standing on the outer display: black, a frame for the camera.
                if duo.standing {
                    Color.black.ignoresSafeArea()
                } else {
                    LinearGradient(colors: [gc.opacity(0.45), gc.opacity(0.15)], startPoint: .top, endPoint: .bottom)
                        .background(Color(.systemBackground))
                        .ignoresSafeArea()
                }

            }
            // Don't build the paged TabView until printers are loaded. During
            // the brief launch window the list is empty, and an empty paged
            // TabView writes its selection back to 0 — which would overwrite
            // the restored "last printer page".
            if printers.isEmpty {
                Color.clear
            } else if duo.standing, let pair = printers[safe: currentPage] ?? printers.first {
                // iPhone Duo standing on its outer display: this printer's
                // camera over the whole screen — outside the paged view, whose
                // pages are cut off at the side strip.
                DashboardView(printer: pair.1, printerID: pair.0.id.uuidString)
                    .ignoresSafeArea()
            } else {
            TabView(selection: $currentPage) {
                ForEach(Array(printers.enumerated()), id: \.0) { idx, pair in
                    PrintControlView(
                        printerService: pair.1,
                        printerID: pair.0.id.uuidString,
                        themeColorKey: pair.0.themeColor,
                        allServices: allServices
                    )
                    // Closed iPhone Duo: a page built while swiping in gets the
                    // trimmed side inset at once — it showed the empty band
                    // until something else re-ran the correction.
                    .onAppear {
                        guard duo.isFoldable else { return }
                        DispatchQueue.main.async { DuoCoverInsets.apply() }
                    }
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { w in
                if pagerWidth != w { pagerWidth = w }
                // iPad: rebuilt once the turn is over — built during it, the
                // new title bar slid its name behind the floating tab bar.
                guard UIDevice.current.userInterfaceIdiom == .pad else { return }
                if padPagerWidth == 0 { padPagerWidth = w; return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if pagerWidth == w, padPagerWidth != w { padPagerWidth = w }
                }
            }
            // iPhone Duo: turned (or folded) the paged view kept the page size
            // it had while the window changed — as wide as the whole window
            // (the side strip's inset arrives a moment later) and shifted, cut
            // off at both sides. Built afresh for each width it really gets;
            // the printer shown stays (the selection lives outside).
            // iPad: the same when turned — the title bar stayed where the
            // upright layout had it (up in the clock row, the name squeezed
            // under the tab bar) and the camera pictures kept their old size.
            .id(sideAware ? Int(pagerWidth) : Int(padPagerWidth))
            .onChange(of: currentPage) { _, _ in
                guard duo.isFoldable else { return }
                for delay in [0.0, 0.2, 0.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { DuoCoverInsets.apply() }
                }
            }
            // iPhone Duo: its camera, clock and the side tab bar sit on ONE side
            // only. A pager that ignores the side insets lays each page out
            // across them — the content was cut off on the left and the header
            // buttons slid under the camera. There only the bottom is ignored.
            .ignoresSafeArea(sideAware ? .container : .all, edges: sideAware ? .bottom : .all)
            }

            // Page dots — shown only when there are multiple printers
            // (not over the camera when the Duo stands on its outer display).
            if printers.count > 1 && !duo.standing {
                VStack {
                    Spacer()
                    HStack(spacing: 7) {
                        ForEach(0..<printers.count, id: \.self) { idx in
                            Capsule()
                                .fill(idx == currentPage
                                      ? Color.white
                                      : Color.white.opacity(0.35))
                                .frame(width: idx == currentPage ? 18 : 6, height: 6)
                                .animation(.spring(response: 0.28, dampingFraction: 0.72), value: currentPage)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Settings View
struct PrinterThemePickerRow: View {
    @Binding var selectedTheme: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "paintpalette.fill")
                    .foregroundColor(appThemes.first { $0.key == selectedTheme }?.color ?? .blue)
                    .frame(width: 28)
                Text(lz(en: "Background Color", de: "Hintergrundfarbe", fr: "Couleur de fond", es: "Color de fondo", pt: "Cor de Fundo", it: "Colore di Sfondo", zh: "背景颜色", tr: "Arka plan rengi", ru: "Цвет фона", pl: "Kolor tła"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                ForEach(appThemes, id: \.key) { theme in
                    Button(action: { selectedTheme = theme.key }) {
                        ZStack {
                            Circle()
                                .fill(theme.color)
                                .frame(width: 38, height: 38)
                                .shadow(color: theme.color.opacity(selectedTheme == theme.key ? 0.5 : 0), radius: 6)
                            if selectedTheme == theme.key {
                                Circle().strokeBorder(.white, lineWidth: 2.5).frame(width: 38, height: 38)
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .animation(.spring(response: 0.3), value: selectedTheme)
                }
            }
            .padding(.bottom, 4)
        }
        .padding(.vertical, 4)
    }
}

struct ThemePickerRow: View {
    @AppStorage("app_theme_color") private var selectedTheme: String = "blue"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "paintpalette.fill").foregroundColor(appTintColor()).frame(width: 28)
                Text(lz(en: "App Color", de: "App-Farbe", fr: "Couleur de l'app", es: "Color de la app", pt: "Cor do App", it: "Colore App", zh: "应用颜色", tr: "Uygulama rengi", ru: "Цвет приложения", pl: "Kolor aplikacji"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                ForEach(appThemes, id: \.key) { theme in
                    Button(action: { selectedTheme = theme.key }) {
                        ZStack {
                            Circle()
                                .fill(theme.color)
                                .frame(width: 38, height: 38)
                                .shadow(color: theme.color.opacity(selectedTheme == theme.key ? 0.5 : 0), radius: 6)
                            if selectedTheme == theme.key {
                                Circle()
                                    .strokeBorder(.white, lineWidth: 2.5)
                                    .frame(width: 38, height: 38)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .animation(.spring(response: 0.3), value: selectedTheme)
                }
            }
            .padding(.bottom, 4)
        }
        .padding(.vertical, 4)
    }
}
