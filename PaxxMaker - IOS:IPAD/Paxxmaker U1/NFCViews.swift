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

struct OpenSpoolData: Equatable, Sendable {
    var version: String = "1.0"
    var protocol_: String = "openspool"
    var colorHex: String = "888888"
    var type: String = "PLA"
    var subtype: String = ""
    var minTemp: Int = 200
    var maxTemp: Int = 230
    var bedMinTemp: Int = 0
    var bedMaxTemp: Int = 0
    var brand: String = "Generic"
    var diameter: Double = 1.75
    var weight: Int = 0
    // Extra fields (Spoolman round-trip): written and read back so a scanned tag
    // fully re-creates the filament, including its price.
    var name: String = ""
    var price: Double = 0
    var spoolWeight: Int = 0   // empty spool weight (g)
    var density: Double = 0
    var articleNumber: String = ""
    var comment: String = ""

    enum CodingKeys: String, CodingKey {
        case version, type, subtype, brand, diameter, weight, name, price, density, comment
        case protocol_ = "protocol"
        case colorHex = "color_hex"
        case minTemp = "min_temp"
        case maxTemp = "max_temp"
        case bedMinTemp = "bed_min_temp"
        case bedMaxTemp = "bed_max_temp"
        case spoolWeight = "spool_weight"
        case articleNumber = "article_number"
    }

    var normalizedColorHex: String {
        colorHex.replacingOccurrences(of: "#", with: "").uppercased()
    }
}

extension OpenSpoolData: Codable {
    nonisolated init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version    = try c.decodeIfPresent(String.self, forKey: .version)    ?? "1.0"
        protocol_  = try c.decodeIfPresent(String.self, forKey: .protocol_)  ?? "openspool"
        type       = try c.decodeIfPresent(String.self, forKey: .type)       ?? "PLA"
        subtype    = try c.decodeIfPresent(String.self, forKey: .subtype)    ?? ""
        brand      = try c.decodeIfPresent(String.self, forKey: .brand)      ?? "Generic"
        diameter   = try c.decodeIfPresent(Double.self, forKey: .diameter)   ?? 1.75
        weight     = try c.decodeIfPresent(Int.self,    forKey: .weight)     ?? 0
        name       = try c.decodeIfPresent(String.self, forKey: .name)       ?? ""
        price      = try c.decodeIfPresent(Double.self, forKey: .price)      ?? 0
        spoolWeight = try c.decodeIfPresent(Int.self,   forKey: .spoolWeight) ?? 0
        density    = try c.decodeIfPresent(Double.self, forKey: .density)    ?? 0
        articleNumber = try c.decodeIfPresent(String.self, forKey: .articleNumber) ?? ""
        comment    = try c.decodeIfPresent(String.self, forKey: .comment)    ?? ""

        let rawHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "888888"
        colorHex = rawHex.replacingOccurrences(of: "#", with: "")

        if let v = try? c.decodeIfPresent(Int.self, forKey: .minTemp) {
            minTemp = v
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .minTemp), let v = Int(s) {
            minTemp = v
        } else { minTemp = 200 }

        if let v = try? c.decodeIfPresent(Int.self, forKey: .maxTemp) {
            maxTemp = v
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .maxTemp), let v = Int(s) {
            maxTemp = v
        } else { maxTemp = 230 }

        if let v = try? c.decodeIfPresent(Int.self, forKey: .bedMinTemp) {
            bedMinTemp = v
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .bedMinTemp), let v = Int(s) {
            bedMinTemp = v
        } else { bedMinTemp = 0 }

        if let v = try? c.decodeIfPresent(Int.self, forKey: .bedMaxTemp) {
            bedMaxTemp = v
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .bedMaxTemp), let v = Int(s) {
            bedMaxTemp = v
        } else { bedMaxTemp = 0 }
    }

    nonisolated func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version,   forKey: .version)
        try c.encode(protocol_, forKey: .protocol_)
        try c.encode(colorHex,  forKey: .colorHex)
        try c.encode(type,      forKey: .type)
        if !subtype.isEmpty { try c.encode(subtype, forKey: .subtype) }
        try c.encode(brand,     forKey: .brand)
        try c.encode(minTemp,   forKey: .minTemp)
        try c.encode(maxTemp,   forKey: .maxTemp)
        if bedMinTemp > 0 { try c.encode(bedMinTemp, forKey: .bedMinTemp) }
        if bedMaxTemp > 0 { try c.encode(bedMaxTemp, forKey: .bedMaxTemp) }
        try c.encode(diameter,  forKey: .diameter)
        if weight > 0 { try c.encode(weight, forKey: .weight) }
        if !name.isEmpty { try c.encode(name, forKey: .name) }
        if price > 0 { try c.encode(price, forKey: .price) }
        if spoolWeight > 0 { try c.encode(spoolWeight, forKey: .spoolWeight) }
        if density > 0 { try c.encode(density, forKey: .density) }
        if !articleNumber.isEmpty { try c.encode(articleNumber, forKey: .articleNumber) }
        if !comment.isEmpty { try c.encode(comment, forKey: .comment) }
    }
}


@available(iOS 15.0, *)
class OpenSpoolNFCManager: NSObject, ObservableObject, NFCNDEFReaderSessionDelegate {
    @Published var lastRead: OpenSpoolData? = nil
    @Published var isScanning = false
    @Published var statusMessage = ""
    @Published var showError = false

    private var session: NFCNDEFReaderSession?
    var writeData: OpenSpoolData?

    func read() {
        guard NFCNDEFReaderSession.readingAvailable else {
            statusMessage = lz(en: "NFC not available on this device.", de: "NFC auf diesem Gerät nicht verfügbar.", fr: "NFC non disponible sur cet appareil.", es: "NFC no disponible en este dispositivo.", pt: "NFC não disponível neste dispositivo.", it: "NFC non disponibile su questo dispositivo.", zh: "此设备不支持 NFC。", tr: "Bu cihazda NFC kullanılamıyor.", ru: "NFC недоступен на этом устройстве.", pl: "NFC nie jest dostępne na tym urządzeniu.")
            showError = true; return
        }
        writeData = nil
        session = NFCNDEFReaderSession(delegate: self, queue: .main, invalidateAfterFirstRead: true)
        session?.alertMessage = lz(en: "Hold iPhone near the filament spool tag.", de: "iPhone an die Filament-Spule halten.", fr: "Approchez l'iPhone du tag de la bobine.", es: "Acerque el iPhone a la etiqueta del carrete.", pt: "Aproxime o iPhone da etiqueta da bobina de filamento.", it: "Avvicina l'iPhone al tag della bobina di filamento.", zh: "将 iPhone 靠近耗材料盘标签。", tr: "iPhone'u filament makarası etiketine yaklaştır.", ru: "Поднесите iPhone к метке катушки филамента.", pl: "Zbliż iPhone'a do tagu szpuli filamentu.")
        session?.begin()
        isScanning = true
    }

    func write(data: OpenSpoolData) {
        guard NFCNDEFReaderSession.readingAvailable else {
            statusMessage = lz(en: "NFC not available on this device.", de: "NFC auf diesem Gerät nicht verfügbar.", fr: "NFC non disponible sur cet appareil.", es: "NFC no disponible en este dispositivo.", pt: "NFC não disponível neste dispositivo.", it: "NFC non disponibile su questo dispositivo.", zh: "此设备不支持 NFC。", tr: "Bu cihazda NFC kullanılamıyor.", ru: "NFC недоступен на этом устройстве.", pl: "NFC nie jest dostępne na tym urządzeniu.")
            showError = true; return
        }
        writeData = data
        session = NFCNDEFReaderSession(delegate: self, queue: .main, invalidateAfterFirstRead: false)
        session?.alertMessage = lz(en: "Hold iPhone near an empty NFC tag to write.", de: "iPhone an ein leeres NFC-Tag halten.", fr: "Approchez l'iPhone d'un tag NFC vide.", es: "Acerque el iPhone a una etiqueta NFC vacía.", pt: "Aproxime o iPhone de uma etiqueta NFC vazia para gravar.", it: "Avvicina l'iPhone a un tag NFC vuoto per scrivere.", zh: "将 iPhone 靠近空白 NFC 标签以写入。", tr: "Yazmak için iPhone'u boş bir NFC etiketine yaklaştır.", ru: "Поднесите iPhone к пустой NFC-метке для записи.", pl: "Zbliż iPhone'a do pustego tagu NFC, aby zapisać.")
        session?.begin()
        isScanning = true
    }

    func readerSessionDidBecomeActive(_ session: NFCNDEFReaderSession) {}

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        DispatchQueue.main.async { self.isScanning = false }
    }

    // Parse any supported record. Prefers OpenSpool JSON, then OpenPrintTag CBOR.
    private func parseRecord(_ record: NFCNDEFPayload) -> OpenSpoolData? {
        // OpenPrintTag: MIME "application/vnd.openprinttag" with CBOR payload.
        if let mime = String(data: record.type, encoding: .utf8),
           mime == OpenPrintTag.mimeType,
           let d = OpenPrintTag.parse(record.payload) {
            return d
        }
        return parseOpenSpool(from: record.payload)
    }

    private func parseOpenSpool(from payload: Data) -> OpenSpoolData? {
        // MIME record: payload is raw JSON
        if let d = try? JSONDecoder().decode(OpenSpoolData.self, from: payload),
           d.protocol_ == "openspool" { return d }
        // Some tags store OpenPrintTag CBOR in a generic record — try it too.
        if let d = OpenPrintTag.parse(payload) { return d }
        // Text record (legacy): skip language prefix byte + lang code
        if payload.count > 3 {
            let langLen = Int(payload[0] & 0x3F)
            let jsonData = payload.dropFirst(1 + langLen)
            if let d = try? JSONDecoder().decode(OpenSpoolData.self, from: jsonData),
               d.protocol_ == "openspool" { return d }
        }
        // Fallback: try entire string
        if let text = String(data: payload, encoding: .utf8),
           let d = try? JSONDecoder().decode(OpenSpoolData.self, from: Data(text.utf8)),
           d.protocol_ == "openspool" { return d }
        return nil
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        for message in messages {
            for record in message.records {
                if let d = parseRecord(record) {
                    DispatchQueue.main.async { self.lastRead = d; self.isScanning = false }
                    return
                }
            }
        }
        DispatchQueue.main.async { self.isScanning = false }
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [NFCNDEFTag]) {
        guard let tag = tags.first else { session.invalidate(); return }

        // Read mode
        if writeData == nil {
            session.connect(to: tag) { error in
                guard error == nil else { session.invalidate(errorMessage: lz(en: "Connection failed.", de: "Verbindung fehlgeschlagen.", fr: "Connexion échouée.", es: "Conexión fallida.", pt: "Falha na conexão.", it: "Connessione non riuscita.", zh: "连接失败。", tr: "Bağlantı başarısız.", ru: "Ошибка подключения.", pl: "Połączenie nie powiodło się.")); return }
                tag.readNDEF { message, error in
                    guard let message = message else {
                        session.invalidate(errorMessage: error?.localizedDescription ?? lz(en: "Read failed.", de: "Lesen fehlgeschlagen.", fr: "Lecture échouée.", es: "Lectura fallida.", pt: "Falha na leitura.", it: "Lettura non riuscita.", zh: "读取失败。", tr: "Okuma başarısız.", ru: "Ошибка чтения.", pl: "Odczyt nie powiódł się."))
                        return
                    }
                    for record in message.records {
                        if let d = self.parseRecord(record) {
                            session.alertMessage = lz(en: "Tag read successfully!", de: "Tag erfolgreich gelesen!", fr: "Tag lu avec succès !", es: "¡Tag leído con éxito!", pt: "Etiqueta lida com sucesso!", it: "Tag letto con successo!", zh: "标签读取成功！", tr: "Etiket başarıyla okundu!", ru: "Метка успешно прочитана!", pl: "Tag odczytany pomyślnie!")
                            session.invalidate()
                            DispatchQueue.main.async { self.lastRead = d; self.isScanning = false }
                            return
                        }
                    }
                    session.invalidate(errorMessage: lz(en: "No OpenSpool data found.", de: "Keine OpenSpool-Daten gefunden.", fr: "Aucune donnée OpenSpool trouvée.", es: "No se encontraron datos OpenSpool.", pt: "Nenhum dado OpenSpool encontrado.", it: "Nessun dato OpenSpool trovato.", zh: "未找到 OpenSpool 数据。", tr: "OpenSpool verisi bulunamadı.", ru: "Данные OpenSpool не найдены.", pl: "Nie znaleziono danych OpenSpool."))
                    DispatchQueue.main.async { self.isScanning = false }
                }
            }
            return
        }

        // Write mode
        guard let data = writeData else { session.invalidate(); return }
        session.connect(to: tag) { error in
            guard error == nil else { session.invalidate(errorMessage: lz(en: "Connection failed.", de: "Verbindung fehlgeschlagen.", fr: "Connexion échouée.", es: "Conexión fallida.", pt: "Falha na conexão.", it: "Connessione non riuscita.", zh: "连接失败。", tr: "Bağlantı başarısız.", ru: "Ошибка подключения.", pl: "Połączenie nie powiodło się.")); return }
            let dataCopy = data
            guard let jsonData = try? JSONEncoder().encode(dataCopy) else {
                session.invalidate(errorMessage: lz(en: "Encoding failed.", de: "Kodierung fehlgeschlagen.", fr: "Encodage échoué.", es: "Codificación fallida.", pt: "Falha na codificação.", it: "Codifica non riuscita.", zh: "编码失败。", tr: "Kodlama başarısız.", ru: "Ошибка кодирования.", pl: "Kodowanie nie powiodło się.")); return
            }
            // OpenSpool standard: MIME type application/json
            let payload = NFCNDEFPayload(
                format: .media,
                type: "application/json".data(using: .utf8)!,
                identifier: Data(),
                payload: jsonData
            )
            let message = NFCNDEFMessage(records: [payload])
            tag.writeNDEF(message) { error in
                if let error = error {
                    session.invalidate(errorMessage: error.localizedDescription)
                } else {
                    session.alertMessage = lz(en: "Tag written successfully!", de: "Tag erfolgreich beschrieben!", fr: "Tag écrit avec succès !", es: "¡Tag escrito con éxito!", pt: "Etiqueta gravada com sucesso!", it: "Tag scritto con successo!", zh: "标签写入成功！", tr: "Etiket başarıyla yazıldı!", ru: "Метка успешно записана!", pl: "Tag zapisany pomyślnie!")
                    session.invalidate()
                    DispatchQueue.main.async { self.isScanning = false; self.lastRead = data }
                }
            }
        }
    }
}

// MARK: - NFC Spool Graphic
struct SpoolGraphic: View {
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.15))
                .frame(width: 180, height: 180)
            Circle()
                .stroke(Color.white.opacity(0.15), lineWidth: 3)
                .frame(width: 180, height: 180)
            // Outer ring segments
            ForEach(0..<4, id: \.self) { i in
                SpoolSegment(color: color)
                    .rotationEffect(.degrees(Double(i) * 90))
            }
            // Inner hub
            Circle()
                .fill(color)
                .frame(width: 28, height: 28)
            Circle()
                .stroke(Color.white.opacity(0.3), lineWidth: 2)
                .frame(width: 28, height: 28)
            // Center hole
            Circle()
                .fill(Color(.systemBackground))
                .frame(width: 12, height: 12)
        }
        .frame(width: 200, height: 200)
    }
}

struct SpoolSegment: View {
    let color: Color

    var body: some View {
        ZStack {
            // Main petal shape
            Capsule()
                .fill(color)
                .frame(width: 50, height: 120)
                .offset(y: -15)
            // Inner lines
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(color.opacity(0.6))
                    .frame(width: 36 - CGFloat(i) * 8, height: 6)
                    .offset(y: -55 + CGFloat(i) * 18)
            }
        }
        .mask(
            Circle().frame(width: 160, height: 160)
                .overlay(Circle().fill(Color.black).frame(width: 50, height: 50).blendMode(.destinationOut))
        )
    }
}

// MARK: - NFC Color Names
struct NFCColorOption: Identifiable {
    let id: String
    let nameEN: String
    let nameDE: String
    let nameFR: String
    let nameES: String
    let namePT: String
    let nameIT: String
    let nameZH: String
    let hex: String
    var color: Color { Color(hex: hex) ?? .gray }
    var name: String {
        let x = Self.more[id]
        return lz(en: nameEN, de: nameDE, fr: nameFR, es: nameES, pt: namePT, it: nameIT, zh: nameZH,
                  tr: x?[0], ru: x?[1], pl: x?[2])
    }
    /// Turkish, Russian, Polish.
    private static let more: [String: [String]] = [
        "red": ["Kırmızı", "Красный", "Czerwony"], "orange": ["Turuncu", "Оранжевый", "Pomarańczowy"],
        "yellow": ["Sarı", "Жёлтый", "Żółty"], "green": ["Yeşil", "Зелёный", "Zielony"],
        "cyan": ["Camgöbeği", "Голубой", "Cyjan"], "blue": ["Mavi", "Синий", "Niebieski"],
        "purple": ["Mor", "Фиолетовый", "Fioletowy"], "magenta": ["Eflatun", "Пурпурный", "Magenta"],
        "pink": ["Pembe", "Розовый", "Różowy"], "white": ["Beyaz", "Белый", "Biały"],
        "black": ["Siyah", "Чёрный", "Czarny"], "gray": ["Gri", "Серый", "Szary"],
        "brown": ["Kahverengi", "Коричневый", "Brązowy"], "gold": ["Altın", "Золотой", "Złoty"],
        "silver": ["Gümüş", "Серебряный", "Srebrny"],
    ]

    static let all: [NFCColorOption] = [
        NFCColorOption(id: "red",      nameEN: "Red",      nameDE: "Rot",      nameFR: "Rouge",    nameES: "Rojo",      namePT: "Vermelho", nameIT: "Rosso",   nameZH: "红色", hex: "FF0000"),
        NFCColorOption(id: "orange",   nameEN: "Orange",   nameDE: "Orange",   nameFR: "Orange",   nameES: "Naranja",   namePT: "Laranja",  nameIT: "Arancione", nameZH: "橙色", hex: "FF8800"),
        NFCColorOption(id: "yellow",   nameEN: "Yellow",   nameDE: "Gelb",     nameFR: "Jaune",    nameES: "Amarillo",  namePT: "Amarelo",  nameIT: "Giallo",  nameZH: "黄色", hex: "FFD700"),
        NFCColorOption(id: "green",    nameEN: "Green",    nameDE: "Grün",     nameFR: "Vert",     nameES: "Verde",     namePT: "Verde",    nameIT: "Verde",   nameZH: "绿色", hex: "00AA00"),
        NFCColorOption(id: "cyan",     nameEN: "Cyan",     nameDE: "Cyan",     nameFR: "Cyan",     nameES: "Cian",      namePT: "Ciano",    nameIT: "Ciano",   nameZH: "青色", hex: "00CCCC"),
        NFCColorOption(id: "blue",     nameEN: "Blue",     nameDE: "Blau",     nameFR: "Bleu",     nameES: "Azul",      namePT: "Azul",     nameIT: "Blu",     nameZH: "蓝色", hex: "0066FF"),
        NFCColorOption(id: "purple",   nameEN: "Purple",   nameDE: "Lila",     nameFR: "Violet",   nameES: "Púrpura",   namePT: "Roxo",     nameIT: "Viola",   nameZH: "紫色", hex: "8800CC"),
        NFCColorOption(id: "magenta",  nameEN: "Magenta",  nameDE: "Magenta",  nameFR: "Magenta",  nameES: "Magenta",   namePT: "Magenta",  nameIT: "Magenta", nameZH: "品红", hex: "FF00FF"),
        NFCColorOption(id: "pink",     nameEN: "Pink",     nameDE: "Rosa",     nameFR: "Rose",     nameES: "Rosa",      namePT: "Rosa",     nameIT: "Rosa",    nameZH: "粉色", hex: "FF69B4"),
        NFCColorOption(id: "white",    nameEN: "White",    nameDE: "Weiß",     nameFR: "Blanc",    nameES: "Blanco",    namePT: "Branco",   nameIT: "Bianco",  nameZH: "白色", hex: "FFFFFF"),
        NFCColorOption(id: "black",    nameEN: "Black",    nameDE: "Schwarz",  nameFR: "Noir",     nameES: "Negro",     namePT: "Preto",    nameIT: "Nero",    nameZH: "黑色", hex: "222222"),
        NFCColorOption(id: "gray",     nameEN: "Gray",     nameDE: "Grau",     nameFR: "Gris",     nameES: "Gris",      namePT: "Cinza",    nameIT: "Grigio",  nameZH: "灰色", hex: "888888"),
        NFCColorOption(id: "brown",    nameEN: "Brown",    nameDE: "Braun",    nameFR: "Marron",   nameES: "Marrón",    namePT: "Marrom",   nameIT: "Marrone", nameZH: "棕色", hex: "8B4513"),
        NFCColorOption(id: "gold",     nameEN: "Gold",     nameDE: "Gold",     nameFR: "Or",       nameES: "Dorado",    namePT: "Dourado",  nameIT: "Oro",     nameZH: "金色", hex: "DAA520"),
        NFCColorOption(id: "silver",   nameEN: "Silver",   nameDE: "Silber",   nameFR: "Argent",   nameES: "Plata",     namePT: "Prata",    nameIT: "Argento", nameZH: "银色", hex: "C0C0C0"),
    ]
}

// MARK: - NFC View
@available(iOS 15.0, *)
struct NFCView: View {
    @ObservedObject private var duo = DuoState.shared
    @StateObject private var nfc = OpenSpoolNFCManager()
    @State private var spoolData = OpenSpoolData()
    @State private var selectedColorID = "gray"
    @State private var showCustomColor = false
    @State private var customColor = Color.gray
    @State private var showColorSheet = false

    let materials = ["PLA", "PLA+", "PETG", "ABS", "ASA", "TPU", "PA", "PC", "PVA", "HIPS"]
    let subtypes = ["", "Basic", "Matte", "Silk", "HF", "Support", "SnapSpeed", "95A", "95A HF"]
    let brandSuggestions = ["Generic", "Snapmaker", "Bambu", "Prusa", "eSun", "Overture", "PolyTerra", "PolyLite", "Sunlu", "Eryone"]
    let tempRange = Array(stride(from: 150, through: 350, by: 5))
    let bedTempRange = Array(stride(from: 30, through: 120, by: 5))

    private var spoolColor: Color {
        if showCustomColor {
            return customColor
        }
        return NFCColorOption.all.first { $0.id == selectedColorID }?.color ?? .gray
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var landscape = LandscapeSide.shared

    var body: some View {
        // Phone on its side: the iPad's two columns, the spool smaller (the
        // page is only as tall as a tile) and its column the grey of the side
        // rail it sits next to.
        let land = landscape.phoneLandscape
        NavigationStack {
            Group {
                if horizontalSizeClass == .regular || land {
                    // iPad: two-column layout
                    HStack(spacing: 0) {
                        // Left: spool graphic + read/write buttons
                        VStack(spacing: land ? 14 : 28) {
                            Spacer()
                            SpoolGraphic(color: spoolColor)
                                .frame(maxWidth: land ? 130 : 260)
                                .padding(.horizontal, 24)
                                .animation(.easeInOut(duration: 0.3), value: selectedColorID)
                                .animation(.easeInOut(duration: 0.3), value: customColor)
                            if !nfc.statusMessage.isEmpty {
                                Text(nfc.statusMessage)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                            }
                            VStack(spacing: 10) {
                                Button(action: { nfc.read() }) {
                                    HStack(spacing: 8) {
                                        if nfc.isScanning && nfc.writeData == nil { ProgressView().tint(.primary) }
                                        else { Image(systemName: "wave.3.left") }
                                        Text(lz(en: "Read Tag", de: "Tag lesen", fr: "Lire tag", es: "Leer tag", pt: "Ler Etiqueta", it: "Leggi Tag", zh: "读取标签", tr: "Etiketi oku", ru: "Прочитать метку", pl: "Odczytaj tag")).fontWeight(.semibold)
                                    }
                                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                                    .background(land ? Color(.secondarySystemGroupedBackground) : Color(.secondarySystemBackground))
                                    .foregroundColor(.primary).cornerRadius(12)
                                }
                                .disabled(nfc.isScanning)
                                Button(action: { nfc.write(data: spoolData) }) {
                                    HStack(spacing: 8) {
                                        if nfc.isScanning && nfc.writeData != nil { ProgressView().tint(.primary) }
                                        else { Image(systemName: "wave.3.right") }
                                        Text(lz(en: "Write Tag", de: "Tag schreiben", fr: "Écrire tag", es: "Escribir tag", pt: "Gravar Etiqueta", it: "Scrivi Tag", zh: "写入标签", tr: "Etikete yaz", ru: "Записать метку", pl: "Zapisz tag")).fontWeight(.semibold)
                                    }
                                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                                    .background(Color.accentColor)
                                    .foregroundColor(.white).cornerRadius(12)
                                }
                                .disabled(nfc.isScanning)
                            }
                            .padding(.horizontal, 24)
                            Spacer()
                        }
                        // iPhone Duo half open like a book: the divider on the fold.
                        .frame(width: duo.book ? max(260, (duo.fold?.minX ?? 300)) : (land ? 260 : 300))
                        .background(alignment: .trailing) {
                            // On its side the grey runs on beneath the rail to the edge.
                            (land ? Color(.systemGroupedBackground) : Color(.secondarySystemGroupedBackground))
                                .frame(width: land ? 900 : nil)
                                .ignoresSafeArea()
                        }

                        Divider()

                        // Right: form fields
                        ScrollView {
                            VStack(spacing: 20) {
                                nfcFormFields
                                // Info
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "info.circle").foregroundColor(.secondary)
                                    Text(lz(en: "Compatible tags: NTAG215, NTAG216. Hold your device near the spool tag to read or write.", de: "Kompatible Tags: NTAG215, NTAG216. Gerät an das Spulen-Tag halten.", fr: "Tags compatibles : NTAG215, NTAG216. Approchez l'appareil du tag.", es: "Tags compatibles: NTAG215, NTAG216. Acerque el dispositivo al tag.", pt: "Etiquetas compatíveis: NTAG215, NTAG216. Aproxime seu dispositivo da etiqueta da bobina para ler ou gravar.", it: "Tag compatibili: NTAG215, NTAG216. Avvicina il dispositivo al tag della bobina per leggere o scrivere.", zh: "兼容标签：NTAG215、NTAG216。将设备靠近料盘标签即可读取或写入。", tr: "Uyumlu etiketler: NTAG215, NTAG216. Okumak veya yazmak için cihazını makara etiketine yaklaştır.", ru: "Совместимые метки: NTAG215, NTAG216. Поднесите устройство к метке катушки для чтения или записи.", pl: "Zgodne tagi: NTAG215, NTAG216. Zbliż urządzenie do tagu szpuli, aby odczytać lub zapisać."))
                                    .font(.caption).foregroundColor(.secondary)
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08)))
                                Spacer(minLength: 20)
                            }
                            .padding(24)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    // iPhone: original vertical layout
                    ScrollView {
                        VStack(spacing: 24) {
                            SpoolGraphic(color: spoolColor)
                                .padding(.top, 16)
                                .animation(.easeInOut(duration: 0.3), value: selectedColorID)
                                .animation(.easeInOut(duration: 0.3), value: customColor)
                            VStack(spacing: 20) {
                        // Color
                        VStack(alignment: .leading, spacing: 6) {
                            Text(lz(en: "Color", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor"))
                                .font(.caption).foregroundColor(.secondary)
                            Button(action: { showColorSheet = true }) {
                                HStack {
                                    Circle().fill(spoolColor).frame(width: 20, height: 20)
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                                    Text(showCustomColor ? "#\(spoolData.colorHex.uppercased())" :
                                            (NFCColorOption.all.first { $0.id == selectedColorID }?.name ?? ""))
                                        .foregroundColor(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemBackground))
                                .cornerRadius(10)
                            }
                            .buttonStyle(.plain)
                            if showCustomColor {
                                ColorPicker(lz(en: "Pick color", de: "Farbe wählen", fr: "Choisir couleur", es: "Elegir color", pt: "Escolher cor", it: "Scegli colore", zh: "选择颜色", tr: "Renk seç", ru: "Выбрать цвет", pl: "Wybierz kolor"), selection: $customColor, supportsOpacity: false)
                                    .onChange(of: customColor) { spoolData.colorHex = customColor.hexString }
                                    .padding(.top, 4)
                            }
                        }

                        // Brand
                        VStack(alignment: .leading, spacing: 6) {
                            Text(lz(en: "Brand", de: "Marke", fr: "Marque", es: "Marca", pt: "Marca", it: "Marca", zh: "品牌", tr: "Marka", ru: "Бренд", pl: "Marka"))
                                .font(.caption).foregroundColor(.secondary)
                            HStack {
                                TextField("Generic", text: $spoolData.brand)
                                    .foregroundColor(.primary)
                                Spacer()
                                Menu {
                                    ForEach(brandSuggestions, id: \.self) { b in
                                        Button(b) { spoolData.brand = b }
                                    }
                                } label: {
                                    Image(systemName: "list.bullet").foregroundColor(.secondary)
                                }
                            }
                            .padding(12)
                            .background(Color(.secondarySystemBackground))
                            .cornerRadius(10)
                        }

                        // Type
                        VStack(alignment: .leading, spacing: 6) {
                            Text(lz(en: "Type", de: "Typ", fr: "Type", es: "Tipo", pt: "Tipo", it: "Tipo", zh: "类型", tr: "Tür", ru: "Тип", pl: "Typ"))
                                .font(.caption).foregroundColor(.secondary)
                            Menu {
                                ForEach(materials, id: \.self) { mat in
                                    Button(action: { spoolData.type = mat }) {
                                        Label(mat, systemImage: spoolData.type == mat ? "checkmark" : "")
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(spoolData.type).foregroundColor(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemBackground))
                                .cornerRadius(10)
                            }
                        }

                        // Subtype
                        VStack(alignment: .leading, spacing: 6) {
                            Text(lz(en: "Variant", de: "Variante", fr: "Variante", es: "Variante", pt: "Variante", it: "Variante", zh: "变体", tr: "Varyant", ru: "Вариант", pl: "Wariant"))
                                .font(.caption).foregroundColor(.secondary)
                            Menu {
                                Button(action: { spoolData.subtype = "" }) {
                                    Label(lz(en: "None", de: "Keine", fr: "Aucune", es: "Ninguna", pt: "Nenhum", it: "Nessuno", zh: "无", tr: "Yok", ru: "Нет", pl: "Brak"),
                                          systemImage: spoolData.subtype.isEmpty ? "checkmark" : "")
                                }
                                Divider()
                                ForEach(subtypes.filter { !$0.isEmpty }, id: \.self) { sub in
                                    Button(action: { spoolData.subtype = sub }) {
                                        Label(sub, systemImage: spoolData.subtype == sub ? "checkmark" : "")
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(spoolData.subtype.isEmpty
                                         ? lz(en: "None", de: "Keine", fr: "Aucune", es: "Ninguna", pt: "Nenhum", it: "Nessuno", zh: "无", tr: "Yok", ru: "Нет", pl: "Brak")
                                         : spoolData.subtype)
                                        .foregroundColor(spoolData.subtype.isEmpty ? .secondary : .primary)
                                    Spacer()
                                    Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemBackground))
                                .cornerRadius(10)
                            }
                        }

                        // Nozzle temperatures
                        Text(lz(en: "Nozzle Temperature", de: "Düsentemperatur", fr: "Température buse", es: "Temperatura boquilla", pt: "Temperatura do Bico", it: "Temperatura Ugello", zh: "喷嘴温度", tr: "Nozul sıcaklığı", ru: "Температура сопла", pl: "Temperatura dyszy"))
                            .font(.caption).foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Min")
                                    .font(.caption2).foregroundColor(.secondary)
                                Menu {
                                    ForEach(tempRange, id: \.self) { t in
                                        Button("\(t)°C") { spoolData.minTemp = t }
                                    }
                                } label: {
                                    HStack {
                                        Text("\(spoolData.minTemp)°C").foregroundColor(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                    }
                                    .padding(12)
                                    .background(Color(.secondarySystemBackground))
                                    .cornerRadius(10)
                                }
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Max")
                                    .font(.caption2).foregroundColor(.secondary)
                                Menu {
                                    ForEach(tempRange, id: \.self) { t in
                                        Button("\(t)°C") { spoolData.maxTemp = t }
                                    }
                                } label: {
                                    HStack {
                                        Text("\(spoolData.maxTemp)°C").foregroundColor(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                    }
                                    .padding(12)
                                    .background(Color(.secondarySystemBackground))
                                    .cornerRadius(10)
                                }
                            }
                        }

                        // Bed temperatures
                        Text(lz(en: "Bed Temperature", de: "Betttemperatur", fr: "Température du lit", es: "Temperatura cama", pt: "Temperatura da Mesa", it: "Temperatura del Piano", zh: "热床温度", tr: "Tabla Sıcaklığı", ru: "Температура стола", pl: "Temperatura stołu"))
                            .font(.caption).foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Min")
                                    .font(.caption2).foregroundColor(.secondary)
                                Menu {
                                    Button(lz(en: "Not set", de: "Nicht gesetzt", fr: "Non défini", es: "No definido", pt: "Não definido", it: "Non impostato", zh: "未设置", tr: "Ayarlanmadı", ru: "Не задано", pl: "Nie ustawiono")) { spoolData.bedMinTemp = 0 }
                                    Divider()
                                    ForEach(bedTempRange, id: \.self) { t in
                                        Button("\(t)°C") { spoolData.bedMinTemp = t }
                                    }
                                } label: {
                                    HStack {
                                        Text(spoolData.bedMinTemp > 0 ? "\(spoolData.bedMinTemp)°C" : "–").foregroundColor(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                    }
                                    .padding(12)
                                    .background(Color(.secondarySystemBackground))
                                    .cornerRadius(10)
                                }
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Max")
                                    .font(.caption2).foregroundColor(.secondary)
                                Menu {
                                    Button(lz(en: "Not set", de: "Nicht gesetzt", fr: "Non défini", es: "No definido", pt: "Não definido", it: "Non impostato", zh: "未设置", tr: "Ayarlanmadı", ru: "Не задано", pl: "Nie ustawiono")) { spoolData.bedMaxTemp = 0 }
                                    Divider()
                                    ForEach(bedTempRange, id: \.self) { t in
                                        Button("\(t)°C") { spoolData.bedMaxTemp = t }
                                    }
                                } label: {
                                    HStack {
                                        Text(spoolData.bedMaxTemp > 0 ? "\(spoolData.bedMaxTemp)°C" : "–").foregroundColor(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                                    }
                                    .padding(12)
                                    .background(Color(.secondarySystemBackground))
                                    .cornerRadius(10)
                                }
                            }
                        }

                        // Read / Write buttons
                        HStack(spacing: 12) {
                            Button(action: { nfc.read() }) {
                                HStack(spacing: 8) {
                                    if nfc.isScanning && nfc.writeData == nil {
                                        ProgressView().tint(.primary)
                                    } else {
                                        Image(systemName: "wave.3.left")
                                    }
                                    Text(lz(en: "Read Tag", de: "Tag lesen", fr: "Lire tag", es: "Leer tag", pt: "Ler Etiqueta", it: "Leggi Tag", zh: "读取标签", tr: "Etiketi oku", ru: "Прочитать метку", pl: "Odczytaj tag"))
                                        .fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color(.secondarySystemBackground))
                                .foregroundColor(.primary)
                                .cornerRadius(12)
                            }
                            .disabled(nfc.isScanning)

                            Button(action: { nfc.write(data: spoolData) }) {
                                HStack(spacing: 8) {
                                    if nfc.isScanning && nfc.writeData != nil {
                                        ProgressView().tint(.primary)
                                    } else {
                                        Image(systemName: "wave.3.right")
                                    }
                                    Text(lz(en: "Write Tag", de: "Tag schreiben", fr: "Écrire tag", es: "Escribir tag", pt: "Gravar Etiqueta", it: "Scrivi Tag", zh: "写入标签", tr: "Etikete yaz", ru: "Записать метку", pl: "Zapisz tag"))
                                        .fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color(.secondarySystemBackground))
                                .foregroundColor(.primary)
                                .cornerRadius(12)
                            }
                            .disabled(nfc.isScanning)
                        }
                    }
                    .padding(.horizontal, 20)

                    // Info
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle").foregroundColor(.secondary)
                        Text(lz(en: "Compatible tags: NTAG215, NTAG216. Hold your iPhone near the spool tag to read or write.", de: "Kompatible Tags: NTAG215, NTAG216. Halte dein iPhone an das Spulen-Tag zum Lesen oder Schreiben.", fr: "Tags compatibles : NTAG215, NTAG216. Approchez votre iPhone du tag pour lire ou écrire.", es: "Tags compatibles: NTAG215, NTAG216. Acerque el iPhone al tag para leer o escribir.", pt: "Etiquetas compatíveis: NTAG215, NTAG216. Aproxime o iPhone da etiqueta da bobina para ler ou gravar.", it: "Tag compatibili: NTAG215, NTAG216. Avvicina il tuo iPhone al tag della bobina per leggere o scrivere.", zh: "兼容标签：NTAG215、NTAG216。将 iPhone 靠近料盘标签即可读取或写入。", tr: "Uyumlu etiketler: NTAG215, NTAG216. Okumak veya yazmak için iPhone'unu makara etiketine yaklaştır.", ru: "Совместимые метки: NTAG215, NTAG216. Поднесите iPhone к метке катушки для чтения или записи.", pl: "Zgodne tagi: NTAG215, NTAG216. Zbliż iPhone'a do tagu szpuli, aby odczytać lub zapisać."))
                        .font(.caption).foregroundColor(.secondary)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08)))
                    .padding(.horizontal, 20)

                    Spacer(minLength: 20)
                }
            }
                } // else (iPhone)
            } // Group
            .navigationTitle("NFC")
            // On its side the rail already says NFC; the bar would only take height.
            .toolbar(land ? .hidden : .automatic, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .alert(lz(en: "Error", de: "Fehler", fr: "Erreur", es: "Error", pt: "Erro", it: "Errore", zh: "错误", tr: "Hata", ru: "Ошибка", pl: "Błąd"), isPresented: $nfc.showError) {
                Button("OK", role: .cancel) {}
            } message: { Text(nfc.statusMessage) }
            .onChange(of: nfc.lastRead) {
                guard let data = nfc.lastRead else { return }
                spoolData = data
                if let match = NFCColorOption.all.first(where: { $0.hex.lowercased() == data.colorHex.lowercased() }) {
                    selectedColorID = match.id
                    showCustomColor = false
                } else {
                    showCustomColor = true
                    customColor = Color(hex: data.colorHex) ?? .gray
                }
                nfc.statusMessage = lz(en: "Tag read successfully", de: "Tag erfolgreich gelesen", fr: "Tag lu avec succès", es: "Tag leído con éxito", pt: "Etiqueta lida com sucesso", it: "Tag letto con successo", zh: "标签读取成功", tr: "Etiket başarıyla okundu", ru: "Метка успешно прочитана", pl: "Tag odczytany pomyślnie")
            }
            .sheet(isPresented: $showColorSheet) {
                NFCColorPickerSheet(
                    selectedColorID: $selectedColorID,
                    showCustomColor: $showCustomColor,
                    customColor: $customColor,
                    colorHex: $spoolData.colorHex,
                    isPresented: $showColorSheet
                )
                .presentationDetents([.medium])
            }
        }
    }

    // Form fields used by the iPad right panel (Color → Bed Temp)
    @ViewBuilder
    private var nfcFormFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(lz(en: "Color", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor"))
                .font(.caption).foregroundColor(.secondary)
            Button(action: { showColorSheet = true }) {
                HStack {
                    Circle().fill(spoolColor).frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                    Text(showCustomColor ? "#\(spoolData.colorHex.uppercased())" :
                            (NFCColorOption.all.first { $0.id == selectedColorID }?.name ?? ""))
                        .foregroundColor(.primary)
                    Spacer()
                    Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                }
                .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
            }
            .buttonStyle(.plain)
            if showCustomColor {
                ColorPicker(lz(en: "Pick color", de: "Farbe wählen", fr: "Choisir couleur", es: "Elegir color", pt: "Escolher cor", it: "Scegli colore", zh: "选择颜色", tr: "Renk seç", ru: "Выбрать цвет", pl: "Wybierz kolor"), selection: $customColor, supportsOpacity: false)
                    .onChange(of: customColor) { spoolData.colorHex = customColor.hexString }
                    .padding(.top, 4)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(lz(en: "Brand", de: "Marke", fr: "Marque", es: "Marca", pt: "Marca", it: "Marca", zh: "品牌", tr: "Marka", ru: "Бренд", pl: "Marka"))
                .font(.caption).foregroundColor(.secondary)
            HStack {
                TextField("Generic", text: $spoolData.brand).foregroundColor(.primary)
                Spacer()
                Menu {
                    ForEach(brandSuggestions, id: \.self) { b in Button(b) { spoolData.brand = b } }
                } label: { Image(systemName: "list.bullet").foregroundColor(.secondary) }
            }
            .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(lz(en: "Type", de: "Typ", fr: "Type", es: "Tipo", pt: "Tipo", it: "Tipo", zh: "类型", tr: "Tür", ru: "Тип", pl: "Typ"))
                .font(.caption).foregroundColor(.secondary)
            Menu {
                ForEach(materials, id: \.self) { mat in
                    Button(action: { spoolData.type = mat }) {
                        Label(mat, systemImage: spoolData.type == mat ? "checkmark" : "")
                    }
                }
            } label: {
                HStack {
                    Text(spoolData.type).foregroundColor(.primary)
                    Spacer()
                    Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                }
                .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(lz(en: "Variant", de: "Variante", fr: "Variante", es: "Variante", pt: "Variante", it: "Variante", zh: "变体", tr: "Varyant", ru: "Вариант", pl: "Wariant"))
                .font(.caption).foregroundColor(.secondary)
            Menu {
                Button(action: { spoolData.subtype = "" }) {
                    Label(lz(en: "None", de: "Keine", fr: "Aucune", es: "Ninguna", pt: "Nenhum", it: "Nessuno", zh: "无", tr: "Yok", ru: "Нет", pl: "Brak"),
                          systemImage: spoolData.subtype.isEmpty ? "checkmark" : "")
                }
                Divider()
                ForEach(subtypes.filter { !$0.isEmpty }, id: \.self) { sub in
                    Button(action: { spoolData.subtype = sub }) {
                        Label(sub, systemImage: spoolData.subtype == sub ? "checkmark" : "")
                    }
                }
            } label: {
                HStack {
                    Text(spoolData.subtype.isEmpty ? lz(en: "None", de: "Keine", fr: "Aucune", es: "Ninguna", pt: "Nenhum", it: "Nessuno", zh: "无", tr: "Yok", ru: "Нет", pl: "Brak") : spoolData.subtype)
                        .foregroundColor(spoolData.subtype.isEmpty ? .secondary : .primary)
                    Spacer()
                    Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                }
                .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
            }
        }
        Text(lz(en: "Nozzle Temperature", de: "Düsentemperatur", fr: "Température buse", es: "Temperatura boquilla", pt: "Temperatura do Bico", it: "Temperatura Ugello", zh: "喷嘴温度", tr: "Nozul sıcaklığı", ru: "Температура сопла", pl: "Temperatura dyszy"))
            .font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 12) {
            ForEach([("Min", $spoolData.minTemp, spoolData.minTemp), ("Max", $spoolData.maxTemp, spoolData.maxTemp)], id: \.0) { label, binding, current in
                VStack(alignment: .leading, spacing: 6) {
                    Text(label).font(.caption2).foregroundColor(.secondary)
                    Menu {
                        ForEach(tempRange, id: \.self) { t in Button("\(t)°C") { binding.wrappedValue = t } }
                    } label: {
                        HStack {
                            Text("\(current)°C").foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                        }
                        .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
                    }
                }
            }
        }
        Text(lz(en: "Bed Temperature", de: "Betttemperatur", fr: "Température du lit", es: "Temperatura cama", pt: "Temperatura da Mesa", it: "Temperatura del Piano", zh: "热床温度", tr: "Tabla Sıcaklığı", ru: "Температура стола", pl: "Temperatura stołu"))
            .font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Min").font(.caption2).foregroundColor(.secondary)
                Menu {
                    Button(lz(en: "Not set", de: "Nicht gesetzt", fr: "Non défini", es: "No definido", pt: "Não definido", it: "Non impostato", zh: "未设置", tr: "Ayarlanmadı", ru: "Не задано", pl: "Nie ustawiono")) { spoolData.bedMinTemp = 0 }
                    Divider()
                    ForEach(bedTempRange, id: \.self) { t in Button("\(t)°C") { spoolData.bedMinTemp = t } }
                } label: {
                    HStack {
                        Text(spoolData.bedMinTemp > 0 ? "\(spoolData.bedMinTemp)°C" : "–").foregroundColor(.primary)
                        Spacer()
                        Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                    }
                    .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Max").font(.caption2).foregroundColor(.secondary)
                Menu {
                    Button(lz(en: "Not set", de: "Nicht gesetzt", fr: "Non défini", es: "No definido", pt: "Não definido", it: "Non impostato", zh: "未设置", tr: "Ayarlanmadı", ru: "Не задано", pl: "Nie ustawiono")) { spoolData.bedMaxTemp = 0 }
                    Divider()
                    ForEach(bedTempRange, id: \.self) { t in Button("\(t)°C") { spoolData.bedMaxTemp = t } }
                } label: {
                    HStack {
                        Text(spoolData.bedMaxTemp > 0 ? "\(spoolData.bedMaxTemp)°C" : "–").foregroundColor(.primary)
                        Spacer()
                        Image(systemName: "chevron.down").foregroundColor(.secondary).font(.caption)
                    }
                    .padding(12).background(Color(.secondarySystemBackground)).cornerRadius(10)
                }
            }
        }
    }
}

struct NFCColorPickerSheet: View {
    @Binding var selectedColorID: String
    @Binding var showCustomColor: Bool
    @Binding var customColor: Color
    @Binding var colorHex: String
    @Binding var isPresented: Bool

    var body: some View {
        NavigationView {
            List {
                ForEach(NFCColorOption.all) { opt in
                    Button(action: {
                        selectedColorID = opt.id
                        colorHex = opt.hex
                        showCustomColor = false
                        isPresented = false
                    }) {
                        HStack(spacing: 14) {
                            Circle().fill(opt.color).frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
                            Text(opt.name).foregroundColor(.primary)
                            Spacer()
                            if selectedColorID == opt.id && !showCustomColor {
                                Image(systemName: "checkmark").foregroundColor(.blue).fontWeight(.semibold)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: {
                    showCustomColor = true
                    isPresented = false
                }) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                                .frame(width: 28, height: 28)
                        }
                        Text(lz(en: "Custom...", de: "Eigene...", fr: "Personnalisé...", es: "Personalizado...", pt: "Personalizado...", it: "Personalizzato...", zh: "自定义...", tr: "Özel...", ru: "Своё...", pl: "Własny..."))
                            .foregroundColor(.primary)
                        Spacer()
                        if showCustomColor {
                            Image(systemName: "checkmark").foregroundColor(.blue).fontWeight(.semibold)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(lz(en: "Color", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "Terminé", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { isPresented = false }
                }
            }
        }
    }
}

// MARK: - Timelapse
