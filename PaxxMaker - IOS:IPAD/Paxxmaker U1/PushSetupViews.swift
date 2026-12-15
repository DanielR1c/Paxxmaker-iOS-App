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

// MARK: - Push Mode Info Sheet
struct PushInfoView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {

                    // Server Push
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "cloud.fill")
                                .font(.title2)
                                .foregroundColor(.gray)
                                .frame(width: 36)
                            Text(lz(en: "Server Push", de: "Server-Push", fr: "Push serveur", es: "Push servidor", pt: "Push do Servidor", it: "Push dal Server", zh: "服务器推送", tr: "Sunucu Bildirimi", ru: "Серверные push", pl: "Push z serwera"))
                                .font(.title3.bold())
                        }
                        Text(lz(en: "A small Python script runs continuously on the printer and notifies a Cloudflare server whenever the status changes or progress moves by 1% or more. From there, your iPhone is updated directly via push notification.", de: "Ein kleines Python-Script läuft dauerhaft auf dem Drucker und benachrichtigt einen Cloudflare-Server bei jeder Statusänderung oder wenn sich der Fortschritt um mindestens 1 % ändert. Von dort wird dein iPhone direkt per Push-Benachrichtigung aktualisiert.", fr: "Un petit script Python tourne en permanence sur l'imprimante et informe un serveur Cloudflare à chaque changement d'état ou dès que la progression change d'au moins 1 %. De là, votre iPhone est mis à jour directement par notification push.", es: "Un pequeño script Python corre continuamente en la impresora y notifica a un servidor Cloudflare cada vez que cambia el estado o el progreso varía al menos un 1 %. Desde allí, tu iPhone se actualiza directamente por notificación push.", pt: "Um pequeno script Python roda continuamente na impressora e notifica um servidor Cloudflare sempre que o status muda ou o progresso varia pelo menos 1%. A partir daí, seu iPhone é atualizado diretamente via notificação push.", it: "Un piccolo script Python viene eseguito continuamente sulla stampante e notifica un server Cloudflare ogni volta che lo stato cambia o l'avanzamento varia di almeno l'1%. Da lì, il tuo iPhone viene aggiornato direttamente tramite notifica push.", zh: "一个小型 Python 脚本会持续在打印机上运行，每当状态发生变化或进度变化达到 1% 以上时就会通知 Cloudflare 服务器。之后，您的 iPhone 会通过推送通知直接更新。", tr: "Yazıcıda sürekli küçük bir Python betiği çalışır ve durum değiştiğinde veya ilerleme %1 ya da daha fazla ilerlediğinde bir Cloudflare sunucusunu bilgilendirir. Oradan iPhone'un anlık bildirimle doğrudan güncellenir.", ru: "На принтере постоянно работает небольшой Python-скрипт, который сообщает серверу Cloudflare об изменении статуса или о продвижении прогресса на 1% и более. Оттуда iPhone обновляется напрямую через push-уведомление.", pl: "Na drukarce stale działa mały skrypt w Pythonie, który powiadamia serwer Cloudflare, gdy zmienia się status lub postęp przesuwa się o 1% lub więcej. Stamtąd Twój iPhone jest aktualizowany bezpośrednio przez powiadomienie push."))
                            .foregroundColor(.secondary)

                        VStack(alignment: .leading, spacing: 6) {
                            InfoRow(icon: "checkmark.circle.fill", color: .green,
                                    text: lz(en: "Works even when the app is completely closed", de: "Funktioniert auch wenn die App komplett geschlossen ist", fr: "Fonctionne même si l'app est complètement fermée", es: "Funciona aunque la app esté completamente cerrada", pt: "Funciona mesmo com o app totalmente fechado", it: "Funziona anche ad app completamente chiusa", zh: "即使应用完全关闭也能运行", tr: "Uygulama tamamen kapalıyken bile çalışır", ru: "Работает даже при полностью закрытом приложении", pl: "Działa nawet przy całkowicie zamkniętej aplikacji"))
                            InfoRow(icon: "checkmark.circle.fill", color: .green,
                                    text: lz(en: "Works from anywhere — regardless of your network", de: "Funktioniert von überall — egal ob du zuhause bist oder nicht", fr: "Fonctionne de partout — peu importe votre réseau", es: "Funciona desde cualquier lugar — sin importar tu red", pt: "Funciona de qualquer lugar — independente da sua rede", it: "Funziona ovunque — indipendentemente dalla tua rete", zh: "无论您在哪个网络，随时随地可用", tr: "Her yerden çalışır — ağından bağımsız olarak", ru: "Работает откуда угодно — независимо от вашей сети", pl: "Działa z każdego miejsca — niezależnie od Twojej sieci"))
                            InfoRow(icon: "checkmark.circle.fill", color: .green,
                                    text: lz(en: "Progress, pause, error and completion in real time", de: "Fortschritt, Pause, Fehler und Abschluss in Echtzeit", fr: "Progression, pause, erreur et fin en temps réel", es: "Progreso, pausa, error y finalización en tiempo real", pt: "Progresso, pausa, erro e conclusão em tempo real", it: "Avanzamento, pausa, errore e completamento in tempo reale", zh: "实时显示进度、暂停、错误和完成状态", tr: "İlerleme, duraklatma, hata ve tamamlanma gerçek zamanlı", ru: "Прогресс, пауза, ошибка и завершение в реальном времени", pl: "Postęp, pauza, błąd i zakończenie w czasie rzeczywistym"))
                            InfoRow(icon: "info.circle.fill", color: .orange,
                                    text: lz(en: "One-time setup on the printer required", de: "Einmalige Einrichtung auf dem Drucker nötig", fr: "Configuration unique sur l'imprimante requise", es: "Configuración única en la impresora necesaria", pt: "Configuração única na impressora é necessária", it: "È richiesta una configurazione una tantum sulla stampante", zh: "需要在打印机上进行一次性设置", tr: "Yazıcıda bir kerelik kurulum gerekir", ru: "Требуется однократная настройка на принтере", pl: "Wymagana jednorazowa konfiguracja na drukarce"))
                        }

                        Text(lz(en: "Flow", de: "Ablauf", fr: "Flux", es: "Flujo", pt: "Fluxo", it: "Flusso", zh: "流量", tr: "Akış", ru: "Поток", pl: "Przepływ"))
                            .font(.headline)
                            .padding(.top, 4)
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                FlowStep(icon: "printer.fill",    color: .gray,   label: lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka"))
                                connector
                                FlowStep(icon: "cloud.fill",      color: .gray, label: "Cloudflare")
                                connector
                                FlowStep(icon: "applelogo",       color: .primary.opacity(0.7), label: "Apple Server")
                                connector
                                FlowStep(icon: "iphone",          color: .blue,   label: "iPhone")
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding()
                    .background(Color(.systemGray6))
                    .cornerRadius(14)

                    // Local
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "iphone")
                                .font(.title2)
                                .foregroundColor(.blue)
                                .frame(width: 36)
                            Text(lz(en: "Local", de: "Lokal", fr: "Local", es: "Local", pt: "Local", it: "Locale", zh: "本地", tr: "Yerel", ru: "Локально", pl: "Lokalnie"))
                                .font(.title3.bold())
                        }
                        Text(lz(en: "The app queries Moonraker directly and updates the Live Activity itself. No script, no server.", de: "Die App fragt Moonraker direkt ab und aktualisiert die Live Activity selbst. Kein Script, kein Server.", fr: "L'app interroge Moonraker directement et met à jour la Live Activity elle-même. Pas de script, pas de serveur.", es: "La app consulta Moonraker directamente y actualiza la Live Activity por sí misma. Sin script, sin servidor.", pt: "O app consulta o Moonraker diretamente e atualiza a Live Activity sozinho. Sem script, sem servidor.", it: "L'app interroga direttamente Moonraker e aggiorna essa stessa la Live Activity. Nessuno script, nessun server.", zh: "应用直接查询 Moonraker 并自行更新灵动岛实时活动。无需脚本，无需服务器。", tr: "Uygulama Moonraker'ı doğrudan sorgular ve Canlı Etkinliği kendisi günceller. Betik yok, sunucu yok.", ru: "Приложение напрямую опрашивает Moonraker и само обновляет Live Activity. Без скрипта и сервера.", pl: "Aplikacja bezpośrednio odpytuje Moonraker i sama aktualizuje Aktywność na żywo. Bez skryptu, bez serwera."))
                            .foregroundColor(.secondary)

                        VStack(alignment: .leading, spacing: 6) {
                            InfoRow(icon: "checkmark.circle.fill", color: .green,
                                    text: lz(en: "No setup needed — works immediately", de: "Kein Setup nötig — funktioniert sofort", fr: "Aucune configuration — fonctionne immédiatement", es: "Sin configuración — funciona de inmediato", pt: "Sem necessidade de configuração — funciona imediatamente", it: "Nessuna configurazione necessaria — funziona immediatamente", zh: "无需设置——立即可用", tr: "Kurulum gerekmez — hemen çalışır", ru: "Настройка не нужна — работает сразу", pl: "Bez konfiguracji — działa od razu"))
                            InfoRow(icon: "checkmark.circle.fill", color: .green,
                                    text: lz(en: "No script on the printer", de: "Kein Script auf dem Drucker", fr: "Pas de script sur l'imprimante", es: "Sin script en la impresora", pt: "Sem script na impressora", it: "Nessuno script sulla stampante", zh: "打印机上无需脚本", tr: "Yazıcıda betik yok", ru: "Без скрипта на принтере", pl: "Brak skryptu na drukarce"))
                            InfoRow(icon: "info.circle.fill", color: .orange,
                                    text: lz(en: "Requires network access to the printer (home network or OctoEverywhere)", de: "Benötigt Netzwerkzugang zum Drucker (Heimnetz oder OctoEverywhere)", fr: "Nécessite un accès réseau à l'imprimante (réseau local ou OctoEverywhere)", es: "Requiere acceso de red a la impresora (red local u OctoEverywhere)", pt: "Requer acesso à rede da impressora (rede doméstica ou OctoEverywhere)", it: "Richiede accesso di rete alla stampante (rete domestica o OctoEverywhere)", zh: "需要网络访问打印机（家庭网络或 OctoEverywhere）", tr: "Yazıcıya ağ erişimi gerekir (ev ağı veya OctoEverywhere)", ru: "Нужен сетевой доступ к принтеру (домашняя сеть или OctoEverywhere)", pl: "Wymaga dostępu sieciowego do drukarki (sieć domowa lub OctoEverywhere)"))
                            InfoRow(icon: "info.circle.fill", color: .orange,
                                    text: lz(en: "Updates only while the app is in the foreground or background", de: "Updates nur solange die App im Vordergrund oder Hintergrund läuft", fr: "Mises à jour uniquement si l'app est au premier plan ou en arrière-plan", es: "Actualizaciones solo mientras la app esté en primer plano o en segundo plano", pt: "Atualiza apenas enquanto o app está em primeiro ou segundo plano", it: "Si aggiorna solo mentre l'app è in primo piano o in background", zh: "仅在应用处于前台或后台时更新", tr: "Yalnızca uygulama ön planda veya arka plandayken güncellenir", ru: "Обновляется, только пока приложение на переднем плане или в фоне", pl: "Aktualizuje się tylko, gdy aplikacja jest na pierwszym planie lub w tle"))
                        }
                    }
                    .padding()
                    .background(Color(.systemGray6))
                    .cornerRadius(14)
                }
                .padding()
            }
            .navigationTitle(lz(en: "Push Modes Explained", de: "Push-Modi erklärt", fr: "Modes push expliqués", es: "Modos push explicados", pt: "Modos de Push Explicados", it: "Modalità Push Spiegate", zh: "推送模式说明", tr: "Bildirim modlarının açıklaması", ru: "Режимы push: пояснение", pl: "Tryby push — wyjaśnienie"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
        }
    }

    private var connector: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.3))
            .frame(width: 2, height: 16)
            .frame(maxWidth: .infinity)
    }
}

struct InfoRow: View {
    let icon: String; let color: Color; let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundColor(color).font(.callout)
            Text(text).font(.callout).foregroundColor(.secondary)
        }
    }
}

struct FlowStep: View {
    let icon: String; let color: Color; let label: String
    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .foregroundColor(color)
                .font(.body)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Push Auto-Setup (inline card)
struct PushAutoSetupView: View {
    let printerID: String
    let secret: String
    let printerIP: String
    let printerType: PrinterConfig.PrinterType
    // Hoisted into PrinterEditView so the Local-switch removal (switchToLocal)
    // reuses the EXACT same values as this card's own "Remove from printer"
    // button — two independently-recomputed credential lookups had drifted
    // out of sync (wrong username / stale password) even after both should
    // have pointed at the same Keychain entry.
    @Binding var sshUsername: String
    @Binding var sshPassword: String
    var onSecretAdopted: (String) -> Void = { _ in }

    private var printerHost: String {
        printerIP
            .replacingOccurrences(of: "http://",  with: "")
            .replacingOccurrences(of: "https://", with: "")
            .components(separatedBy: ":").first?
            .trimmingCharacters(in: .whitespaces) ?? printerIP
    }

    // Fallback login user when auto-detection / manual entry is empty.
    private var defaultUser: String {
        switch printerType {
        case .snapmakerU1:  return "root"
        case .singleNozzle: return "pi"
        }
    }
    // Standard Klipper hosts need sudo to install a systemd service; the U1 is
    // already root.
    private var useSudo: Bool { printerType == .singleNozzle }

    @State private var sshRunning = false
    /// nil = not checked yet. The installer registers Moonraker notifiers
    /// named paxxmaker_*, and those are readable over plain HTTP — so the
    /// app can tell an already-installed printer from a fresh one instead
    /// of always offering to set it up.
    @State private var installedOnPrinter: Bool? = nil
    /// Version marker from the notifier config. nil while unknown; the empty
    /// string means the file exists WITHOUT a marker — which can only be an
    /// install from before the marker existed, so it is outdated by definition.
    @State private var bridgeVersion: String? = nil
    /// The printer could not be asked (no VPN, switched off) — said so,
    /// instead of quietly showing nothing.
    @State private var versionCheckFailed = false
    /// The bridge version this app build expects the Worker to ship.
    private let expectedBridgeVersion = paxxmakerExpectedBridgeVersion
    @State private var sshSuccess: Bool? = nil
    @State private var sshResultText: String? = nil
    @State private var sshErrorDetail: String? = nil
    /// The fix for a "not reachable" case, behind the "?" next to the title.
    @State private var sshHelp: String? = nil
    @State private var showSSHHelp = false
    // Note: the install/remove confirmations live in their own child views
    // (PushInstallButton / PushRemoveButton) — dialogs sharing one view or
    // one state in this Form hierarchy got mixed up by SwiftUI.

    private func checkInstalledOnPrinter() async {
        let base = printerIP.hasPrefix("http") ? printerIP : "http://\(printerIP)"
        // Bypass the URL cache: right after a re-install the old file (without
        // the version marker) would otherwise be served again and the
        // "older version" warning would stay although the install succeeded.
        func fresh(_ u: URL) -> URLRequest {
            var r = URLRequest(url: u, timeoutInterval: 10)
            r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            return r
        }
        guard let url = URL(string: "\(base)/server/config"),
              let (data, _) = try? await URLSession.shared.data(for: fresh(url)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cfg = (json["result"] as? [String: Any])?["config"] as? [String: Any]
        else {
            await MainActor.run { versionCheckFailed = true }
            return
        }
        let found = cfg.keys.contains { $0.lowercased().hasPrefix("notifier paxxmaker") }
        await MainActor.run { installedOnPrinter = found; versionCheckFailed = false }
        guard found else { return }
        // The marker lives in the notifier config, the only file of the install
        // that Moonraker actually serves. Two possible locations: paxx12 loads
        // extended/moonraker/*.cfg, standard Klipper gets its own file.
        for path in ["extended/moonraker/paxxmaker.cfg", "paxxmaker-moonraker.conf"] {
            guard let u = URL(string: "\(base)/server/files/config/\(path)"),
                  let (d, r) = try? await URLSession.shared.data(for: fresh(u)),
                  (r as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: d, encoding: .utf8) else { continue }
            var version = ""
            for line in text.split(separator: "\n") where line.contains("paxxmaker-version:") {
                version = line.split(separator: ":").last?
                    .trimmingCharacters(in: .whitespaces) ?? ""
            }
            await MainActor.run { bridgeVersion = version }
            return
        }
    }

    private func runSSH(uninstall: Bool) {
        guard !sshPassword.isEmpty else {
            sshSuccess = false
            sshResultText = lz(en: "Please enter the SSH password first.", de: "Bitte zuerst das SSH-Passwort eingeben.", fr: "Veuillez d'abord saisir le mot de passe SSH.", es: "Introduce primero la contraseña SSH.", pt: "Insira primeiro a senha SSH.", it: "Inserisci prima la password SSH.", zh: "请先输入 SSH 密码。", tr: "Lütfen önce SSH parolasını gir.", ru: "Сначала введите пароль SSH.", pl: "Najpierw wpisz hasło SSH.")
            sshErrorDetail = nil
            return
        }
        haptic()
        sshRunning = true; sshSuccess = nil; sshResultText = nil; sshErrorDetail = nil; sshHelp = nil
        let host = printerHost
        let user = sshUsername.trimmingCharacters(in: .whitespaces).isEmpty ? defaultUser : sshUsername.trimmingCharacters(in: .whitespaces)
        let pw = sshPassword
        let sudo = useSudo
        let pid = printerID, sec = secret
        let type = printerType
        Task {
            do {
                if uninstall {
                    _ = try await SSHInstaller.uninstall(host: host, user: user, password: pw,
                                                         workerURL: CloudflarePushService.workerURL, secret: sec,
                                                         useSudo: sudo)
                } else {
                    // The U1's firmware wipes everything except /oem and printer_data
                    // on every boot — OctoEverywhere is the only available autostart
                    // hook. Without it the bridge would silently stop working after
                    // the next printer restart, so block setup until it's there.
                    if type == .snapmakerU1 {
                        // Distinguish "printer unreachable" from "OctoEverywhere
                        // missing": a connection failure must NOT show the
                        // misleading OE hint (that's what `try? ... ?? false` did).
                        let hasOcto: Bool
                        do {
                            hasOcto = try await SSHInstaller.checkOctoEverywhereInstalled(host: host, user: user, password: pw)
                        } catch {
                            await MainActor.run {
                                sshRunning = false
                                sshSuccess = false
                                if let why = sshReachText(error) {
                                    sshResultText = why.title
                                    sshErrorDetail = why.tech
                                    sshHelp = why.hint
                                } else if case SSHInstallError.connection = error {
                                    sshResultText = lz(en: "Printer not reachable", de: "Drucker nicht erreichbar", fr: "Imprimante injoignable", es: "Impresora no accesible", pt: "Impressora inacessível", it: "Stampante non raggiungibile", zh: "无法连接打印机", tr: "Yazıcıya ulaşılamıyor", ru: "Принтер недоступен", pl: "Drukarka nieosiągalna")
                                    sshErrorDetail = lz(en: "Check that the printer is powered on and connected to the same network, then try again.", de: "Prüfe, ob der Drucker eingeschaltet und im selben Netzwerk ist, dann erneut versuchen.", fr: "Vérifiez que l'imprimante est allumée et connectée au même réseau, puis réessayez.", es: "Comprueba que la impresora esté encendida y en la misma red, luego inténtalo de nuevo.", pt: "Verifique se a impressora está ligada e na mesma rede, depois tente novamente.", it: "Verifica che la stampante sia accesa e connessa alla stessa rete, poi riprova.", zh: "请确认打印机已开机并连接到同一网络，然后重试。", tr: "Yazıcının açık ve aynı ağa bağlı olduğunu kontrol et, sonra tekrar dene.", ru: "Проверьте, что принтер включён и подключён к той же сети, и попробуйте снова.", pl: "Sprawdź, czy drukarka jest włączona i połączona z tą samą siecią, a potem spróbuj ponownie.")
                                } else {
                                    sshResultText = lz(en: "Setup failed", de: "Einrichtung fehlgeschlagen", fr: "Échec de la configuration", es: "Error de configuración", pt: "Falha na configuração", it: "Configurazione non riuscita", zh: "设置失败", tr: "Kurulum başarısız", ru: "Настройка не удалась", pl: "Konfiguracja nie powiodła się")
                                    sshErrorDetail = error.localizedDescription
                                }
                            }
                            return
                        }
                        guard hasOcto else {
                            await MainActor.run {
                                sshRunning = false
                                sshSuccess = false
                                sshResultText = lz(en: "OctoEverywhere required", de: "OctoEverywhere erforderlich", fr: "OctoEverywhere requis", es: "OctoEverywhere requerido", pt: "OctoEverywhere necessário", it: "OctoEverywhere richiesto", zh: "需要 OctoEverywhere", tr: "OctoEverywhere gerekli", ru: "Нужен OctoEverywhere", pl: "Wymagany OctoEverywhere")
                                sshErrorDetail = lz(en: "The printer's firmware resets almost everything on every restart — OctoEverywhere is the only thing that keeps running afterwards, and Server Push needs it to restart itself with it. Enable it first: in this printer's Config tab under Cloud Access → OctoEverywhere, then try Setup again.", de: "Die Firmware des Druckers setzt bei jedem Neustart fast alles zurück — nur OctoEverywhere läuft danach noch, und Server-Push braucht es, um sich mit ihm neu zu starten. Aktiviere es zuerst: im Konfiguration-Reiter dieses Druckers unter Cloud Access → OctoEverywhere, dann Einrichtung erneut versuchen.", fr: "Le firmware de l'imprimante réinitialise presque tout à chaque redémarrage — seul OctoEverywhere continue de fonctionner après, et Server Push en a besoin pour redémarrer avec lui. Activez-le d'abord : dans l'onglet Config de cette imprimante sous Cloud Access → OctoEverywhere, puis réessayez la configuration.", es: "El firmware de la impresora reinicia casi todo en cada reinicio — solo OctoEverywhere sigue funcionando después, y Server Push lo necesita para reiniciarse con él. Actívalo primero: en la pestaña Config de esta impresora, en Cloud Access → OctoEverywhere, luego intenta la configuración de nuevo.", pt: "O firmware da impressora reinicia quase tudo a cada reinício — apenas o OctoEverywhere continua rodando depois, e o Server Push precisa dele para reiniciar junto. Ative-o primeiro: na aba Configuração desta impressora, em Cloud Access → OctoEverywhere, depois tente a configuração novamente.", it: "Il firmware della stampante reimposta quasi tutto a ogni riavvio — solo OctoEverywhere continua a funzionare dopo, e Server Push ne ha bisogno per riavviarsi con esso. Attivalo prima: nella scheda Configurazione di questa stampante, in Cloud Access → OctoEverywhere, poi riprova la configurazione.", zh: "打印机固件几乎每次重启都会重置所有内容——只有 OctoEverywhere 之后仍会运行，服务器推送需要依靠它一起重启。请先启用：在此打印机的“配置”标签页中，进入 Cloud Access → OctoEverywhere，然后重新尝试设置。", tr: "Yazıcının yazılımı her yeniden başlatmada neredeyse her şeyi sıfırlar — sonrasında çalışmaya devam eden tek şey OctoEverywhere'dir ve Sunucu Bildirimi onunla birlikte yeniden başlamak için ona ihtiyaç duyar. Önce etkinleştir: bu yazıcının Config sekmesinde Cloud Access → OctoEverywhere altında, sonra Kurulumu tekrar dene.", ru: "Прошивка принтера при каждом перезапуске сбрасывает почти всё — после этого продолжает работать только OctoEverywhere, и серверным push он нужен, чтобы перезапускаться вместе с ним. Сначала включите его: на вкладке Config этого принтера в разделе Cloud Access → OctoEverywhere, затем повторите настройку.", pl: "Oprogramowanie drukarki przy każdym restarcie resetuje prawie wszystko — potem działa dalej tylko OctoEverywhere, a push z serwera potrzebuje go, by uruchamiać się razem z nim. Najpierw go włącz: w karcie Config tej drukarki w Cloud Access → OctoEverywhere, potem ponów konfigurację.")
                            }
                            return
                        }
                    }
                    // Weg 1 (Multi-Device): Falls der Drucker schon eingerichtet ist,
                    // dessen Schluessel uebernehmen — dann bekommen iPhone UND iPad
                    // die Push, statt dass sich beide gegenseitig "ueberschreiben".
                    var effectiveSecret = sec
                    if let existing = try? await SSHInstaller.readExistingSecret(host: host, user: user, password: pw),
                       !existing.isEmpty, existing != sec {
                        effectiveSecret = existing
                        await MainActor.run { onSecretAdopted(existing) }
                    }
                    // Token VOR der Installation registrieren: die Bridge prueft
                    // direkt nach dem Start, ob überhaupt ein Gerät Push will,
                    // und wuerde sich sonst sofort wieder selbst deinstallieren
                    // (die Registrierung beim "Speichern" kaeme zu spaet).
                    if let token = CloudflarePushService.shared.storedDeviceToken {
                        try? await CloudflarePushService.shared.registerDeviceToken(
                            workerURL: CloudflarePushService.workerURL, printerID: pid,
                            deviceToken: token, secret: effectiveSecret)
                    }
                    _ = try await SSHInstaller.install(host: host, user: user, password: pw,
                                                       workerURL: CloudflarePushService.workerURL,
                                                       printerID: pid, secret: effectiveSecret,
                                                       useSudo: sudo)
                }
                await MainActor.run {
                    sshSuccess = true
                    sshResultText = uninstall
                        ? lz(en: "Successfully removed", de: "Löschen erfolgreich", fr: "Suppression réussie", es: "Eliminado correctamente", pt: "Removido com sucesso", it: "Rimozione riuscita", zh: "移除成功", tr: "Başarıyla kaldırıldı", ru: "Успешно удалено", pl: "Pomyślnie usunięto")
                        : lz(en: "Setup successful", de: "Einrichtung erfolgreich", fr: "Configuration réussie", es: "Configuración correcta", pt: "Configuração concluída", it: "Configurazione riuscita", zh: "设置成功", tr: "Kurulum başarılı", ru: "Настройка выполнена", pl: "Konfiguracja zakończona")
                    sshRunning = false
                    // Save the working password so later actions (e.g. removing
                    // the bridge via SSH when switching to Local push) don't
                    // fail with an empty/wrong password.
                    if uninstall {
                        SSHCredentialStore.delete(for: pid)
                        SSHUsernameStore.delete(for: pid)
                    } else {
                        SSHCredentialStore.save(pw, for: pid)
                        SSHUsernameStore.save(user, for: pid)
                    }
                    if uninstall {
                        installedOnPrinter = false; bridgeVersion = nil
                    }
                }
                if !uninstall {
                    // Re-read what is on the printer now so the version note
                    // reflects the fresh install instead of the previous check.
                    await MainActor.run { bridgeVersion = nil }
                    await checkInstalledOnPrinter()
                    // "Successful" only if the new version really arrived.
                    await MainActor.run {
                        if let v = bridgeVersion, v.isEmpty || v.compare(expectedBridgeVersion, options: .numeric) == .orderedAscending {
                            sshSuccess = false
                            sshResultText = lz(en: "Setup not completed", de: "Einrichtung nicht abgeschlossen", fr: "Configuration non terminée", es: "Configuración no completada", pt: "Configuração não concluída", it: "Configurazione non completata", zh: "设置未完成", tr: "Kurulum tamamlanmadı", ru: "Настройка не завершена", pl: "Konfiguracja nie została ukończona")
                            sshErrorDetail = lz(en: "The printer still has version \(v.isEmpty ? "?" : v). Please try again.", de: "Auf dem Drucker ist weiterhin Version \(v.isEmpty ? "?" : v). Bitte erneut versuchen.", fr: "L'imprimante a toujours la version \(v.isEmpty ? "?" : v). Veuillez réessayer.", es: "La impresora sigue con la versión \(v.isEmpty ? "?" : v). Inténtalo de nuevo.", pt: "A impressora ainda tem a versão \(v.isEmpty ? "?" : v). Tente novamente.", it: "Sulla stampante c'è ancora la versione \(v.isEmpty ? "?" : v). Riprova.", zh: "打印机上仍是版本 \(v.isEmpty ? "?" : v)。请重试。", tr: "Yazıcıda hâlâ sürüm \(v.isEmpty ? "?" : v) var. Lütfen tekrar dene.", ru: "На принтере всё ещё версия \(v.isEmpty ? "?" : v). Попробуйте снова.", pl: "Na drukarce nadal jest wersja \(v.isEmpty ? "?" : v). Spróbuj ponownie.")
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    sshSuccess = false
                    sshResultText = uninstall
                        ? lz(en: "Removal failed", de: "Löschen fehlgeschlagen", fr: "Échec de la suppression", es: "Error al eliminar", pt: "Falha ao remover", it: "Rimozione non riuscita", zh: "移除失败", tr: "Kaldırma başarısız", ru: "Удаление не удалось", pl: "Usuwanie nie powiodło się")
                        : lz(en: "Setup failed", de: "Einrichtung fehlgeschlagen", fr: "Échec de la configuration", es: "Error de configuración", pt: "Falha na configuração", it: "Configurazione non riuscita", zh: "设置失败", tr: "Kurulum başarısız", ru: "Настройка не удалась", pl: "Konfiguracja nie powiodła się")
                    sshErrorDetail = error.localizedDescription
                    if let why = sshReachText(error) { sshResultText = why.title; sshErrorDetail = why.tech; sshHelp = why.hint }
                    sshRunning = false
                }
            }
        }
    }

    /// "Not reachable", told apart: what failed, what to check, and the code
    /// plus the technical detail — so a report from TestFlight says exactly
    /// where it stops.
    private func sshReachText(_ error: Error) -> (title: String, hint: String, tech: String)? {
        guard case SSHInstallError.unreachable(let r, let tech) = error else { return nil }
        let title: String, hint: String
        switch r {
        case .resolve:
            title = lz(en: "Printer address not found", de: "Druckeradresse nicht gefunden", fr: "Adresse de l'imprimante introuvable", es: "Dirección de la impresora no encontrada", pt: "Endereço da impressora não encontrado", it: "Indirizzo della stampante non trovato", zh: "找不到打印机地址", tr: "Yazıcı adresi bulunamadı", ru: "Адрес принтера не найден", pl: "Nie znaleziono adresu drukarki")
            hint = lz(en: "Enter the printer's IP address (e.g. 192.168.1.50) in the printer settings instead of a name or remote link.",
                      de: "Trage in den Druckereinstellungen die IP-Adresse des Druckers ein (z. B. 192.168.1.50) statt eines Namens oder Fernzugriffs-Links.",
                      fr: "Saisissez l'adresse IP de l'imprimante (ex. 192.168.1.50) dans ses réglages au lieu d'un nom ou d'un lien distant.",
                      es: "Introduce la dirección IP de la impresora (p. ej. 192.168.1.50) en sus ajustes en lugar de un nombre o enlace remoto.",
                      pt: "Insira o endereço IP da impressora (ex. 192.168.1.50) nas configurações em vez de um nome ou link remoto.",
                      it: "Inserisci l'indirizzo IP della stampante (es. 192.168.1.50) nelle impostazioni invece di un nome o link remoto.",
                      zh: "请在打印机设置中填写打印机的 IP 地址（如 192.168.1.50），而不是名称或远程链接。", tr: "Yazıcı ayarlarına bir ad veya uzak bağlantı yerine yazıcının IP adresini gir (örn. 192.168.1.50).", ru: "Введите в настройках принтера его IP-адрес (напр. 192.168.1.50) вместо имени или удалённой ссылки.", pl: "Wpisz w ustawieniach drukarki jej adres IP (np. 192.168.1.50) zamiast nazwy lub linku zdalnego.")
        case .refused:
            title = lz(en: "SSH is not active on the printer", de: "SSH ist am Drucker nicht aktiv", fr: "SSH n'est pas actif sur l'imprimante", es: "SSH no está activo en la impresora", pt: "SSH não está ativo na impressora", it: "SSH non è attivo sulla stampante", zh: "打印机未启用 SSH", tr: "Yazıcıda SSH etkin değil", ru: "SSH на принтере не включён", pl: "SSH nie jest aktywne na drukarce")
            hint = lz(en: "The printer answers, but SSH (port 22) is off. Two switches are needed:\n1. On the printer display: Settings → Maintenance → Root Access → agree → Open.\n2. In PaxxMaker: this printer's Config tab → Remote Access → set \"SSH Access\" to Enabled. (No Config tab? Settings → Advanced → turn on Firmware Configuration.)\nThen try again — no restart needed.",
                      de: "Der Drucker antwortet, aber SSH (Port 22) ist aus. Es braucht zwei Schalter:\n1. Am Drucker-Display: Einstellungen → Wartung → Root Access → zustimmen → Öffnen.\n2. In PaxxMaker: Reiter Konfiguration dieses Druckers → Remote Access → \"SSH Access\" auf Enabled stellen. (Kein Reiter Konfiguration? Einstellungen → Erweitert → Firmware-Konfiguration einschalten.)\nDann erneut versuchen — ein Neustart ist nicht nötig.",
                      fr: "L'imprimante répond, mais SSH (port 22) est désactivé. Deux réglages sont nécessaires :\n1. Sur l'écran de l'imprimante : Paramètres → Maintenance → Root Access → accepter → Ouvrir.\n2. Dans PaxxMaker : onglet Config de cette imprimante → Remote Access → mettre \"SSH Access\" sur Enabled. (Pas d'onglet Config ? Paramètres → Avancé → activer Configuration Firmware.)\nPuis réessayez — aucun redémarrage nécessaire.",
                      es: "La impresora responde, pero SSH (puerto 22) está desactivado. Hacen falta dos ajustes:\n1. En la pantalla de la impresora: Ajustes → Mantenimiento → Root Access → aceptar → Abrir.\n2. En PaxxMaker: pestaña Config de esta impresora → Remote Access → pon \"SSH Access\" en Enabled. (¿No ves la pestaña Config? Ajustes → Avanzado → activa Configuración Firmware.)\nLuego inténtalo de nuevo; no hace falta reiniciar.",
                      pt: "A impressora responde, mas o SSH (porta 22) está desligado. São necessárias duas opções:\n1. No ecrã da impressora: Configurações → Manutenção → Root Access → aceitar → Abrir.\n2. No PaxxMaker: aba Configuração desta impressora → Remote Access → coloque \"SSH Access\" em Enabled. (Sem aba Configuração? Configurações → Avançado → ative Configuração de Firmware.)\nDepois tente novamente — não é preciso reiniciar.",
                      it: "La stampante risponde, ma SSH (porta 22) è disattivato. Servono due impostazioni:\n1. Sul display della stampante: Impostazioni → Manutenzione → Root Access → accetta → Apri.\n2. In PaxxMaker: scheda Configurazione di questa stampante → Remote Access → imposta \"SSH Access\" su Enabled. (Nessuna scheda Configurazione? Impostazioni → Avanzate → attiva Configurazione Firmware.)\nPoi riprova — non serve riavviare.",
                      zh: "打印机有响应，但 SSH（端口 22）已关闭。需要打开两个开关：\n1. 在打印机屏幕上：设置 → 维护 → Root Access → 同意 → 打开。\n2. 在 PaxxMaker 中：此打印机的“配置”标签页 → Remote Access → 将“SSH Access”设为 Enabled。（没有“配置”标签页？设置 → 高级 → 启用固件配置。）\n然后重试——无需重启。", tr: "Yazıcı yanıt veriyor ama SSH (port 22) kapalı. İki anahtar gerekli:\n1. Yazıcı ekranında: Settings → Maintenance → Root Access → kabul et → Open.\n2. PaxxMaker'da: bu yazıcının Config sekmesi → Remote Access → \"SSH Access\"i Enabled yap. (Config sekmesi yok mu? Ayarlar → Gelişmiş → Yazılım Yapılandırması'nı aç.)\nSonra tekrar dene — yeniden başlatma gerekmez.", ru: "Принтер отвечает, но SSH (порт 22) выключен. Нужны два переключателя:\n1. На экране принтера: Settings → Maintenance → Root Access → согласиться → Open.\n2. В PaxxMaker: вкладка Config этого принтера → Remote Access → установите \"SSH Access\" в Enabled. (Нет вкладки Config? Настройки → Дополнительно → включите «Конфигурация прошивки».)\nЗатем попробуйте снова — перезапуск не нужен.", pl: "Drukarka odpowiada, ale SSH (port 22) jest wyłączone. Potrzebne są dwa przełączniki:\n1. Na ekranie drukarki: Settings → Maintenance → Root Access → zaakceptuj → Open.\n2. W PaxxMaker: karta Config tej drukarki → Remote Access → ustaw \"SSH Access\" na Enabled. (Brak karty Config? Ustawienia → Zaawansowane → włącz Konfiguracja oprogramowania.)\nPotem spróbuj ponownie — restart nie jest potrzebny.")
        case .noRoute:
            title = lz(en: "No connection to the printer", de: "Keine Verbindung zum Drucker", fr: "Aucune connexion à l'imprimante", es: "Sin conexión con la impresora", pt: "Sem conexão com a impressora", it: "Nessuna connessione alla stampante", zh: "无法连接到打印机", tr: "Yazıcıyla bağlantı yok", ru: "Нет связи с принтером", pl: "Brak połączenia z drukarką")
            hint = lz(en: "This device finds no way to the printer. Is it in the same Wi-Fi (not a guest network), with VPN off? Also check iOS Settings → Privacy → Local Network → PaxxMaker.",
                      de: "Dieses Gerät findet keinen Weg zum Drucker. Ist es im selben WLAN (kein Gastnetz) und ohne VPN? Prüfe auch iOS-Einstellungen → Datenschutz → Lokales Netzwerk → PaxxMaker.",
                      fr: "Cet appareil ne trouve aucun chemin vers l'imprimante. Est-il sur le même Wi-Fi (pas un réseau invité), sans VPN ? Vérifiez aussi Réglages iOS → Confidentialité → Réseau local → PaxxMaker.",
                      es: "Este dispositivo no encuentra camino a la impresora. ¿Está en la misma Wi-Fi (no de invitados) y sin VPN? Revisa también Ajustes de iOS → Privacidad → Red local → PaxxMaker.",
                      pt: "Este aparelho não encontra caminho até a impressora. Está no mesmo Wi-Fi (não de convidados) e sem VPN? Verifique também Ajustes do iOS → Privacidade → Rede local → PaxxMaker.",
                      it: "Questo dispositivo non trova la strada verso la stampante. È nella stessa Wi-Fi (non ospiti) e senza VPN? Controlla anche Impostazioni iOS → Privacy → Rete locale → PaxxMaker.",
                      zh: "此设备找不到通往打印机的路径。是否在同一 Wi-Fi（非访客网络）且未开启 VPN？另请检查 iOS 设置 → 隐私 → 本地网络 → PaxxMaker。", tr: "Bu cihaz yazıcıya bir yol bulamıyor. Aynı Wi-Fi'de mi (misafir ağı değil), VPN kapalı mı? Ayrıca iOS Ayarlar → Gizlilik → Yerel Ağ → PaxxMaker'ı kontrol et.", ru: "Это устройство не находит путь к принтеру. Оно в той же сети Wi-Fi (не гостевой), VPN выключен? Также проверьте Настройки iOS → Конфиденциальность → Локальная сеть → PaxxMaker.", pl: "To urządzenie nie znajduje drogi do drukarki. Czy jest w tej samej sieci Wi-Fi (nie gościnnej), z wyłączonym VPN? Sprawdź też Ustawienia iOS → Prywatność → Sieć lokalna → PaxxMaker.")
        case .timeout:
            title = lz(en: "Printer does not answer", de: "Drucker antwortet nicht", fr: "L'imprimante ne répond pas", es: "La impresora no responde", pt: "A impressora não responde", it: "La stampante non risponde", zh: "打印机无响应", tr: "Yazıcı yanıt vermiyor", ru: "Принтер не отвечает", pl: "Drukarka nie odpowiada")
            hint = lz(en: "No answer from the printer. Is it switched on and in the same Wi-Fi? If so, a firewall or a network that keeps devices apart may block port 22.",
                      de: "Keine Antwort vom Drucker. Ist er eingeschaltet und im selben WLAN? Wenn ja, blockiert evtl. eine Firewall oder ein Netz, das Geräte voneinander trennt, den Port 22.",
                      fr: "Aucune réponse sur le port 22 — souvent un pare-feu ou un réseau qui isole les appareils. L'imprimante est-elle allumée et sur le même Wi-Fi ?",
                      es: "Sin respuesta en el puerto 22: a menudo un cortafuegos o una red que aísla los dispositivos. ¿Está la impresora encendida y en la misma Wi-Fi?",
                      pt: "Sem resposta na porta 22 — muitas vezes um firewall ou uma rede que isola os aparelhos. A impressora está ligada e no mesmo Wi-Fi?",
                      it: "Nessuna risposta sulla porta 22 — spesso un firewall o una rete che isola i dispositivi. La stampante è accesa e nella stessa Wi-Fi?",
                      zh: "端口 22 无响应——通常是防火墙或隔离设备的网络。打印机是否已开机并在同一 Wi-Fi 中？", tr: "Yazıcıdan yanıt yok. Açık mı ve aynı Wi-Fi'de mi? Öyleyse bir güvenlik duvarı veya cihazları ayıran bir ağ port 22'yi engelliyor olabilir.", ru: "Нет ответа от принтера. Он включён и в той же сети Wi-Fi? Если да, порт 22 может блокировать брандмауэр или сеть, изолирующая устройства.", pl: "Brak odpowiedzi drukarki. Czy jest włączona i w tej samej sieci Wi-Fi? Jeśli tak, port 22 może blokować zapora lub sieć izolująca urządzenia.")
        case .handshake:
            title = lz(en: "SSH connection failed", de: "SSH-Verbindung fehlgeschlagen", fr: "Échec de la connexion SSH", es: "Falló la conexión SSH", pt: "Falha na conexão SSH", it: "Connessione SSH non riuscita", zh: "SSH 连接失败", tr: "SSH bağlantısı başarısız", ru: "Не удалось подключиться по SSH", pl: "Połączenie SSH nie powiodło się")
            hint = lz(en: "Port 22 answers, but not like the printer's SSH. Restart the printer and try again.",
                      de: "Port 22 antwortet, aber nicht wie das SSH des Druckers. Starte den Drucker neu und versuche es erneut.",
                      fr: "Le port 22 répond, mais pas comme le SSH de l'imprimante. Redémarrez l'imprimante et réessayez.",
                      es: "El puerto 22 responde, pero no como el SSH de la impresora. Reinicia la impresora e inténtalo de nuevo.",
                      pt: "A porta 22 responde, mas não como o SSH da impressora. Reinicie a impressora e tente novamente.",
                      it: "La porta 22 risponde, ma non come l'SSH della stampante. Riavvia la stampante e riprova.",
                      zh: "端口 22 有响应，但不像打印机的 SSH。请重启打印机后重试。", tr: "Port 22 yanıt veriyor ama yazıcının SSH'ı gibi değil. Yazıcıyı yeniden başlat ve tekrar dene.", ru: "Порт 22 отвечает, но не как SSH принтера. Перезапустите принтер и попробуйте снова.", pl: "Port 22 odpowiada, ale nie jak SSH drukarki. Uruchom ponownie drukarkę i spróbuj jeszcze raz.")
        }
        return (title + " (" + r.code + ")", hint, tech)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(lz(en: "Setup", de: "Einrichtung", fr: "Configuration", es: "Configuración", pt: "Configuração", it: "Configurazione", zh: "设置", tr: "Kurulum", ru: "Настройка", pl: "Konfiguracja"))
                .font(.subheadline.bold()).foregroundColor(.gray)
            Text(lz(en: "The app connects to the printer via SSH and installs everything.", de: "Die App verbindet sich per SSH mit dem Drucker und installiert alles.", fr: "L'app se connecte à l'imprimante en SSH et installe tout.", es: "La app se conecta a la impresora por SSH e instala todo.", pt: "O app conecta-se à impressora via SSH e instala tudo.", it: "L'app si connette alla stampante via SSH e installa tutto.", zh: "应用通过 SSH 连接打印机并自动安装。", tr: "Uygulama yazıcıya SSH ile bağlanır ve her şeyi kurar.", ru: "Приложение подключается к принтеру по SSH и всё устанавливает.", pl: "Aplikacja łączy się z drukarką przez SSH i instaluje wszystko."))
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Credentials moved to their own "SSH Access" section above — Auto-
            // Shutdown needs them too, and having them in two places drifted.
            // Same resolution as runSSH() further down — the plain state can be
            // empty while a password is stored, and warning then is just wrong.
            if sshPassword.isEmpty, (SSHCredentialStore.load(for: printerID) ?? "").isEmpty,
               printerType != .snapmakerU1 {
                Label(lz(en: "Enter the SSH password under \"SSH Access\" first.",
                         de: "Bitte zuerst oben unter \"SSH-Zugriff\" das SSH-Passwort eintragen.",
                         fr: "Saisis d'abord le mot de passe SSH sous « Accès SSH ».",
                         es: "Introduce primero la contraseña SSH en «Acceso SSH».",
                         pt: "Insira primeiro a senha SSH em \"Acesso SSH\".",
                         it: "Inserisci prima la password SSH in «Accesso SSH».",
                         zh: "请先在\"SSH 访问\"中输入 SSH 密码。", tr: "Önce \"SSH Erişimi\" altında SSH parolasını gir.", ru: "Сначала введите пароль SSH в разделе \"Доступ по SSH\".", pl: "Najpierw wpisz hasło SSH w sekcji \"Dostęp SSH\"."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if installedOnPrinter == true {
                if let v = bridgeVersion, v.isEmpty || v.compare(expectedBridgeVersion, options: .numeric) == .orderedAscending {
                    // Empty marker = installed before markers existed.
                    Label(v.isEmpty
                          ? lz(en: "An older version is installed — please install it again.", de: "Es ist eine ältere Version installiert — bitte neu aufspielen.", fr: "Une version plus ancienne est installée — merci de la réinstaller.", es: "Hay una versión antigua instalada: vuelve a instalarla.", pt: "Há uma versão antiga instalada — instale novamente.", it: "È installata una versione precedente — reinstallala.", zh: "安装的是旧版本——请重新安装。", tr: "Eski bir sürüm yüklü — lütfen yeniden yükle.", ru: "Установлена старая версия — установите заново.", pl: "Zainstalowana jest starsza wersja — zainstaluj ponownie.")
                          : lz(en: "Version \(v) installed, \(expectedBridgeVersion) is available — please install it again.", de: "Version \(v) installiert, \(expectedBridgeVersion) ist verfügbar — bitte neu aufspielen.", fr: "Version \(v) installée, \(expectedBridgeVersion) est disponible — merci de la réinstaller.", es: "Versión \(v) instalada, \(expectedBridgeVersion) está disponible: vuelve a instalarla.", pt: "Versão \(v) instalada, \(expectedBridgeVersion) está disponível — instale novamente.", it: "Versione \(v) installata, \(expectedBridgeVersion) è disponibile — reinstallala.", zh: "已安装版本 \(v)，可用版本为 \(expectedBridgeVersion)——请重新安装。", tr: "Sürüm \(v) yüklü, \(expectedBridgeVersion) mevcut — lütfen yeniden yükle.", ru: "Установлена версия \(v), доступна \(expectedBridgeVersion) — установите заново.", pl: "Zainstalowana wersja \(v), dostępna \(expectedBridgeVersion) — zainstaluj ponownie."),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(lz(en: "Already set up on this printer.", de: "Auf diesem Drucker bereits eingerichtet.", fr: "Déjà configuré sur cette imprimante.", es: "Ya configurado en esta impresora.", pt: "Já configurado nesta impressora.", it: "Già configurato su questa stampante.", zh: "此打印机上已完成设置。", tr: "Bu yazıcıda zaten kurulu.", ru: "На этом принтере уже настроено.", pl: "Już skonfigurowane na tej drukarce.")
                          + (bridgeVersion.map { " (" + lz(en: "Version", de: "Version", fr: "Version", es: "Versión", pt: "Versão", it: "Versione", zh: "版本", tr: "Sürüm", ru: "Версия", pl: "Wersja") + " \($0))" } ?? ""),
                          systemImage: "checkmark.circle.fill")
                        .font(.footnote).foregroundColor(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if installedOnPrinter == nil && versionCheckFailed {
                Label(lz(en: "Printer not reachable right now — the installed version can't be checked. At home Wi-Fi or VPN on?", de: "Drucker gerade nicht erreichbar — die installierte Version lässt sich nicht prüfen. Im Heim-WLAN bzw. VPN an?", fr: "Imprimante injoignable pour l'instant — impossible de vérifier la version installée. Wi-Fi domestique ou VPN activé ?", es: "La impresora no está accesible ahora — no se puede comprobar la versión instalada. ¿Wi-Fi de casa o VPN activada?", pt: "Impressora inacessível agora — não é possível verificar a versão instalada. Wi-Fi de casa ou VPN ligada?", it: "Stampante non raggiungibile ora — impossibile verificare la versione installata. Wi-Fi di casa o VPN attiva?", zh: "暂时无法连接打印机——无法检查已安装的版本。是否在家庭 Wi-Fi 或已开启 VPN？", tr: "Yazıcıya şu an ulaşılamıyor — kurulu sürüm kontrol edilemiyor. Ev Wi-Fi'ında mısın ya da VPN açık mı?", ru: "Принтер сейчас недоступен — установленную версию проверить нельзя. Домашний Wi-Fi или VPN включён?", pl: "Drukarka jest teraz nieosiągalna — nie można sprawdzić zainstalowanej wersji. Domowe Wi-Fi lub VPN włączony?"),
                      systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            PushInstallButton(running: sshRunning,
                              alreadyInstalled: installedOnPrinter == true) { runSSH(uninstall: false) }

            if let ok = sshSuccess, let msg = sshResultText {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Label(msg, systemImage: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.subheadline.bold())
                            .foregroundColor(ok ? .green : .red)
                            .fixedSize(horizontal: false, vertical: true)   // wraps, never squeezes the ?
                        // The fix for this case, one tap away.
                        if !ok, sshHelp != nil {
                            Spacer(minLength: 0)
                            Button { showSSHHelp = true } label: {
                                Image(systemName: "questionmark.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundColor(.accentColor)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            // Borderless: inside a settings list a plain button
                            // can lose its tap to the row.
                            .buttonStyle(.borderless)
                            .layoutPriority(1)
                            .accessibilityLabel(lz(en: "How to fix it", de: "So behebst du es", fr: "Comment corriger", es: "Cómo solucionarlo", pt: "Como resolver", it: "Come risolvere", zh: "解决方法", tr: "Nasıl düzeltilir", ru: "Как исправить", pl: "Jak to naprawić"))
                        }
                    }
                    .alert(msg, isPresented: $showSSHHelp) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(sshHelp ?? "")
                    }
                    if !ok, let detail = sshErrorDetail {
                        Text(detail).font(.caption2).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)   // copy it for a bug report
                    }
                }
            }

            Divider().padding(.vertical, 2)

            PushRemoveButton(running: sshRunning) { runSSH(uninstall: true) }
        }
        .padding(14)
        .background(Color.gray.opacity(0.06))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.gray.opacity(0.22), lineWidth: 1))
        .cornerRadius(14)
        .task { await checkInstalledOnPrinter() }
        .onAppear {
            if sshPassword.isEmpty, let saved = SSHCredentialStore.load(for: printerID) {
                sshPassword = saved
            } else if sshPassword.isEmpty && printerType == .snapmakerU1 {
                sshPassword = "snapmaker"
            }
            // Auto-fill the SSH username for standard Klipper printers from Moonraker.
            if printerType == .singleNozzle && sshUsername.isEmpty {
                let host = printerHost
                Task {
                    if let u = await SSHInstaller.detectUsername(host: host) {
                        await MainActor.run { if sshUsername.isEmpty { sshUsername = u } }
                    }
                }
            }
        }
        // Single-nozzle printers have individual passwords — never prefill.
        // (Without this, switching the type from U1 to single-nozzle while the
        // sheet is open would leave the "snapmaker" prefill in place.)
        .onChange(of: printerType) { _, newType in
            if newType == .snapmakerU1 {
                if sshPassword.isEmpty { sshPassword = "snapmaker" }
            } else if sshPassword == "snapmaker" {
                sshPassword = ""
            }
        }
    }
}

// Self-contained install button: owns its own confirmation state + dialog so
// nothing can get crossed with other dialogs in the surrounding Form.
struct PushInstallButton: View {
    let running: Bool
    var alreadyInstalled: Bool = false
    let action: () -> Void
    @State private var confirm = false

    var body: some View {
        Button { confirm = true } label: {
            HStack(spacing: 6) {
                if running { ProgressView().tint(.white) }
                Text(running ? lz(en: "Working…", de: "Wird ausgeführt…", fr: "En cours…", es: "En curso…", pt: "Em andamento…", it: "In corso…", zh: "处理中…", tr: "Çalışıyor…", ru: "Выполняется…", pl: "Pracuję…")
                             : alreadyInstalled
                               ? lz(en: "Reinstall", de: "Neu aufspielen", fr: "Réinstaller", es: "Reinstalar", pt: "Reinstalar", it: "Reinstalla", zh: "重新安装", tr: "Yeniden yükle", ru: "Переустановить", pl: "Zainstaluj ponownie")
                               : lz(en: "Set up now", de: "Jetzt einrichten", fr: "Configurer", es: "Configurar", pt: "Configurar", it: "Configura", zh: "立即设置", tr: "Şimdi kur", ru: "Настроить сейчас", pl: "Skonfiguruj teraz"))
            }
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(Color.gray).foregroundColor(.white).cornerRadius(12)
        }
        // Inside a Form/List row a tap would otherwise trigger EVERY button in
        // the row — borderless makes each button handle only its own taps.
        .buttonStyle(.borderless)
        .disabled(running)
        .confirmationDialog(lz(en: "Set up push on the printer?", de: "Push auf dem Drucker einrichten?", fr: "Configurer le push sur l'imprimante ?", es: "¿Configurar push en la impresora?", pt: "Configurar push na impressora?", it: "Configurare il push sulla stampante?", zh: "在打印机上设置推送？", tr: "Yazıcıda bildirim kurulsun mu?", ru: "Настроить push на принтере?", pl: "Skonfigurować push na drukarce?"),
                            isPresented: $confirm, titleVisibility: .visible) {
            Button(lz(en: "Set up now", de: "Jetzt einrichten", fr: "Configurer", es: "Configurar", pt: "Configurar", it: "Configura", zh: "立即设置", tr: "Şimdi kur", ru: "Настроить сейчас", pl: "Skonfiguruj teraz")) { action() }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        }
    }
}

// Self-contained remove button, same isolation as PushInstallButton.
struct PushRemoveButton: View {
    let running: Bool
    let action: () -> Void
    @State private var confirm = false

    var body: some View {
        Button(role: .destructive) { confirm = true } label: {
            Label(lz(en: "Remove from printer", de: "Vom Drucker entfernen", fr: "Retirer de l'imprimante", es: "Quitar de la impresora", pt: "Remover da impressora", it: "Rimuovi dalla stampante", zh: "从打印机移除", tr: "Yazıcıdan kaldır", ru: "Удалить с принтера", pl: "Usuń z drukarki"), systemImage: "trash")
                .font(.caption)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderless)   // see PushInstallButton
        .disabled(running)
        .confirmationDialog(lz(en: "Really remove push from the printer?", de: "Push wirklich vom Drucker entfernen?", fr: "Vraiment retirer le push de l'imprimante ?", es: "¿Quitar realmente el push de la impresora?", pt: "Remover mesmo o push da impressora?", it: "Rimuovere davvero il push dalla stampante?", zh: "确定从打印机移除推送？", tr: "Bildirim yazıcıdan gerçekten kaldırılsın mı?", ru: "Действительно удалить push с принтера?", pl: "Na pewno usunąć push z drukarki?"),
                            isPresented: $confirm, titleVisibility: .visible) {
            Button(lz(en: "Remove", de: "Entfernen", fr: "Supprimer", es: "Eliminar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"), role: .destructive) { action() }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        }
    }
}

// MARK: - Uninstall Guide View
struct UninstallGuideView: View {
    let printerIP: String
    let printerType: PrinterConfig.PrinterType
    @Environment(\.dismiss) private var dismiss

    private let scriptPath = "/home/lava/printer_data/paxxmaker_bridge.py"

    private var printerHost: String {
        printerIP
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .components(separatedBy: ":").first?
            .trimmingCharacters(in: .whitespaces) ?? printerIP
    }

    private var sshUser: String {
        switch printerType {
        case .snapmakerU1:  return "root"
        case .singleNozzle: return "pi"
        }
    }

    private var sshConnectCommand: String { "ssh \(sshUser)@\(printerHost)" }

    private var removeCommands: String {
        """
        pkill -f paxxmaker_bridge.py 2>/dev/null || true
        systemctl disable --now paxxmaker-bridge 2>/dev/null || true
        rm -f /etc/systemd/system/paxxmaker-bridge.service 2>/dev/null || true
        systemctl daemon-reload 2>/dev/null || true
        rm -f /etc/init.d/S99paxxmaker 2>/dev/null || true
        rm -f /oem/apps/octoeverywhere/venv/lib/python3*/site-packages/sitecustomize.py 2>/dev/null || true
        crontab -l 2>/dev/null | grep -v paxxmaker_bridge | crontab - 2>/dev/null || true
        sed -i '/paxxmaker_bridge/d' /etc/rc.local 2>/dev/null || true
        rm -f \(scriptPath) 2>/dev/null || true
        rm -f /home/lava/printer_data/config/extended/moonraker/paxxmaker.cfg 2>/dev/null || true
        rm -f /home/lava/printer_data/paxxmaker_start.sh 2>/dev/null || true
        rm -f /home/lava/printer_data/config/paxxmaker.cfg 2>/dev/null || true
        sed -i '/paxxmaker\\.cfg/d' /home/lava/printer_data/config/printer.cfg 2>/dev/null || true
        rm -f /home/lava/klipper/klippy/extras/paxxmaker_autostart.py 2>/dev/null || true
        rm -f /oem/.debug 2>/dev/null || true
        rm -f /tmp/paxxmaker.log /tmp/paxxmaker_bridge.log /tmp/paxxmaker_bridge.lock 2>/dev/null || true
        reboot
        """
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(lz(en: "Step 1 — Connect via SSH", de: "Schritt 1 — SSH verbinden", fr: "Étape 1 — Connexion SSH", es: "Paso 1 — Conectar por SSH", pt: "Passo 1 — Conectar via SSH", it: "Passo 1 — Connettersi via SSH", zh: "第 1 步 — 通过 SSH 连接", tr: "Adım 1 — SSH ile bağlan", ru: "Шаг 1 — подключитесь по SSH", pl: "Krok 1 — połącz przez SSH"),
                              systemImage: "terminal")
                            .font(.headline)
                        HStack {
                            Text(sshConnectCommand)
                                .font(.system(.callout, design: .monospaced))
                                .foregroundColor(.green)
                                .padding(10)
                                .background(Color.black)
                                .cornerRadius(8)
                            Button { UIPasteboard.general.string = sshConnectCommand } label: {
                                Image(systemName: "doc.on.doc").foregroundColor(.purple)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label(lz(en: "Step 2 — Run these commands", de: "Schritt 2 — Diese Befehle ausführen", fr: "Étape 2 — Exécuter ces commandes", es: "Paso 2 — Ejecutar estos comandos", pt: "Passo 2 — Execute estes comandos", it: "Passo 2 — Esegui questi comandi", zh: "第 2 步 — 执行以下命令", tr: "Adım 2 — Bu komutları çalıştır", ru: "Шаг 2 — выполните эти команды", pl: "Krok 2 — wykonaj te polecenia"),
                              systemImage: "trash")
                            .font(.headline)
                        HStack(alignment: .top) {
                            Text(removeCommands)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.green)
                                .padding(10)
                                .background(Color.black)
                                .cornerRadius(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { UIPasteboard.general.string = removeCommands } label: {
                                Image(systemName: "doc.on.doc").foregroundColor(.purple)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(lz(en: "Uninstall Push Script", de: "Push-Script deinstallieren", fr: "Désinstaller le script push", es: "Desinstalar script push", pt: "Desinstalar Script de Push", it: "Disinstalla Script Push", zh: "卸载推送脚本", tr: "Bildirim betiğini kaldır", ru: "Удалить push-скрипт", pl: "Odinstaluj skrypt push"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
        }
    }
}
