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

struct LocalConnectionGuideView: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 16) {
                        Image(systemName: "house.fill")
                            .font(.system(size: 40))
                            .foregroundColor(.blue)
                            .padding(16)
                            .background(Color.blue.opacity(0.1))
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(lz(en: "Local Connection", de: "Lokale Verbindung", fr: "Connexion locale", es: "Conexión local", pt: "Conexão Local", it: "Connessione Locale", zh: "本地连接", tr: "Yerel bağlantı", ru: "Локальное подключение", pl: "Połączenie lokalne"))
                                .font(.title2.bold())
                            Text(lz(en: "Direct access in your network", de: "Direktzugriff im Netzwerk", fr: "Accès direct au réseau", es: "Acceso directo a la red", pt: "Acesso direto na sua rede", it: "Accesso diretto nella tua rete", zh: "在您的网络中直接访问", tr: "Ağında doğrudan erişim", ru: "Прямой доступ в вашей сети", pl: "Bezpośredni dostęp w Twojej sieci"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 12) {
                        Label(lz(en: "Works at home via Wi-Fi", de: "Funktioniert zuhause per WLAN", fr: "Fonctionne à la maison via Wi-Fi", es: "Funciona en casa por Wi-Fi", pt: "Funciona em casa via Wi-Fi", it: "Funziona a casa via Wi-Fi", zh: "在家中通过 Wi-Fi 使用", tr: "Evde Wi-Fi üzerinden çalışır", ru: "Работает дома через Wi-Fi", pl: "Działa w domu przez Wi-Fi"),
                              systemImage: "wifi")
                            .font(.body.weight(.medium))

                        Label(lz(en: "Also works from anywhere via VPN", de: "Auch von unterwegs per VPN nutzbar", fr: "Fonctionne aussi partout via VPN", es: "También desde cualquier lugar con VPN", pt: "Também funciona de qualquer lugar via VPN", it: "Funziona anche ovunque tramite VPN", zh: "也可通过 VPN 随时随地使用", tr: "VPN ile her yerden de çalışır", ru: "Работает также откуда угодно через VPN", pl: "Działa też z dowolnego miejsca przez VPN"),
                              systemImage: "lock.shield.fill")
                            .font(.body.weight(.medium))
                            .foregroundColor(.blue)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 10) {
                        Text(lz(en: "VPN Tip", de: "VPN-Tipp", fr: "Conseil VPN", es: "Consejo VPN", pt: "Dica de VPN", it: "Suggerimento VPN", zh: "VPN 提示", tr: "VPN İpucu", ru: "Совет по VPN", pl: "Wskazówka VPN"))
                            .font(.headline)
                        Text(lz(en: "Set up a VPN server on your router (e.g. WireGuard or OpenVPN). Once connected, the app reaches your printer just like at home – no port forwarding needed.", de: "Richte einen VPN-Server auf deinem Router ein (z.B. WireGuard oder OpenVPN). Wenn du verbunden bist, erreicht die App deinen Drucker wie zuhause – keine Portweiterleitung nötig.", fr: "Configurez un serveur VPN sur votre routeur (ex. WireGuard ou OpenVPN). Une fois connecté, l'app atteint votre imprimante comme à la maison – sans redirection de port.", es: "Configura un servidor VPN en tu router (ej. WireGuard o OpenVPN). Una vez conectado, la app accede a tu impresora como en casa – sin redirección de puertos.", pt: "Configure um servidor VPN no seu roteador (ex.: WireGuard ou OpenVPN). Uma vez conectado, o app acessa sua impressora como se estivesse em casa – sem necessidade de redirecionamento de portas.", it: "Configura un server VPN sul tuo router (es. WireGuard o OpenVPN). Una volta connesso, l'app raggiunge la tua stampante come se fossi a casa – nessun port forwarding necessario.", zh: "在路由器上设置一个 VPN 服务器（例如 WireGuard 或 OpenVPN）。连接后，应用就能像在家中一样访问您的打印机——无需端口转发。", tr: "Router'ında bir VPN sunucusu kur (örn. WireGuard veya OpenVPN). Bağlandıktan sonra uygulama yazıcına tıpkı evdeymiş gibi ulaşır – port yönlendirme gerekmez.", ru: "Настройте VPN-сервер на роутере (напр. WireGuard или OpenVPN). После подключения приложение достигает принтера так же, как дома, – проброс портов не нужен.", pl: "Skonfiguruj serwer VPN na routerze (np. WireGuard lub OpenVPN). Po połączeniu aplikacja dociera do drukarki tak jak w domu – bez przekierowania portów."))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding()
                    .background(Color.blue.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding()
            }
            .navigationTitle(lz(en: "Local", de: "Lokal", fr: "Local", es: "Local", pt: "Local", it: "Locale", zh: "本地", tr: "Yerel", ru: "Локально", pl: "Lokalnie"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Onboarding View
struct OnboardingView: View {
    @ObservedObject var settings: SettingsStore
    var onComplete: () -> Void

    @State private var isSearching = false
    @State private var foundPrinters: [FoundPrinter] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var printerTypes: [UUID: PrinterConfig.PrinterType] = [:]
    @State private var manualIP = ""
    @State private var printerName = ""
    @State private var manualType: PrinterConfig.PrinterType = .snapmakerU1
    @State private var searchDone = false

    struct FoundPrinter: Identifiable {
        let id = UUID()
        let name: String
        let ip: String
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        Image(systemName: "printer.fill").font(.system(size: 60)).foregroundColor(.blue)
                            .padding(24).background(Color.blue.opacity(0.1)).clipShape(Circle())
                        Text(lz(en: "Welcome", de: "Willkommen", fr: "Bienvenue", es: "Bienvenido", pt: "Bem-vindo", it: "Benvenuto", zh: "欢迎", tr: "Hoş geldin", ru: "Добро пожаловать", pl: "Witaj")).font(.largeTitle).bold()
                        Text(lz(en: "Let's find your printer", de: "Lass uns deinen Drucker finden", fr: "Trouvons votre imprimante", es: "Busquemos tu impresora", pt: "Vamos encontrar sua impressora", it: "Troviamo la tua stampante", zh: "让我们找到您的打印机", tr: "Haydi yazıcını bulalım", ru: "Давайте найдём ваш принтер", pl: "Znajdźmy Twoją drukarkę")).font(.subheadline).foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 40)

                    VStack(spacing: 12) {
                        Button(action: { searchForPrinters() }) {
                            HStack {
                                if isSearching { ProgressView().scaleEffect(0.8).tint(.white) }
                                else { Image(systemName: "magnifyingglass") }
                                Text(lz(en: isSearching ? "Searching..." : "Search Network", de: isSearching ? "Suche läuft..." : "Im Netzwerk suchen", fr: isSearching ? "Recherche..." : "Chercher sur le réseau", es: isSearching ? "Buscando..." : "Buscar en la red", pt: isSearching ? "Buscando..." : "Buscar na Rede", it: isSearching ? "Ricerca in corso..." : "Cerca in Rete", zh: isSearching ? "搜索中..." : "搜索网络", tr: isSearching ? "Aranıyor..." : "Ağda ara", ru: isSearching ? "Поиск..." : "Поиск в сети", pl: isSearching ? "Szukanie..." : "Szukaj w sieci")).bold()
                            }
                            .foregroundColor(.white).frame(maxWidth: .infinity).padding()
                            .background(isSearching ? Color.blue.opacity(0.6) : Color.blue).cornerRadius(14)
                        }
                        .disabled(isSearching)

                        if !foundPrinters.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(foundPrinters) { printer in
                                    let isSelected = selectedIDs.contains(printer.id)
                                    let type = printerTypes[printer.id] ?? .snapmakerU1
                                    Button(action: { togglePrinter(printer) }) {
                                        HStack(spacing: 12) {
                                            Image(type.imageName)
                                                .resizable().scaledToFit().frame(width: 32, height: 32)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(printer.name).font(.subheadline).bold()
                                                Text(printer.ip).font(.caption).foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .foregroundColor(isSelected ? .blue : .secondary).font(.title3)
                                        }
                                        .padding()
                                        .background(isSelected ? Color.blue.opacity(0.08) : Color(.secondarySystemBackground))
                                        .cornerRadius(12)
                                        .overlay(RoundedRectangle(cornerRadius: 12)
                                            .stroke(isSelected ? Color.blue.opacity(0.4) : .clear, lineWidth: 1.5))
                                    }
                                    .buttonStyle(.plain)

                                    if isSelected {
                                        Picker("", selection: Binding(
                                            get: { printerTypes[printer.id] ?? .snapmakerU1 },
                                            set: { printerTypes[printer.id] = $0 }
                                        )) {
                                            ForEach(PrinterConfig.PrinterType.allCases, id: \.self) { t in
                                                Label(t.rawValue, image: t.imageName).tag(t)
                                            }
                                        }
                                        .pickerStyle(.segmented)
                                        .padding(.horizontal, 8)
                                    }
                                }
                            }

                            if !selectedIDs.isEmpty {
                                Button(action: { addSelectedPrinters() }) {
                                    HStack {
                                        Image(systemName: "plus.circle.fill")
                                        Text(lz(
                                            en: "Add \(selectedIDs.count) Printer\(selectedIDs.count > 1 ? "s" : "")",
                                            de: "\(selectedIDs.count) Drucker hinzufügen",
                                            fr: "Ajouter \(selectedIDs.count) imprimante\(selectedIDs.count > 1 ? "s" : "")",
                                            es: "Añadir \(selectedIDs.count) impresora\(selectedIDs.count > 1 ? "s" : "")",
                                            pt: "Adicionar \(selectedIDs.count) impressora\(selectedIDs.count > 1 ? "s" : "")",
                                            it: "Aggiungi \(selectedIDs.count) \(selectedIDs.count > 1 ? "stampanti" : "stampante")",
                                            zh: "添加 \(selectedIDs.count) 台打印机"
                                        , tr: "\(selectedIDs.count) yazıcı ekle", ru: "Добавить принтеры: \(selectedIDs.count)", pl: "Dodaj drukarki: \(selectedIDs.count)")).bold()
                                    }
                                    .foregroundColor(.white).frame(maxWidth: .infinity).padding()
                                    .background(Color.green).cornerRadius(14)
                                }
                                .padding(.top, 4)
                            }
                        } else if searchDone && !isSearching {
                            HStack {
                                Image(systemName: "exclamationmark.triangle").foregroundColor(.orange)
                                Text(lz(en: "No printer found", de: "Kein Drucker gefunden", fr: "Aucune imprimante trouvée", es: "Impresora no encontrada", pt: "Nenhuma impressora encontrada", it: "Nessuna stampante trovata", zh: "未找到打印机", tr: "Yazıcı bulunamadı", ru: "Принтер не найден", pl: "Nie znaleziono drukarki")).font(.subheadline).foregroundColor(.secondary)
                            }
                            .padding().background(Color(.secondarySystemBackground)).cornerRadius(12)
                        }
                    }
                    .padding(.horizontal)

                    HStack {
                        Rectangle().fill(Color(.separator)).frame(height: 1)
                        Text(lz(en: "or", de: "oder", fr: "ou", es: "o", pt: "ou", it: "o", zh: "或", tr: "veya", ru: "или", pl: "lub")).font(.caption).foregroundColor(.secondary).padding(.horizontal, 8)
                        Rectangle().fill(Color(.separator)).frame(height: 1)
                    }
                    .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 12) {
                        Text(lz(en: "Add manually", de: "Manuell eingeben", fr: "Ajouter manuellement", es: "Añadir manualmente", pt: "Adicionar manualmente", it: "Aggiungi manualmente", zh: "手动添加", tr: "Elle ekle", ru: "Добавить вручную", pl: "Dodaj ręcznie")).font(.subheadline).bold().padding(.horizontal)
                        VStack(spacing: 0) {
                            HStack {
                                Image(systemName: "printer.fill").foregroundColor(.blue).frame(width: 24)
                                TextField(lz(en: "Name e.g. Snapmaker U1", de: "Name z.B. Snapmaker U1", fr: "Nom ex. Snapmaker U1", es: "Nombre ej. Snapmaker U1", pt: "Nome ex.: Snapmaker U1", it: "Nome es. Snapmaker U1", zh: "名称，例如 Snapmaker U1", tr: "Ad örn. Snapmaker U1", ru: "Название, напр. Snapmaker U1", pl: "Nazwa, np. Snapmaker U1"), text: $printerName)
                            }
                            .padding()
                            Divider().padding(.leading, 44)
                            HStack {
                                Image(systemName: "network").foregroundColor(.blue).frame(width: 24)
                                TextField(lz(en: "IP address e.g. 192.168.178.70", de: "IP-Adresse z.B. 192.168.178.70", fr: "Adresse IP ex. 192.168.178.70", es: "Dirección IP ej. 192.168.178.70", pt: "Endereço IP ex.: 192.168.178.70", it: "Indirizzo IP es. 192.168.178.70", zh: "IP 地址，例如 192.168.178.70", tr: "IP adresi örn. 192.168.178.70", ru: "IP-адрес, напр. 192.168.178.70", pl: "Adres IP, np. 192.168.178.70"), text: $manualIP)
                                    .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                            }
                            .padding()
                        }
                        .background(Color(.secondarySystemBackground)).cornerRadius(14).padding(.horizontal)

                        Picker(lz(en: "Printer Type", de: "Druckertyp", fr: "Type d'imprimante", es: "Tipo de impresora", pt: "Tipo de Impressora", it: "Tipo di Stampante", zh: "打印机类型", tr: "Yazıcı türü", ru: "Тип принтера", pl: "Typ drukarki"), selection: $manualType) {
                            ForEach(PrinterConfig.PrinterType.allCases, id: \.self) { t in
                                Label(t.rawValue, image: t.imageName).tag(t)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)

                        Button(action: { connectManually() }) {
                            HStack {
                                Image(systemName: "link")
                                Text(lz(en: "Connect", de: "Verbinden", fr: "Connecter", es: "Conectar", pt: "Conectar", it: "Connetti", zh: "连接", tr: "Bağlan", ru: "Подключить", pl: "Połącz")).bold()
                            }
                            .foregroundColor(.white).frame(maxWidth: .infinity).padding()
                            .background(manualIP.isEmpty ? Color.gray : Color.blue).cornerRadius(14)
                        }
                        .disabled(manualIP.isEmpty).padding(.horizontal)
                    }

                    HStack {
                        Rectangle().fill(Color(.separator)).frame(height: 1)
                        Text(lz(en: "or", de: "oder", fr: "ou", es: "o", pt: "ou", it: "o", zh: "或", tr: "veya", ru: "или", pl: "lub")).font(.caption).foregroundColor(.secondary).padding(.horizontal, 8)
                        Rectangle().fill(Color(.separator)).frame(height: 1)
                    }
                    .padding(.horizontal)

                    Button(action: { enterDemoMode() }) {
                        HStack(spacing: 10) {
                            Image(systemName: "play.circle.fill").font(.system(size: 16))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lz(en: "Try Demo Mode", de: "Demo-Modus starten", fr: "Essayer la démo", es: "Probar modo demo", pt: "Experimentar Modo Demo", it: "Prova la Modalità Demo", zh: "试用演示模式", tr: "Demo modunu dene", ru: "Попробовать демо-режим", pl: "Wypróbuj tryb demo"))
                                    .bold()
                                Text(lz(en: "Simulates a Snapmaker U1 – no printer required", de: "Simuliert einen Snapmaker U1 – kein Drucker nötig", fr: "Simule un Snapmaker U1 – aucune imprimante requise", es: "Simula un Snapmaker U1 – sin impresora", pt: "Simula um Snapmaker U1 – nenhuma impressora necessária", it: "Simula uno Snapmaker U1 – nessuna stampante richiesta", zh: "模拟 Snapmaker U1——无需实际打印机", tr: "Bir Snapmaker U1'i simüle eder – yazıcı gerekmez", ru: "Имитирует Snapmaker U1 – принтер не нужен", pl: "Symuluje Snapmaker U1 – drukarka niepotrzebna"))
                                    .font(.caption)
                                    .opacity(0.8)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).opacity(0.6)
                        }
                        .foregroundColor(.purple)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.purple.opacity(0.08))
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.purple.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)

                    Spacer(minLength: 40)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func enterDemoMode() {
        settings.printers = [PrinterConfig(
            name: lz(en: "Demo Printer", de: "Demo-Drucker", fr: "Imprimante démo", es: "Impresora demo", pt: "Impressora Demo", it: "Stampante Demo", zh: "演示打印机", tr: "Demo yazıcı", ru: "Демо-принтер", pl: "Drukarka demo"),
            ip: "__demo__",
            type: .snapmakerU1
        )]
        settings.hasCompletedOnboarding = true
        onComplete()
    }

    private func togglePrinter(_ printer: FoundPrinter) {
        if selectedIDs.contains(printer.id) {
            selectedIDs.remove(printer.id)
        } else {
            selectedIDs.insert(printer.id)
            if printerTypes[printer.id] == nil {
                printerTypes[printer.id] = .snapmakerU1
            }
        }
    }

    private func addSelectedPrinters() {
        let selected = foundPrinters.filter { selectedIDs.contains($0.id) }
        var configs: [PrinterConfig] = []
        for printer in selected {
            let type = printerTypes[printer.id] ?? .snapmakerU1
            configs.append(PrinterConfig(name: printer.name, ip: printer.ip, type: type))
        }
        settings.printers = configs
        settings.hasCompletedOnboarding = true
        onComplete()
    }

    func searchForPrinters() {
        isSearching = true; searchDone = false; foundPrinters = []; selectedIDs = []
        let baseIP = getLocalIPBase() ?? "192.168.178"
        var found: [FoundPrinter] = []
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "netscan", attributes: .concurrent)
        let lock = NSLock()
        for i in 1...254 {
            group.enter()
            queue.async {
                let ip = "\(baseIP).\(i)"
                guard let url = URL(string: "http://\(ip)/printer/info") else { group.leave(); return }
                var request = URLRequest(url: url, timeoutInterval: 1.5)
                request.httpMethod = "GET"
                URLSession.shared.dataTask(with: request) { data, _, _ in
                    if let data = data,
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let result = json["result"] as? [String: Any] {
                        let hostname = result["hostname"] as? String ?? lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka")
                        lock.lock(); found.append(FoundPrinter(name: hostname, ip: "http://\(ip)")); lock.unlock()
                    }
                    group.leave()
                }.resume()
            }
        }
        group.notify(queue: .main) {
            self.foundPrinters = found.sorted { $0.ip < $1.ip }
            self.isSearching = false; self.searchDone = true
        }
    }

    func getLocalIPBase() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        var ptr = ifaddr
        while let cur = ptr {
            let interface = cur.pointee
            // ifa_addr is NULL for interfaces that carry no address — which is
            // exactly what appears the moment Wi-Fi comes up (AWDL, hotspot and
            // tunnel interfaces). Dereferencing it crashed the app right there.
            if let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               String(cString: interface.ifa_name) == "en0" {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                            &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                address = String(cString: hostname)
            }
            ptr = interface.ifa_next
        }
        freeifaddrs(ifaddr)
        guard let ip = address else { return nil }
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        return "\(parts[0]).\(parts[1]).\(parts[2])"
    }

    func connectManually() {
        guard !manualIP.isEmpty else { return }
        let ip = manualIP.hasPrefix("http") ? manualIP : "http://\(manualIP)"
        let name = printerName.isEmpty ? lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka") : printerName
        settings.printers = [PrinterConfig(name: name, ip: ip, type: manualType)]
        settings.hasCompletedOnboarding = true
        onComplete()
    }
}

// MARK: - Network Scan View (add printers from settings)
struct NetworkScanView: View {
    @ObservedObject var settings: SettingsStore
    var onSave: () -> Void
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var langStore: LanguageStore

    @State private var isSearching = false
    @State private var foundPrinters: [FoundPrinter] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var printerTypes: [UUID: PrinterConfig.PrinterType] = [:]
    @State private var searchDone = false

    struct FoundPrinter: Identifiable {
        let id = UUID()
        let name: String
        let ip: String
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button(action: { searchForPrinters() }) {
                        HStack {
                            if isSearching { ProgressView().scaleEffect(0.8) }
                            else { Image(systemName: "magnifyingglass") }
                            Text(lz(en: isSearching ? "Searching..." : "Search Network",
                                    de: isSearching ? "Suche läuft..." : "Im Netzwerk suchen",
                                    fr: isSearching ? "Recherche..." : "Chercher sur le réseau",
                                    es: isSearching ? "Buscando..." : "Buscar en la red",
                                    pt: isSearching ? "Buscando..." : "Buscar na Rede",
                                    it: isSearching ? "Ricerca in corso..." : "Cerca in Rete",
                                    zh: isSearching ? "搜索中..." : "搜索网络",
                                    tr: isSearching ? "Aranıyor..." : "Ağda ara",
                                    ru: isSearching ? "Поиск..." : "Поиск в сети",
                                    pl: isSearching ? "Szukanie..." : "Szukaj w sieci"))
                        }
                    }
                    .disabled(isSearching)
                }
                if searchDone && foundPrinters.isEmpty {
                    Section {
                        Text(lz(en: "No printers found on the network.", de: "Keine Drucker im Netzwerk gefunden.", fr: "Aucune imprimante trouvée sur le réseau.", es: "No se encontraron impresoras en la red.", pt: "Nenhuma impressora encontrada na rede.", it: "Nessuna stampante trovata sulla rete.", zh: "在网络中未找到打印机。", tr: "Ağda yazıcı bulunamadı.", ru: "Принтеры в сети не найдены.", pl: "Nie znaleziono drukarek w sieci."))
                            .foregroundColor(.secondary)
                    }
                }
                if !foundPrinters.isEmpty {
                    Section(header: Text(lz(en: "Found Printers", de: "Gefundene Drucker", fr: "Imprimantes trouvées", es: "Impresoras encontradas", pt: "Impressoras Encontradas", it: "Stampanti Trovate", zh: "找到的打印机", tr: "Bulunan yazıcılar", ru: "Найденные принтеры", pl: "Znalezione drukarki"))) {
                        ForEach(foundPrinters) { printer in
                            let isSelected = selectedIDs.contains(printer.id)
                            let alreadyAdded = settings.printers.contains { $0.ip == printer.ip }
                            Button(action: {
                                if !alreadyAdded {
                                    if isSelected { selectedIDs.remove(printer.id) }
                                    else { selectedIDs.insert(printer.id) }
                                }
                            }) {
                                HStack(spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(isSelected ? .blue : alreadyAdded ? .secondary : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(printer.name).font(.subheadline).bold()
                                        Text(printer.ip).font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if alreadyAdded {
                                        Text(lz(en: "Added", de: "Vorhanden", fr: "Ajouté", es: "Añadido", pt: "Adicionada", it: "Aggiunta", zh: "已添加", tr: "Eklendi", ru: "Добавлен", pl: "Dodano"))
                                            .font(.caption2).foregroundColor(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(alreadyAdded)
                            if isSelected {
                                Picker("", selection: Binding(
                                    get: { printerTypes[printer.id] ?? .snapmakerU1 },
                                    set: { printerTypes[printer.id] = $0 }
                                )) {
                                    ForEach(PrinterConfig.PrinterType.allCases, id: \.self) { t in
                                        Label(t.rawValue, image: t.imageName).tag(t)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                    }
                    if !selectedIDs.isEmpty {
                        Section {
                            Button(action: { addSelected() }) {
                                HStack {
                                    Spacer()
                                    Image(systemName: "plus.circle.fill")
                                    Text(lz(en: "Add \(selectedIDs.count) Printer\(selectedIDs.count > 1 ? "s" : "")",
                                            de: "\(selectedIDs.count) Drucker hinzufügen",
                                            fr: "Ajouter \(selectedIDs.count) imprimante\(selectedIDs.count > 1 ? "s" : "")",
                                            es: "Añadir \(selectedIDs.count) impresora\(selectedIDs.count > 1 ? "s" : "")",
                                            pt: "Adicionar \(selectedIDs.count) impressora\(selectedIDs.count > 1 ? "s" : "")",
                                            it: "Aggiungi \(selectedIDs.count) \(selectedIDs.count > 1 ? "stampanti" : "stampante")",
                                            zh: "添加 \(selectedIDs.count) 台打印机", tr: "\(selectedIDs.count) yazıcı ekle", ru: "Добавить принтеры: \(selectedIDs.count)", pl: "Dodaj drukarki: \(selectedIDs.count)")).bold()
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(lz(en: "Search Network", de: "Netzwerk suchen", fr: "Chercher réseau", es: "Buscar red", pt: "Buscar na Rede", it: "Cerca in Rete", zh: "搜索网络", tr: "Ağda ara", ru: "Поиск в сети", pl: "Szukaj w sieci"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { onDismiss?(); dismiss() }
                }
            }
            .onAppear { searchForPrinters() }
        }
    }

    func addSelected() {
        for printer in foundPrinters where selectedIDs.contains(printer.id) {
            let type = printerTypes[printer.id] ?? .snapmakerU1
            settings.printers.append(PrinterConfig(name: printer.name, ip: printer.ip, type: type))
        }
        onSave()
        onDismiss?()
        dismiss()
    }

    func searchForPrinters() {
        isSearching = true; searchDone = false; foundPrinters = []; selectedIDs = []
        let baseIP = getLocalIPBase() ?? "192.168.178"
        var found: [FoundPrinter] = []
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "netscan2", attributes: .concurrent)
        let lock = NSLock()
        for i in 1...254 {
            group.enter()
            queue.async {
                let ip = "\(baseIP).\(i)"
                guard let url = URL(string: "http://\(ip)/printer/info") else { group.leave(); return }
                var request = URLRequest(url: url, timeoutInterval: 1.5)
                request.httpMethod = "GET"
                URLSession.shared.dataTask(with: request) { data, _, _ in
                    if let data = data,
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let result = json["result"] as? [String: Any] {
                        let hostname = result["hostname"] as? String ?? lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka")
                        lock.lock(); found.append(FoundPrinter(name: hostname, ip: "http://\(ip)")); lock.unlock()
                    }
                    group.leave()
                }.resume()
            }
        }
        group.notify(queue: .main) {
            self.foundPrinters = found.sorted { $0.ip < $1.ip }
            self.isSearching = false; self.searchDone = true
        }
    }

    func getLocalIPBase() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        var ptr = ifaddr
        while let cur = ptr {
            let interface = cur.pointee
            // ifa_addr is NULL for interfaces that carry no address — which is
            // exactly what appears the moment Wi-Fi comes up (AWDL, hotspot and
            // tunnel interfaces). Dereferencing it crashed the app right there.
            if let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               String(cString: interface.ifa_name) == "en0" {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                            &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                address = String(cString: hostname)
            }
            ptr = interface.ifa_next
        }
        freeifaddrs(ifaddr)
        guard let ip = address else { return nil }
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        return "\(parts[0]).\(parts[1]).\(parts[2])"
    }
}
