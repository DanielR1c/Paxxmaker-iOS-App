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

// MARK: - Donation Manager (StoreKit 2)
@MainActor
class DonationManager: ObservableObject {
    static let onetimeSmallID = "onetimesupport1.99"
    static let onetimeLargeID = "onetimesupport4.99"
    static let monthlyID = "Support1.99monthly"
    static let annualID = "Support9.99annual"
    static let allIDs = [onetimeSmallID, onetimeLargeID, monthlyID, annualID]

    @Published var onetimeSmallProduct: Product?
    @Published var onetimeLargeProduct: Product?
    @Published var monthlyProduct: Product?
    @Published var annualProduct: Product?
    @Published var isPurchasing = false
    @Published var purchaseSuccess = false
    @Published var isSubscribed = false
    @Published var activeSubscriptionID: String? = nil
    @Published var didFinishLoading = false
    @Published var errorMessage: String?
    private var updatesTask: Task<Void, Never>?

    init() {
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let tx) = result {
                    await tx.finish()
                    if tx.productType == .autoRenewable {
                        // Re-check ground truth rather than assuming the update means active.
                        // Transaction.updates fires for renewals AND expirations/revocations,
                        // so a stale sandbox transaction can set isSubscribed = true incorrectly.
                        await self?.checkSubscriptionStatus()
                    } else {
                        await MainActor.run { self?.purchaseSuccess = true }
                    }
                }
            }
        }
        Task { await load(); await checkSubscriptionStatus() }
    }

    deinit { updatesTask?.cancel() }

    func load() async {
        do {
            let loaded = try await Product.products(for: Self.allIDs)
            for p in loaded {
                switch p.id {
                case Self.onetimeSmallID: onetimeSmallProduct = p
                case Self.onetimeLargeID: onetimeLargeProduct = p
                case Self.monthlyID: monthlyProduct = p
                case Self.annualID: annualProduct = p
                default: break
                }
            }
        } catch {}
        didFinishLoading = true
    }

    var hasProducts: Bool {
        onetimeSmallProduct != nil || onetimeLargeProduct != nil || monthlyProduct != nil || annualProduct != nil
    }

    func checkSubscriptionStatus() async {
        var foundID: String? = nil
        outer: for id in [Self.monthlyID, Self.annualID] {
            for await result in Transaction.currentEntitlements(for: id) {
                if case .verified(let tx) = result,
                   tx.revocationDate == nil,
                   tx.expirationDate.map({ $0 > Date() }) ?? true {
                    foundID = tx.productID
                    break outer
                }
            }
        }
        await MainActor.run {
            isSubscribed = foundID != nil
            activeSubscriptionID = foundID
        }
    }

    func purchase(_ product: Product) async {
        isPurchasing = true
        defer { isPurchasing = false }
        errorMessage = nil
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let tx) = verification {
                    await tx.finish()
                    purchaseSuccess = true
                    if product.type == .autoRenewable {
                        isSubscribed = true
                        activeSubscriptionID = product.id
                    }
                }
            default: break
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Command Editor Sheet
let commandColorPalette: [(hex: String, color: Color)] = [
    ("8B5CF6", .purple), ("6366F1", .indigo), ("3B82F6", .blue), ("0EA5E9", Color(red:0.05,green:0.65,blue:0.91)),
    ("14B8A6", .teal),   ("22C55E", .green),  ("84CC16", Color(red:0.52,green:0.80,blue:0.09)), ("EAB308", Color(red:0.92,green:0.70,blue:0.03)),
    ("F97316", .orange), ("EF4444", .red),    ("EC4899", .pink),  ("A855F7", Color(red:0.66,green:0.33,blue:0.97)),
    ("64748B", Color(red:0.39,green:0.46,blue:0.54)), ("374151", Color(red:0.22,green:0.25,blue:0.32)),
]

let commandSymbolPalette: [String] = [
    "terminal.fill", "chevron.right.2", "gearshape.fill", "wrench.and.screwdriver.fill",
    "flame.fill", "snowflake", "thermometer.medium", "fan.fill",
    "arrow.trianglehead.2.clockwise", "arrow.up.circle.fill", "arrow.down.circle.fill", "arrow.2.squarepath",
    "paintbrush.fill", "trash.circle.fill", "bolt.fill", "wand.and.stars",
    "pause.circle.fill", "stop.circle.fill", "play.circle.fill", "repeat",
    "doc.text.fill", "hammer.fill", "bandage.fill", "checkmark.circle.fill",
]

struct CommandEditorSheet: View {
    @Binding var command: CustomCommand
    let isNew: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(lz(en: "Command", de: "Befehl", fr: "Commande", es: "Comando", pt: "Comando", it: "Comando", zh: "命令", tr: "Komut", ru: "Команда", pl: "Polecenie"))) {
                    TextField(lz(en: "Name (e.g. Clean Nozzle)", de: "Name (z.B. Düse reinigen)", fr: "Nom", es: "Nombre", pt: "Nome (ex.: Limpar Bico)", it: "Nome (es. Pulisci Ugello)", zh: "名称（例如：清洁喷嘴）", tr: "Ad (örn. Nozulu Temizle)", ru: "Название (напр. Очистить сопло)", pl: "Nazwa (np. Wyczyść dyszę)"),
                              text: $command.name)
                    TextField(lz(en: "GCode / Macro", de: "GCode / Makro", fr: "GCode / Macro", es: "GCode / Macro", pt: "GCode / Macro", it: "GCode / Macro", zh: "GCode / 宏", tr: "GCode / Makro", ru: "GCode / макрос", pl: "GCode / makro"), text: $command.gcode)
                        .textInputAutocapitalization(.characters)
                        .font(.system(.body, design: .monospaced))
                }

                Section(header: Text(lz(en: "Color", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor"))) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 10) {
                        ForEach(commandColorPalette, id: \.hex) { entry in
                            Button(action: { command.colorHex = entry.hex }) {
                                ZStack {
                                    Circle()
                                        .fill(entry.color)
                                        .frame(width: 36, height: 36)
                                    if command.colorHex.uppercased() == entry.hex.uppercased() {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section(header: Text(lz(en: "Icon", de: "Symbol", fr: "Icône", es: "Ícono", pt: "Ícone", it: "Icona", zh: "图标", tr: "Simge", ru: "Значок", pl: "Ikona"))) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 10) {
                        ForEach(commandSymbolPalette, id: \.self) { symbol in
                            Button(action: { command.sfSymbol = symbol }) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(command.sfSymbol == symbol
                                              ? command.color
                                              : Color.secondary.opacity(0.12))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: symbol)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(command.sfSymbol == symbol ? .white : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section(header: Text(lz(en: "Preview", de: "Vorschau", fr: "Aperçu", es: "Vista previa", pt: "Pré-visualização", it: "Anteprima", zh: "预览", tr: "Önizleme", ru: "Предпросмотр", pl: "Podgląd"))) {
                    HStack(spacing: 0) {
                        Spacer()
                        VStack(spacing: 6) {
                            Image(systemName: command.sfSymbol.isEmpty ? "terminal.fill" : command.sfSymbol)
                                .font(.system(size: 22, weight: .semibold))
                            Text(command.name.isEmpty ? lz(en: "Name", de: "Name", fr: "Nom", es: "Nombre", pt: "Nome", it: "Nome", zh: "名称", tr: "Ad", ru: "Название", pl: "Nazwa") : command.name)
                                .font(.system(size: 10, weight: .semibold))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .foregroundColor(.white)
                        .frame(width: 120)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(LinearGradient(colors: [command.color, command.color.opacity(0.65)],
                                                     startPoint: .top, endPoint: .bottom))
                                .shadow(color: command.color.opacity(0.4), radius: 6, x: 0, y: 3)
                        )
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }

                Section(header: Text(lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka"))) {
                    Picker(lz(en: "For which printer?", de: "Für welchen Drucker?", fr: "Pour quelle imprimante?", es: "¿Para qué impresora?", pt: "Para qual impressora?", it: "Per quale stampante?", zh: "适用于哪台打印机？", tr: "Hangi yazıcı için?", ru: "Для какого принтера?", pl: "Dla której drukarki?"),
                           selection: $command.printerTarget) {
                        ForEach(PrinterTarget.allCases, id: \.self) { target in
                            HStack(spacing: 10) {
                                Image(target.imageName)
                                    .resizable().scaledToFit()
                                    .frame(width: 32, height: 32)
                                Text(target.label)
                            }
                            .tag(target)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section(header: Text(lz(en: "Examples", de: "Beispiele", fr: "Exemples", es: "Ejemplos", pt: "Exemplos", it: "Esempi", zh: "示例", tr: "Örnekler", ru: "Примеры", pl: "Przykłady"))) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(lz(en: "Klipper macro (defined in printer.cfg):", de: "Klipper-Makro (in printer.cfg definiert):", fr: "Macro Klipper (définie dans printer.cfg):", es: "Macro Klipper (definida en printer.cfg):", pt: "Macro Klipper (definida em printer.cfg):", it: "Macro Klipper (definita in printer.cfg):", zh: "Klipper 宏（在 printer.cfg 中定义）：", tr: "Klipper makrosu (printer.cfg içinde tanımlı):", ru: "Макрос Klipper (задан в printer.cfg):", pl: "Makro Klipper (zdefiniowane w printer.cfg):"),
                              systemImage: "info.circle")
                            .font(.caption).foregroundColor(.secondary)
                        Text("MY_MACRO PARAM=value\nBED_MESH_CALIBRATE\nCLEAN_NOZZLE")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.purple)
                            .padding(8).background(Color.purple.opacity(0.07)).cornerRadius(8)
                        Label(lz(en: "Standard GCode / console command:", de: "Standard GCode / Konsolenbefehl:", fr: "GCode standard / commande console:", es: "GCode estándar / comando consola:", pt: "GCode padrão / comando de console:", it: "GCode standard / comando console:", zh: "标准 GCode / 控制台命令：", tr: "Standart GCode / konsol komutu:", ru: "Стандартный GCode / команда консоли:", pl: "Standardowy GCode / polecenie konsoli:"),
                              systemImage: "info.circle")
                            .font(.caption).foregroundColor(.secondary)
                        Text("M503\nG28\nM104 S200")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.teal)
                            .padding(8).background(Color.teal.opacity(0.07)).cornerRadius(8)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(isNew
                ? lz(en: "New Command", de: "Neuer Befehl", fr: "Nouvelle commande", es: "Nuevo comando", pt: "Novo Comando", it: "Nuovo Comando", zh: "新建命令", tr: "Yeni komut", ru: "Новая команда", pl: "Nowe polecenie")
                : lz(en: "Edit Command", de: "Befehl bearbeiten", fr: "Modifier la commande", es: "Editar comando", pt: "Editar Comando", it: "Modifica Comando", zh: "编辑命令", tr: "Komutu düzenle", ru: "Изменить команду", pl: "Edytuj polecenie"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Save", de: "Speichern", fr: "Enregistrer", es: "Guardar", pt: "Salvar", it: "Salva", zh: "保存", tr: "Kaydet", ru: "Сохранить", pl: "Zapisz")) {
                        onSave()
                    }
                    .disabled(command.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              command.gcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
