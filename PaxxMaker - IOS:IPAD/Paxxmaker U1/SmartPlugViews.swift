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

// MARK: - Smart Plug Guide
struct SmartPlugGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    // Intro
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Image(systemName: "powerplug.fill")
                                .font(.title2).foregroundColor(.orange).frame(width: 36)
                            Text(lz(en: "Tuya / SmartLife Smart Plug", de: "Tuya / SmartLife Smart-Steckdose", fr: "Prise Tuya / SmartLife", es: "Enchufe Tuya / SmartLife", pt: "Tomada Inteligente Tuya / SmartLife", it: "Presa Intelligente Tuya / SmartLife", zh: "Tuya / SmartLife 智能插座", tr: "Tuya / SmartLife Akıllı Priz", ru: "Умная розетка Tuya / SmartLife", pl: "Inteligentne gniazdko Tuya / SmartLife"))
                                .font(.title3.bold())
                        }
                        Text(lz(en: "These plugs don't use plain HTTP — they speak Tuya's encrypted LAN protocol v3.5. The app connects directly over your local network. You need three values: IP address, Device ID, and Local Key.", de: "Diese Steckdosen verwenden kein einfaches HTTP, sondern das verschlüsselte Tuya-LAN-Protokoll v3.5. Die App verbindet sich direkt über dein Heimnetz. Du brauchst drei Werte: IP-Adresse, Geräte-ID und Local Key.", fr: "Ces prises n'utilisent pas HTTP simple — elles parlent le protocole LAN Tuya v3.5 chiffré. L'app se connecte directement sur votre réseau local. Vous avez besoin de trois valeurs : IP, ID appareil et clé locale.", es: "Estos enchufes no usan HTTP simple — usan el protocolo LAN Tuya v3.5 cifrado. La app se conecta directamente por tu red local. Necesitas tres valores: IP, ID de dispositivo y clave local.", pt: "Essas tomadas não usam HTTP simples — elas falam o protocolo LAN criptografado v3.5 da Tuya. O app se conecta diretamente pela sua rede local. Você precisa de três valores: endereço IP, Device ID e Local Key.", it: "Queste prese non usano HTTP semplice — parlano il protocollo LAN crittografato v3.5 di Tuya. L'app si connette direttamente tramite la tua rete locale. Servono tre valori: indirizzo IP, Device ID e Local Key.", zh: "这些插座不使用普通 HTTP，而是使用 Tuya 加密的局域网协议 v3.5。应用会通过您的本地网络直接连接。您需要三个值：IP 地址、设备 ID 和 Local Key。", tr: "Bu prizler düz HTTP kullanmaz — Tuya'nın şifreli LAN protokolü v3.5 ile konuşurlar. Uygulama doğrudan yerel ağın üzerinden bağlanır. Üç değere ihtiyacın var: IP adresi, Cihaz Kimliği ve Local Key.", ru: "Эти розетки не используют обычный HTTP — они работают по зашифрованному LAN-протоколу Tuya v3.5. Приложение подключается напрямую через локальную сеть. Нужны три значения: IP-адрес, ID устройства и Local Key.", pl: "Te gniazdka nie używają zwykłego HTTP — komunikują się szyfrowanym protokołem LAN Tuya v3.5. Aplikacja łączy się bezpośrednio przez sieć lokalną. Potrzebujesz trzech wartości: adresu IP, ID urządzenia i Local Key."))
                        .font(.subheadline).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .background(Color(.systemGray6)).cornerRadius(14)

                    // Step 1
                    stepCard(number: 1, icon: "desktopcomputer", color: .blue,
                             title: lz(en: "Install tinytuya on your Mac", de: "tinytuya auf dem Mac installieren", fr: "Installer tinytuya sur votre Mac", es: "Instalar tinytuya en tu Mac", pt: "Instalar tinytuya no seu Mac", it: "Installa tinytuya sul tuo Mac", zh: "在 Mac 上安装 tinytuya", tr: "Mac'ine tinytuya yükle", ru: "Установите tinytuya на Mac", pl: "Zainstaluj tinytuya na Macu"),
                             body: lz(en: "Open Terminal and run:", de: "Terminal öffnen und ausführen:", fr: "Ouvrez Terminal et exécutez :", es: "Abre Terminal y ejecuta:", pt: "Abra o Terminal e execute:", it: "Apri il Terminale ed esegui:", zh: "打开终端并执行：", tr: "Terminal'i aç ve çalıştır:", ru: "Откройте Терминал и выполните:", pl: "Otwórz Terminal i uruchom:"),
                             command: "pip3 install tinytuya")

                    // Step 2
                    stepCard(number: 2, icon: "globe", color: .indigo,
                             title: lz(en: "Set up Tuya developer account", de: "Tuya-Entwicklerkonto einrichten", fr: "Configurer le compte développeur Tuya", es: "Configurar cuenta desarrolladora Tuya", pt: "Configurar conta de desenvolvedor Tuya", it: "Configura account sviluppatore Tuya", zh: "设置 Tuya 开发者账户", tr: "Tuya geliştirici hesabı kur", ru: "Создайте аккаунт разработчика Tuya", pl: "Załóż konto dewelopera Tuya"),
                             body: lz(en: "Go to iot.tuya.com, sign up and create a Cloud Project. Subscribe to the IoT Core API. Under Devices > Link Tuya App Account, link your SmartLife account. Then note down your API Key (Access ID) and API Secret from the project overview — you will need both for the wizard.", de: "Gehe zu iot.tuya.com, registriere dich und erstelle ein Cloud-Projekt. Abonniere die IoT Core API. Verknüpfe unter Geräte > Tuya-App-Konto verknüpfen dein SmartLife-Konto. Notiere dann den API Key (Access ID) und API Secret aus der Projektübersicht — beides brauchst du für den Wizard.", fr: "Allez sur iot.tuya.com, inscrivez-vous et créez un projet Cloud. Abonnez-vous à l'API IoT Core. Dans Appareils > Lier un compte Tuya, liez votre compte SmartLife. Notez ensuite l'API Key (Access ID) et l'API Secret depuis la vue d'ensemble du projet — vous en aurez besoin pour l'assistant.", es: "Ve a iot.tuya.com, regístrate y crea un proyecto Cloud. Suscríbete a la API IoT Core. En Dispositivos > Vincular cuenta Tuya, vincula tu cuenta SmartLife. Anota el API Key (Access ID) y el API Secret desde la vista del proyecto — los necesitarás para el asistente.", pt: "Acesse iot.tuya.com, cadastre-se e crie um Cloud Project. Assine a IoT Core API. Em Devices > Link Tuya App Account, vincule sua conta SmartLife. Depois anote sua API Key (Access ID) e API Secret na visão geral do projeto — você precisará de ambos para o assistente.", it: "Vai su iot.tuya.com, registrati e crea un Cloud Project. Sottoscrivi la IoT Core API. In Devices > Link Tuya App Account, collega il tuo account SmartLife. Poi annota API Key (Access ID) e API Secret dalla panoramica del progetto — ti serviranno entrambi per la procedura guidata.", zh: "前往 iot.tuya.com 注册并创建一个 Cloud Project，订阅 IoT Core API。在 Devices > Link Tuya App Account 中关联您的 SmartLife 账户。然后在项目概览中记下 API Key（Access ID）和 API Secret——向导需要用到这两项。", tr: "iot.tuya.com adresine git, kaydol ve bir Cloud Project oluştur. IoT Core API'ye abone ol. Devices > Link Tuya App Account altında SmartLife hesabını bağla. Sonra proje genel bakışından API Key (Access ID) ve API Secret'ı not et — sihirbaz için ikisine de ihtiyacın olacak.", ru: "Зайдите на iot.tuya.com, зарегистрируйтесь и создайте Cloud Project. Подпишитесь на IoT Core API. В Devices > Link Tuya App Account привяжите аккаунт SmartLife. Затем запишите API Key (Access ID) и API Secret из обзора проекта — оба понадобятся для мастера.", pl: "Wejdź na iot.tuya.com, zarejestruj się i utwórz Cloud Project. Zasubskrybuj IoT Core API. W Devices > Link Tuya App Account połącz konto SmartLife. Następnie zanotuj API Key (Access ID) i API Secret z przeglądu projektu — oba będą potrzebne w kreatorze."),
                             command: nil)

                    // Step 3
                    stepCard(number: 3, icon: "wand.and.stars", color: .purple,
                             title: lz(en: "Run the tinytuya wizard", de: "tinytuya-Wizard starten", fr: "Lancer l'assistant tinytuya", es: "Ejecutar el asistente tinytuya", pt: "Executar o assistente tinytuya", it: "Esegui la procedura guidata tinytuya", zh: "运行 tinytuya 向导", tr: "tinytuya sihirbazını çalıştır", ru: "Запустите мастер tinytuya", pl: "Uruchom kreator tinytuya"),
                             body: lz(en: "Run the wizard in Terminal. It will ask for: API Key, API Secret, any Device ID (or type \"scan\"), and your region (eu, us, cn, …). It then downloads all device data and saves it to devices.json.", de: "Den Wizard im Terminal starten. Er fragt nach: API Key, API Secret, einer beliebigen Geräte-ID (oder \"scan\" eingeben) und deiner Region (eu, us, cn, …). Anschließend lädt er alle Gerätedaten herunter und speichert sie in devices.json.", fr: "Lancez l'assistant dans Terminal. Il demandera : API Key, API Secret, un ID appareil quelconque (ou tapez \"scan\") et votre région (eu, us, cn, …). Il télécharge ensuite toutes les données et les enregistre dans devices.json.", es: "Ejecuta el asistente en Terminal. Pedirá: API Key, API Secret, cualquier ID de dispositivo (o escribe \"scan\") y tu región (eu, us, cn, …). Luego descarga todos los datos y los guarda en devices.json.", pt: "Execute o assistente no Terminal. Ele pedirá: API Key, API Secret, qualquer Device ID (ou digite \"scan\") e sua região (eu, us, cn, …). Em seguida, ele baixa todos os dados do dispositivo e os salva em devices.json.", it: "Esegui la procedura guidata nel Terminale. Chiederà: API Key, API Secret, un Device ID qualsiasi (o digita \"scan\") e la tua regione (eu, us, cn, …). Poi scarica tutti i dati del dispositivo e li salva in devices.json.", zh: "在终端中运行向导。它会要求输入：API Key、API Secret、任意设备 ID（或输入 \"scan\"）以及您的地区（eu、us、cn 等）。随后它会下载所有设备数据并保存到 devices.json。", tr: "Sihirbazı Terminal'de çalıştır. Şunları soracak: API Key, API Secret, herhangi bir Device ID (veya \"scan\" yaz) ve bölgen (eu, us, cn, …). Ardından tüm cihaz verilerini indirir ve devices.json'a kaydeder.", ru: "Запустите мастер в Терминале. Он спросит: API Key, API Secret, любой Device ID (или введите \"scan\") и ваш регион (eu, us, cn, …). Затем он загрузит данные всех устройств и сохранит их в devices.json.", pl: "Uruchom kreator w Terminalu. Zapyta o: API Key, API Secret, dowolny Device ID (lub wpisz \"scan\") i Twój region (eu, us, cn, …). Następnie pobierze dane wszystkich urządzeń i zapisze je w devices.json."),
                             command: "python3 -m tinytuya wizard")

                    // Step 4
                    stepCard(number: 4, icon: "doc.text.magnifyingglass", color: .green,
                             title: lz(en: "Find your device in devices.json", de: "Gerät in devices.json suchen", fr: "Trouver votre appareil dans devices.json", es: "Buscar tu dispositivo en devices.json", pt: "Encontre seu dispositivo em devices.json", it: "Trova il tuo dispositivo in devices.json", zh: "在 devices.json 中查找您的设备", tr: "Cihazını devices.json içinde bul", ru: "Найдите устройство в devices.json", pl: "Znajdź urządzenie w devices.json"),
                             body: lz(en: "The wizard creates devices.json in the current folder. Find your plug by name. Copy \"id\" (Device ID, ~20 chars) and \"key\" (Local Key, 16 chars) into the app settings. The \"ip\" field contains the IP address if you chose to scan the network.", de: "Der Wizard erstellt devices.json im aktuellen Ordner. Steckdose anhand des Namens finden. \"id\" (Geräte-ID, ca. 20 Zeichen) und \"key\" (Local Key, 16 Zeichen) in die App-Einstellungen eintragen. Das Feld \"ip\" enthält die IP-Adresse, wenn du das Netzwerk gescannt hast.", fr: "L'assistant crée devices.json dans le dossier courant. Trouvez votre prise par son nom. Copiez \"id\" (ID appareil, ~20 cars) et \"key\" (clé locale, 16 cars) dans les réglages. Le champ \"ip\" contient l'adresse IP si vous avez scanné le réseau.", es: "El asistente crea devices.json en la carpeta actual. Busca tu enchufe por nombre. Copia \"id\" (ID de dispositivo, ~20 chars) y \"key\" (clave local, 16 chars) en los ajustes. El campo \"ip\" contiene la IP si escaneaste la red.", pt: "O assistente cria devices.json na pasta atual. Encontre sua tomada pelo nome. Copie \"id\" (Device ID, ~20 caracteres) e \"key\" (Local Key, 16 caracteres) nas configurações do app. O campo \"ip\" contém o endereço IP se você optou por escanear a rede.", it: "La procedura guidata crea devices.json nella cartella corrente. Trova la tua presa per nome. Copia \"id\" (Device ID, ~20 caratteri) e \"key\" (Local Key, 16 caratteri) nelle impostazioni dell'app. Il campo \"ip\" contiene l'indirizzo IP se hai scelto di scansionare la rete.", zh: "向导会在当前文件夹中生成 devices.json。请按名称找到您的插座，将 \"id\"（设备 ID，约 20 位字符）和 \"key\"（Local Key，16 位字符）复制到应用设置中。如果您选择了扫描网络，\"ip\" 字段中会包含 IP 地址。", tr: "Sihirbaz geçerli klasörde devices.json oluşturur. Prizini adıyla bul. \"id\" (Device ID, ~20 karakter) ve \"key\" (Local Key, 16 karakter) değerlerini uygulama ayarlarına kopyala. Ağı taramayı seçtiysen \"ip\" alanı IP adresini içerir.", ru: "Мастер создаёт devices.json в текущей папке. Найдите розетку по имени. Скопируйте \"id\" (Device ID, ~20 символов) и \"key\" (Local Key, 16 символов) в настройки приложения. Поле \"ip\" содержит IP-адрес, если вы выбрали сканирование сети.", pl: "Kreator tworzy devices.json w bieżącym folderze. Znajdź gniazdko po nazwie. Skopiuj \"id\" (Device ID, ~20 znaków) i \"key\" (Local Key, 16 znaków) do ustawień aplikacji. Pole \"ip\" zawiera adres IP, jeśli wybrałeś skanowanie sieci."),
                             command: nil)

                    // Info row
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundColor(.orange)
                        Text(lz(en: "The Local Key changes if the device is re-linked or the SmartLife account is re-connected. Re-run the wizard if the connection stops working.", de: "Der Local Key ändert sich, wenn das Gerät erneut verknüpft oder das SmartLife-Konto neu verbunden wird. Den Wizard erneut ausführen, wenn die Verbindung nicht mehr funktioniert.", fr: "La clé locale change si l'appareil est ré-associé ou le compte SmartLife reconnecté. Relancez l'assistant si la connexion ne fonctionne plus.", es: "La clave local cambia si el dispositivo se vuelve a vincular o la cuenta SmartLife se reconecta. Vuelve a ejecutar el asistente si la conexión deja de funcionar.", pt: "O Local Key muda se o dispositivo for vinculado novamente ou a conta SmartLife for reconectada. Execute o assistente novamente se a conexão parar de funcionar.", it: "Il Local Key cambia se il dispositivo viene ricollegato o l'account SmartLife viene riconnesso. Riesegui la procedura guidata se la connessione smette di funzionare.", zh: "如果设备重新关联或 SmartLife 账户重新连接，Local Key 将会改变。如果连接失效，请重新运行向导。", tr: "Cihaz yeniden bağlanırsa veya SmartLife hesabı yeniden bağlanırsa Local Key değişir. Bağlantı çalışmayı bırakırsa sihirbazı yeniden çalıştır.", ru: "Local Key меняется при повторной привязке устройства или переподключении аккаунта SmartLife. Если соединение перестанет работать, запустите мастер снова.", pl: "Local Key zmienia się, gdy urządzenie zostanie ponownie połączone lub konto SmartLife ponownie podłączone. Jeśli połączenie przestanie działać, uruchom kreator ponownie."))
                        .font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.08)).cornerRadius(10)
                }
                .padding()
            }
            .navigationTitle(lz(en: "Smart Plug Setup", de: "Smart-Steckdose einrichten", fr: "Config. prise intelligente", es: "Configurar enchufe", pt: "Configuração da Tomada Inteligente", it: "Configurazione Presa Intelligente", zh: "智能插座设置", tr: "Akıllı Priz Kurulumu", ru: "Настройка умной розетки", pl: "Konfiguracja inteligentnego gniazdka"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func stepCard(number: Int, icon: String, color: Color,
                          title: String, body: String, command: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(color.opacity(0.15)).frame(width: 36, height: 36)
                    Text("\(number)").font(.system(size: 15, weight: .bold)).foregroundColor(color)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: icon).foregroundColor(color).font(.subheadline)
                        Text(title).font(.subheadline.bold())
                    }
                    Text(body).font(.subheadline).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let cmd = command {
                HStack {
                    Text(cmd)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundColor(.green)
                        .padding(10)
                        .background(Color.black)
                        .cornerRadius(8)
                    Button {
                        UIPasteboard.general.string = cmd
                    } label: {
                        Image(systemName: "doc.on.doc").foregroundColor(.purple)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }
}

// MARK: - Smart Plug Tile
// App-wide smart-plug status monitor.
//
// The polling loop lives here, in a long-lived singleton, NOT in the tile's
// `.task`. The dashboard re-lays-out its tiles every few seconds (printer
// status timer + LazyVGrid), which tears the tile down and would cancel any
// view-bound task mid-request — that's the "CancellationError" you saw. By
// owning the loop in a singleton that never gets torn down, the status is
// fetched and refreshed reliably regardless of what the UI does.
@MainActor
final class SmartPlugMonitor: ObservableObject {
    static let shared = SmartPlugMonitor()

    struct PlugState { var isOn: Bool? = nil; var watts: Double? = nil; var errorMsg: String? = nil }

    @Published private(set) var states: [String: PlugState] = [:]
    private var loops: [String: Task<Void, Never>] = [:]
    // A poll is in flight for this key — prevents the loop and an immediate
    // refresh() from opening two overlapping connections (Tuya plugs accept
    // only one at a time; overlaps cause connection-refused retry storms).
    private var inFlight: Set<String> = []

    private func key(_ ip: String, _ id: String) -> String { "\(ip)|\(id)" }

    func state(ip: String, deviceID: String) -> PlugState {
        states[key(ip, deviceID)] ?? PlugState()
    }

    // Starts the per-plug polling loop once. Idempotent and runs synchronously
    // up to the first `await`, so the loop is registered even if the caller's
    // own task is cancelled immediately afterwards.
    func ensurePolling(ip: String, deviceID: String, localKey: String,
                       type: PrinterConfig.SmartPlugType) {
        let k = key(ip, deviceID)
        guard loops[k] == nil else { return }
        guard isConfigured(ip: ip, deviceID: deviceID, localKey: localKey, type: type) else { return }
        loops[k] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce(k: k, ip: ip, deviceID: deviceID, localKey: localKey, type: type)
                try? await Task.sleep(nanoseconds: 1_200_000_000)  // 4 s
            }
        }
    }

    // Immediate one-off refresh (e.g. when the app returns to the foreground).
    func refresh(ip: String, deviceID: String, localKey: String,
                 type: PrinterConfig.SmartPlugType) {
        let k = key(ip, deviceID)
        Task { [weak self] in
            await self?.pollOnce(k: k, ip: ip, deviceID: deviceID, localKey: localKey, type: type)
        }
    }

    private func isConfigured(ip: String, deviceID: String, localKey: String,
                              type: PrinterConfig.SmartPlugType) -> Bool {
        type == .shelly ? !ip.isEmpty
                        : TuyaLocalService.Config(host: ip, deviceID: deviceID, localKey: localKey) != nil
    }

    private func pollOnce(k: String, ip: String, deviceID: String, localKey: String,
                          type: PrinterConfig.SmartPlugType) async {
        // Skip if another poll for this plug is already running — no overlapping
        // connections to a single-connection Tuya plug.
        guard !inFlight.contains(k) else { return }
        inFlight.insert(k)
        defer { inFlight.remove(k) }

        let maxAttempts = 3
        for attempt in 1...maxAttempts {
            do {
                let status: PlugStatus
                if type == .shelly {
                    status = try await ShellyLocalService.getStatus(host: ip)
                } else {
                    guard let cfg = TuyaLocalService.Config(host: ip, deviceID: deviceID, localKey: localKey) else { return }
                    status = try await TuyaLocalService.getStatus(config: cfg)
                }
                var s = states[k] ?? PlugState()
                s.isOn = status.power; s.watts = status.watts; s.errorMsg = nil
                states[k] = s
                return
            } catch is CancellationError {
                return  // never surface a cancellation as a user-facing error
            } catch {
                if attempt < maxAttempts {
                    try? await Task.sleep(nanoseconds: 700_000_000)  // 0.7 s, then retry
                } else {
                    var s = states[k] ?? PlugState()
                    // error.localizedDescription follows the SYSTEM language, so it
                    // showed German text in an English app — use our own wording.
                    if s.isOn == nil { s.errorMsg = SpoolmanService.localizedTransport(error) }  // keep last good state otherwise
                    states[k] = s
                }
            }
        }
    }

    func setPower(_ on: Bool, ip: String, deviceID: String, localKey: String,
                  type: PrinterConfig.SmartPlugType) async throws {
        if type == .shelly {
            try await ShellyLocalService.setPower(on, host: ip)
        } else {
            guard let cfg = TuyaLocalService.Config(host: ip, deviceID: deviceID, localKey: localKey) else { throw TuyaError.noKey }
            try await TuyaLocalService.setPower(on, config: cfg)
        }
        let k = key(ip, deviceID)
        var s = states[k] ?? PlugState()
        s.isOn = on; s.errorMsg = nil
        states[k] = s
    }
}

struct SmartPlugTileView: View {
    let plugIP: String
    let deviceID: String
    let localKey: String
    let plugType: PrinterConfig.SmartPlugType
    let isBusy: Bool

    @ObservedObject private var monitor = SmartPlugMonitor.shared
    @State private var isLoading = false
    @State private var showConfirmOff = false
    @State private var showConfirmBusy = false
    @Environment(\.scenePhase) private var scenePhase

    // Status comes from the shared monitor, not from per-view @State.
    private var isOn: Bool?     { monitor.state(ip: plugIP, deviceID: deviceID).isOn }
    private var watts: Double?  { monitor.state(ip: plugIP, deviceID: deviceID).watts }
    private var errorMsg: String? { monitor.state(ip: plugIP, deviceID: deviceID).errorMsg }

    private var tuyaConfig: TuyaLocalService.Config? {
        plugType == .tuya ? TuyaLocalService.Config(host: plugIP, deviceID: deviceID, localKey: localKey) : nil
    }

    private var isConfigured: Bool {
        plugType == .shelly ? !plugIP.isEmpty : tuyaConfig != nil
    }

    // MARK: - Toggle geometry (adaptive — fills available width)
    private let trackH: CGFloat = 64
    private let knobD:  CGFloat = 50
    private let pad:    CGFloat = 7
    @State private var trackW: CGFloat = 160

    private var knobOffset: CGFloat {
        let half = trackW / 2 - knobD / 2 - pad
        guard let on = isOn else { return 0 }
        return on ? half : -half
    }

    // MARK: - Body
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(.thinMaterial)
            RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
            RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.22), lineWidth: 1)

            VStack(spacing: 14) {
                // ── Header ──
                HStack {
                    Image(systemName: "powerplug.fill")
                        .foregroundColor(isOn == true ? .green : .secondary)
                        .font(.caption)
                        .animation(.easeInOut(duration: 0.3), value: isOn == true)
                    Text(lz(en: "Smart Plug", de: "Smart-Steckdose", fr: "Prise intelligente", es: "Enchufe inteligente", pt: "Tomada Inteligente", it: "Presa Intelligente", zh: "智能插座", tr: "Akıllı Priz", ru: "Умная розетка", pl: "Inteligentne gniazdko"))
                        .font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                    Spacer()
                    if let _ = errorMsg, isOn == nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange).font(.caption)
                    }
                }

                // Toggle + status take the spare height (header stays on top).
                VStack(spacing: 14) {
                // ── Toggle ──
                ZStack {
                    // Track
                    Capsule()
                        .fill(isOn == true
                            ? LinearGradient(colors: [Color(red: 0.18, green: 0.8, blue: 0.44),
                                                       Color(red: 0.13, green: 0.64, blue: 0.33)],
                                             startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [Color(.systemGray5), Color(.systemGray4)],
                                             startPoint: .leading, endPoint: .trailing))
                        .overlay(
                            Capsule().strokeBorder(
                                isOn == true ? Color.green.opacity(0.45) : Color.white.opacity(0.08),
                                lineWidth: 1.5
                            )
                        )
                        .shadow(color: isOn == true ? Color.green.opacity(0.45) : .clear,
                                radius: 14, x: 0, y: 0)
                        .animation(.easeInOut(duration: 0.28), value: isOn == true)

                    // Labels that fade based on position
                    HStack {
                        Text(lz(en: "OFF", de: "AUS", fr: "OFF", es: "OFF", pt: "DESLIGAR", it: "SPENTO", zh: "关", tr: "KAPALI", ru: "ВЫКЛ", pl: "WYŁ"))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.leading, 16)
                            .opacity(isOn == false ? 1 : 0)
                        Spacer()
                        Text(lz(en: "ON", de: "EIN", fr: "ON", es: "ON", pt: "LIGAR", it: "ACCESO", zh: "开", tr: "AÇIK", ru: "ВКЛ", pl: "WŁ"))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.trailing, 16)
                            .opacity(isOn == true ? 1 : 0)
                    }
                    .animation(.easeInOut(duration: 0.2), value: isOn)

                    // Knob
                    ZStack {
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.22), radius: 5, x: 0, y: 2)
                        if isLoading {
                            ProgressView().scaleEffect(0.6).tint(Color(.systemGray2))
                        } else {
                            Image(systemName: "power")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(isOn == true ? Color(red: 0.13, green: 0.64, blue: 0.33) : Color(.systemGray3))
                                .animation(.easeInOut(duration: 0.25), value: isOn == true)
                        }
                    }
                    .frame(width: knobD, height: knobD)
                    .offset(x: knobOffset)
                    .animation(.spring(response: 0.38, dampingFraction: 0.72), value: isOn)
                }
                .frame(maxWidth: .infinity, minHeight: trackH, maxHeight: trackH)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { trackW = geo.size.width }
                            .onChange(of: geo.size.width) { _, w in trackW = w }
                    }
                )
                .contentShape(Capsule())
                .onTapGesture {
                    guard !isLoading, isConfigured else { return }
                    if isOn == true { showConfirmOff = true } else { sendPower(true) }
                }
                .disabled(!isConfigured)

                // ── Status text + wattage ──
                VStack(spacing: 2) {
                    Group {
                        if let err = errorMsg, isOn == nil {
                            Text(err)
                                .foregroundColor(.orange)
                        } else {
                            Text(isOn == nil
                                 ? lz(en: "Connecting…", de: "Verbinde…", fr: "Connexion…", es: "Conectando…", pt: "Conectando…", it: "Connessione…", zh: "连接中…", tr: "Bağlanıyor…", ru: "Подключение…", pl: "Łączenie…")
                                 : (isOn! ? lz(en: "On", de: "Eingeschaltet", fr: "Allumée", es: "Encendido", pt: "Ligado", it: "Acceso", zh: "已开启", tr: "Açık", ru: "Вкл.", pl: "Wł.")
                                          : lz(en: "Off", de: "Ausgeschaltet", fr: "Éteinte", es: "Apagado", pt: "Desligar", it: "Spegni", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył.")))
                            .foregroundColor(isOn == true ? .green : .secondary)
                        }
                    }
                    .font(.caption2)
                    .animation(.easeInOut(duration: 0.25), value: isOn == true)

                    // Always occupy the line, even before the first reading —
                    // rendering it only once a value exists made the tile grow a
                    // row taller a moment after it appeared.
                    Text(watts.map { String(format: "%.1f W", $0) } ?? " ")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .opacity(watts == nil ? 0 : 1)
                        .animation(.easeInOut(duration: 0.2), value: watts == nil)
                }
                }
                .frame(maxHeight: .infinity)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity)
        .confirmationDialog(
            lz(en: "Really cut power?", de: "Strom wirklich ausschalten?", fr: "Couper l'alimentation ?", es: "¿Cortar la corriente?", pt: "Cortar energia mesmo?", it: "Interrompere davvero l'alimentazione?", zh: "确定要断电吗？", tr: "Güç gerçekten kesilsin mi?", ru: "Действительно отключить питание?", pl: "Na pewno odciąć zasilanie?"),
            isPresented: $showConfirmOff, titleVisibility: .visible) {
            Button(lz(en: "Yes", de: "Ja", fr: "Oui", es: "Sí", pt: "Sim", it: "Sì", zh: "是", tr: "Evet", ru: "Да", pl: "Tak"), role: .destructive) {
                if isBusy { showConfirmBusy = true } else { sendPower(false) }
            }
            Button(lz(en: "No", de: "Nein", fr: "Non", es: "No", pt: "Não", it: "No", zh: "否", tr: "Hayır", ru: "Нет", pl: "Nie"), role: .cancel) {}
        }
        .confirmationDialog(
            lz(en: "Printer is busy — really cut power?", de: "Drucker ist gerade beschäftigt, wirklich ausschalten?", fr: "L'imprimante est occupée, couper quand même ?", es: "La impresora está ocupada, ¿cortar igual?", pt: "A impressora está ocupada — cortar energia mesmo assim?", it: "La stampante è occupata — interrompere comunque l'alimentazione?", zh: "打印机正忙——仍要断电吗？", tr: "Yazıcı meşgul — güç gerçekten kesilsin mi?", ru: "Принтер занят — действительно отключить питание?", pl: "Drukarka jest zajęta — na pewno odciąć zasilanie?"),
            isPresented: $showConfirmBusy, titleVisibility: .visible) {
            Button(lz(en: "Yes", de: "Ja", fr: "Oui", es: "Sí", pt: "Sim", it: "Sì", zh: "是", tr: "Evet", ru: "Да", pl: "Tak"), role: .destructive) {
                sendPower(false)
            }
            Button(lz(en: "No", de: "Nein", fr: "Non", es: "No", pt: "Não", it: "No", zh: "否", tr: "Hayır", ru: "Нет", pl: "Nie"), role: .cancel) {}
        }
        // Kick off the shared monitor's polling loop. This runs synchronously
        // up to its first await, so the loop survives even if this view (and
        // its task) is torn down a moment later by a dashboard re-layout.
        .onAppear {
            monitor.ensurePolling(ip: plugIP, deviceID: deviceID, localKey: localKey, type: plugType)
        }
        // Refresh immediately when the app returns to the foreground.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                monitor.ensurePolling(ip: plugIP, deviceID: deviceID, localKey: localKey, type: plugType)
                monitor.refresh(ip: plugIP, deviceID: deviceID, localKey: localKey, type: plugType)
            }
        }
    }

    // MARK: - Logic
    private func sendPower(_ on: Bool) {
        guard isConfigured else { return }
        isLoading = true
        Task {
            do {
                try await monitor.setPower(on, ip: plugIP, deviceID: deviceID, localKey: localKey, type: plugType)
                await MainActor.run { isLoading = false }
            } catch {
                await MainActor.run { isLoading = false }
            }
        }
    }
}
