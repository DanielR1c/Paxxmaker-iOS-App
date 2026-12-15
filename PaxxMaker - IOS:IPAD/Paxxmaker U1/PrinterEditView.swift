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

// MARK: - Printer Edit View
struct PrinterEditView: View {
    @State var config: PrinterConfig
    /// Opened from the "Update now" button: jump straight to Server Push
    /// instead of leaving the user to scroll past every other section.
    var scrollToPush: Bool = false
    var onSave: (PrinterConfig) -> Void
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) var dismiss
    @State private var showOctoGuide = false
    @State private var showLocalGuide = false
    @State private var showResetLayoutConfirm = false
    var service: PrinterService? = nil
    @State private var pushStatusMsg: String? = nil
    @State private var pushStatusIsError = false
    @State private var pushIsWorking = false
    @State private var showPushInfo = false
    @State private var showLocalSwitchConfirm = false
    // Shared with PushAutoSetupView (via @Binding) so switching to Local reuses
    // the exact same SSH credentials as that card's own "Remove from printer"
    // button, instead of an independent lookup that could drift out of sync.
    @State private var sshUsername = ""
    @State private var sshPassword = ""

    // Derived SSH connection details for the printer (used when switching to Local)
    private var pushHost: String {
        config.ip
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .components(separatedBy: ":").first?
            .trimmingCharacters(in: .whitespaces) ?? config.ip
    }
    // Standard Klipper hosts have a per-install username detected during setup
    // (e.g. "Ender3S1", not always "pi") — use the saved one if we have it.
    private var pushUser: String {
        if config.type == .snapmakerU1 { return "root" }
        return SSHUsernameStore.load(for: config.name) ?? "pi"
    }
    private var pushDefaultPassword: String { config.type == .snapmakerU1 ? "snapmaker" : "" }

    // Switch to Local push. Always unregisters this device (which triggers the
    // bridge's self-shutdown on its next event), and optionally removes the
    // script from the printer right away over SSH.
    private func switchToLocal(removeViaSSH: Bool) {
        let secret = config.cloudflareNotifySecret
        let pid = config.name
        if !secret.isEmpty, let token = CloudflarePushService.shared.storedDeviceToken {
            Task { await CloudflarePushService.shared.unregisterDeviceToken(
                workerURL: CloudflarePushService.workerURL, printerID: pid, secret: secret, deviceToken: token) }
        }
        config.pushMode = .off
        pushStatusMsg = nil
        guard removeViaSSH, !secret.isEmpty else { return }
        // Reuse the SAME credentials as this printer's own "Remove from
        // printer" button (hoisted @State, shared via @Binding with
        // PushAutoSetupView) — falls back to Keychain/UserDefaults only if
        // that card was somehow never shown this session.
        let host = pushHost
        let user = sshUsername.isEmpty ? pushUser : sshUsername
        let storedPW = sshPassword.isEmpty ? SSHCredentialStore.load(for: pid) : sshPassword
        // No known password (e.g. push was set up before this device stored
        // credentials) — an SSH attempt would fail with a scary red error for
        // no useful reason. Just say calmly what already happens automatically.
        guard let pw = storedPW ?? (pushDefaultPassword.isEmpty ? nil : pushDefaultPassword) else {
            pushStatusIsError = false
            pushStatusMsg = lz(en: "No saved SSH password — the script will remove itself automatically on the next print.", de: "Kein gespeichertes SSH-Passwort — das Script entfernt sich beim nächsten Druck automatisch selbst.", fr: "Aucun mot de passe SSH enregistré — le script se supprime automatiquement à la prochaine impression.", es: "Sin contraseña SSH guardada — el script se eliminará automáticamente en la próxima impresión.", pt: "Nenhuma senha SSH salva — o script se remove automaticamente na próxima impressão.", it: "Nessuna password SSH salvata — lo script si rimuoverà automaticamente alla prossima stampa.", zh: "没有已保存的 SSH 密码——脚本将在下次打印时自动移除自己。", tr: "Kayıtlı SSH parolası yok — betik bir sonraki baskıda kendini otomatik olarak kaldıracak.", ru: "Сохранённого пароля SSH нет — скрипт удалит себя сам при следующей печати.", pl: "Brak zapisanego hasła SSH — skrypt usunie się sam przy następnym druku.")
            return
        }
        pushIsWorking = true
        pushStatusIsError = false
        pushStatusMsg = lz(en: "Removing from printer…", de: "Entferne vom Drucker…", fr: "Suppression de l'imprimante…", es: "Eliminando de la impresora…", pt: "Removendo da impressora…", it: "Rimozione dalla stampante…", zh: "正在从打印机移除…", tr: "Yazıcıdan kaldırılıyor…", ru: "Удаление с принтера…", pl: "Usuwanie z drukarki…")
        Task {
            do {
                _ = try await SSHInstaller.uninstall(host: host, user: user, password: pw,
                                                     workerURL: CloudflarePushService.workerURL, secret: secret,
                                                     useSudo: config.type == .singleNozzle)
                await MainActor.run {
                    pushIsWorking = false; pushStatusIsError = false
                    pushStatusMsg = lz(en: "Removed from printer ✓", de: "Vom Drucker entfernt ✓", fr: "Retiré de l'imprimante ✓", es: "Eliminado de la impresora ✓", pt: "Removido da impressora ✓", it: "Rimosso dalla stampante ✓", zh: "已从打印机移除 ✓", tr: "Yazıcıdan kaldırıldı ✓", ru: "Удалено с принтера ✓", pl: "Usunięto z drukarki ✓")
                    SSHCredentialStore.delete(for: pid)
                    SSHUsernameStore.delete(for: pid)
                }
            } catch {
                await MainActor.run {
                    pushIsWorking = false; pushStatusIsError = true
                    pushStatusMsg = lz(en: "Couldn't remove via SSH — the script stops itself on the next print.", de: "Konnte nicht per SSH entfernt werden — das Script stoppt sich beim nächsten Druck selbst.", fr: "Impossible de retirer via SSH — le script s'arrête au prochain impression.", es: "No se pudo eliminar por SSH — el script se detiene en la próxima impresión.", pt: "Não foi possível remover via SSH — o script para sozinho na próxima impressão.", it: "Impossibile rimuovere via SSH — lo script si ferma alla prossima stampa.", zh: "无法通过 SSH 移除——脚本会在下次打印时自行停止。", tr: "SSH ile kaldırılamadı — betik bir sonraki baskıda kendini durdurur.", ru: "Не удалось удалить через SSH — скрипт остановится сам при следующей печати.", pl: "Nie udało się usunąć przez SSH — skrypt zatrzyma się sam przy następnym druku.")
                }
            }
        }
    }

    @State private var showSmartPlugGuide = false
    @State private var showAutoShutdown = false
    @AppStorage(CloudflarePushService.timeSensitiveKey) private var timeSensitiveAlerts = false
    @State private var showTimeSensitiveHelp = false
    /// iOS can switch time-sensitive off for the app (Settings → Notifications).
    @State private var timeSensitiveBlocked = false
    @State private var showEnergySetup = false


    /// Kept as its own property so it can be rendered in two places: at the
    /// TOP when arriving from "Update now", in its normal position otherwise.
    /// Scrolling to it was unreliable — Form creates rows only once they
    /// become visible, so the jump target did not exist yet.
    @ViewBuilder private var pushNotificationsSection: some View {
                // MARK: Push Notifications Section
                Section(header: HStack {
                    Text(lz(en: "Push Notifications", de: "Push-Benachrichtigungen", fr: "Notifications push", es: "Notificaciones push", pt: "Notificações Push", it: "Notifiche Push", zh: "推送通知", tr: "Anlık Bildirimler", ru: "Push-уведомления", pl: "Powiadomienia push"))
                    Spacer()
                    Button { showPushInfo = true } label: {
                        Image(systemName: "questionmark.circle")
                            .foregroundColor(.secondary)
                            .font(.footnote)
                    }
                    .buttonStyle(.plain)
                }) {
                    // Server mode row
                    Button {
                        config.pushMode = .cloudflare
                        if config.cloudflareNotifySecret.isEmpty {
                            config.cloudflareNotifySecret = CloudflarePushService.generateSecret()
                        }
                        pushStatusMsg = nil
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "cloud.fill")
                                .foregroundColor(.gray)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(lz(en: "Server Push", de: "Server-Push", fr: "Push serveur", es: "Push servidor", pt: "Push do Servidor", it: "Push dal Server", zh: "服务器推送", tr: "Sunucu Bildirimi", ru: "Серверные push", pl: "Push z serwera"))
                                        .foregroundColor(.primary)
                                        .font(.body)
                                }
                                Text(lz(en: "Works even when the app is closed", de: "Funktioniert auch wenn App geschlossen ist", fr: "Fonctionne même si l'app est fermée", es: "Funciona aunque la app esté cerrada", pt: "Funciona mesmo com o app fechado", it: "Funziona anche ad app chiusa", zh: "即使应用关闭也能运行", tr: "Uygulama kapalıyken de çalışır", ru: "Работает даже при закрытом приложении", pl: "Działa nawet przy zamkniętej aplikacji"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if config.pushMode == .cloudflare {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.gray)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    // Inline auto-setup card (only when server push is selected)
                    if config.pushMode == .cloudflare {
                        PushAutoSetupView(
                            printerID: config.name,
                            secret: config.cloudflareNotifySecret,
                            printerIP: config.ip,
                            printerType: config.type,
                            sshUsername: $sshUsername,
                            sshPassword: $sshPassword,
                            onSecretAdopted: { adopted in config.cloudflareNotifySecret = adopted }
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(Color.clear)
                    }

                    // Local mode row
                    Button {
                        if config.pushMode == .cloudflare && !config.cloudflareNotifySecret.isEmpty {
                            showLocalSwitchConfirm = true   // ask about removing the printer script
                        } else {
                            config.pushMode = .off
                            pushStatusMsg = nil
                        }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "iphone")
                                .foregroundColor(.blue)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lz(en: "Local (App Pull)", de: "Lokal (App Pull)", fr: "Local (App Pull)", es: "Local (App Pull)", pt: "Local (App Pull)", it: "Locale (App Pull)", zh: "本地（应用拉取）", tr: "Yerel (Uygulama Çekme)", ru: "Локально (опрос приложением)", pl: "Lokalnie (pobieranie przez aplikację)"))
                                    .foregroundColor(.primary)
                                    .font(.body)
                                Text(lz(en: "Works only when the app is active in foreground or background (100% Local)", de: "Funktioniert nur wenn App im Vordergrund oder Hintergrund aktiv ist (100% Lokal)", fr: "Fonctionne uniquement si l'app est active en premier plan ou arrière-plan (100% Local)", es: "Funciona solo cuando la app está activa en primer o segundo plano (100% Local)", pt: "Funciona apenas quando o app está ativo em primeiro ou segundo plano (100% Local)", it: "Funziona solo quando l'app è attiva in primo piano o in background (100% Locale)", zh: "仅当应用在前台或后台活跃时有效（100% 本地）", tr: "Yalnızca uygulama ön planda veya arka planda etkinken çalışır (%100 yerel)", ru: "Работает, только когда приложение активно на переднем плане или в фоне (100% локально)", pl: "Działa tylko, gdy aplikacja jest aktywna na pierwszym planie lub w tle (100% lokalnie)"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if config.pushMode == .off {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    // Time-sensitive: only for events that need a person.
                    // Per device, valid for both modes.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 14) {
                            Image(systemName: "exclamationmark.bubble.fill")
                                .foregroundColor(.orange)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(lz(en: "Urgent alerts", de: "Dringende Mitteilungen", fr: "Alertes urgentes", es: "Avisos urgentes", pt: "Alertas urgentes", it: "Avvisi urgenti", zh: "紧急通知", tr: "Acil bildirimler", ru: "Срочные уведомления", pl: "Pilne powiadomienia"))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Button { showTimeSensitiveHelp = true } label: {
                                        Image(systemName: "questionmark.circle")
                                            .foregroundColor(.orange)
                                            .frame(width: 30, height: 30)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                }
                                Text(lz(en: "Only when action is needed — also through Focus", de: "Nur wenn ein Eingriff nötig ist — auch durch Fokus", fr: "Seulement si une intervention est nécessaire — même en Concentration", es: "Solo si hace falta intervenir — también con Concentración", pt: "Só quando é preciso intervir — também no Foco", it: "Solo se serve un intervento — anche con Full immersion", zh: "仅在需要处理时——也可穿透专注模式", tr: "Yalnızca müdahale gerektiğinde — Odak modunda da", ru: "Только когда нужно вмешаться — даже в режиме фокусирования", pl: "Tylko gdy potrzebna interwencja — także w trybie skupienia"))
                                    .font(.caption).foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .layoutPriority(1)
                            Spacer(minLength: 8)
                            Toggle("", isOn: $timeSensitiveAlerts).labelsHidden()
                        }
                        if timeSensitiveAlerts && timeSensitiveBlocked {
                            Text(lz(en: "Switched off in the iPhone settings: Settings → Notifications → PaxxMaker → Time-Sensitive Notifications.",
                                    de: "In den iPhone-Einstellungen ausgeschaltet: Einstellungen → Mitteilungen → PaxxMaker → Dringende Mitteilungen.",
                                    fr: "Désactivé dans les réglages de l'iPhone : Réglages → Notifications → PaxxMaker → Notifications urgentes.",
                                    es: "Desactivado en los ajustes del iPhone: Ajustes → Notificaciones → PaxxMaker → Notificaciones urgentes.",
                                    pt: "Desativado nos ajustes do iPhone: Ajustes → Notificações → PaxxMaker → Notificações urgentes.",
                                    it: "Disattivato nelle impostazioni dell'iPhone: Impostazioni → Notifiche → PaxxMaker → Notifiche urgenti.",
                                    zh: "已在 iPhone 设置中关闭：设置 → 通知 → PaxxMaker → 时效性通知。", tr: "iPhone ayarlarında kapalı: Ayarlar → Bildirimler → PaxxMaker → Zamana Duyarlı Bildirimler.", ru: "Выключено в настройках iPhone: Настройки → Уведомления → PaxxMaker → Срочные уведомления.", pl: "Wyłączone w ustawieniach iPhone'a: Ustawienia → Powiadomienia → PaxxMaker → Pilne powiadomienia."))
                                .font(.caption)
                                .foregroundColor(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .onChange(of: timeSensitiveAlerts) { _, _ in
                        CloudflarePushService.shared.refreshRegistrations()
                    }
                    .task {
                        let s = await UNUserNotificationCenter.current().notificationSettings()
                        timeSensitiveBlocked = s.timeSensitiveSetting == .disabled
                    }
                    .alert(lz(en: "Urgent alerts", de: "Dringende Mitteilungen", fr: "Alertes urgentes", es: "Avisos urgentes", pt: "Alertas urgentes", it: "Avvisi urgenti", zh: "紧急通知", tr: "Acil bildirimler", ru: "Срочные уведомления", pl: "Pilne powiadomienia"),
                           isPresented: $showTimeSensitiveHelp) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(lz(en: "Only when the printer needs you: a head ran empty and there is no replacement, tangled filament, a feed problem, spaghetti or a print error. These alerts get through Focus modes (e.g. Sleep). They do not get through the silent switch, and they use the normal notification sound.\n\nEverything else – done, paused, a head refilled by the printer – stays a normal notification.\n\nApplies to this device only.",
                                de: "Nur wenn der Drucker dich braucht: Kopf leer und kein Ersatz, Filament verheddert, Zuführproblem, Spaghetti oder Druckfehler. Diese Mitteilungen kommen auch durch Fokus-Modi (z. B. Schlafen). Den Stumm-Schalter umgehen sie nicht, und sie nutzen den normalen Mitteilungston.\n\nAlles andere – fertig, pausiert, Kopf vom Drucker nachgeladen – bleibt eine normale Mitteilung.\n\nGilt nur für dieses Gerät.",
                                fr: "Seulement quand l'imprimante a besoin de vous : tête vide sans remplacement, filament emmêlé, problème d'alimentation, spaghetti ou erreur d'impression. Ces notifications passent les modes Concentration (p. ex. Sommeil). Elles ne passent pas le mode silencieux et utilisent le son de notification habituel.\n\nTout le reste – terminé, en pause, tête réapprovisionnée par l'imprimante – reste une notification normale.\n\nS'applique uniquement à cet appareil.",
                                es: "Solo cuando la impresora te necesita: cabezal vacío sin repuesto, filamento enredado, problema de alimentación, espaguetis o error de impresión. Estos avisos atraviesan los modos de concentración (p. ej. Dormir). No atraviesan el modo silencio y usan el sonido normal de notificación.\n\nTodo lo demás – terminado, en pausa, cabezal repuesto por la impresora – sigue siendo una notificación normal.\n\nSolo para este dispositivo.",
                                pt: "Só quando a impressora precisa de você: cabeça vazia sem substituta, filamento embaraçado, problema de alimentação, espaguete ou erro de impressão. Esses alertas passam pelos modos de Foco (ex.: Sono). Não passam pelo modo silencioso e usam o som normal de notificação.\n\nTodo o resto – concluído, pausado, cabeça reabastecida pela impressora – continua sendo uma notificação normal.\n\nVale só para este dispositivo.",
                                it: "Solo quando la stampante ha bisogno di te: testina vuota senza sostituta, filamento aggrovigliato, problema di alimentazione, spaghetti o errore di stampa. Questi avvisi superano le modalità Full immersion (es. Sonno). Non superano la modalità silenziosa e usano il suono di notifica normale.\n\nTutto il resto – completata, in pausa, testina rifornita dalla stampante – resta una notifica normale.\n\nVale solo per questo dispositivo.",
                                zh: "仅在打印机需要你处理时：喷头耗材用尽且无替代、耗材缠绕、送料问题、炒面或打印错误。这些通知可穿透专注模式（如睡眠），但不会穿透静音开关，并使用默认通知声音。\n\n其他情况（完成、暂停、打印机自动补料）仍为普通通知。\n\n仅对本设备有效。", tr: "Yalnızca yazıcının sana ihtiyacı olduğunda: bir kafa boşaldı ve yedeği yok, filament dolaştı, besleme sorunu, spagetti veya baskı hatası. Bu bildirimler Odak modlarından (örn. Uyku) geçer. Sessiz anahtarını aşmazlar ve normal bildirim sesini kullanırlar.\n\nGeri kalan her şey – bitti, duraklatıldı, yazıcının doldurduğu bir kafa – normal bildirim olarak kalır.\n\nYalnızca bu cihaz için geçerlidir.", ru: "Только когда принтеру нужны вы: головка опустела и замены нет, филамент запутался, проблема подачи, «спагетти» или ошибка печати. Эти уведомления проходят через режимы фокусирования (напр. «Сон»). Бесшумный режим они не обходят и используют обычный звук уведомлений.\n\nВсё остальное – готово, пауза, головка дозаправлена принтером – остаётся обычным уведомлением.\n\nДействует только на этом устройстве.", pl: "Tylko gdy drukarka Cię potrzebuje: głowica się opróżniła i nie ma zamiennika, splątany filament, problem z podawaniem, spaghetti lub błąd druku. Te powiadomienia przechodzą przez tryby skupienia (np. Sen). Nie omijają przełącznika wyciszenia i używają zwykłego dźwięku powiadomień.\n\nWszystko inne – gotowe, wstrzymane, głowica uzupełniona przez drukarkę – pozostaje zwykłym powiadomieniem.\n\nDotyczy tylko tego urządzenia."))
                    }

                    if let msg = pushStatusMsg {
                        HStack(spacing: 8) {
                            if pushIsWorking { ProgressView().scaleEffect(0.8) }
                            Text(msg)
                                .font(.caption)
                                .foregroundColor(pushStatusIsError ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
    }

    // Normalise fields, persist, register push, then close the sheet.
    private func performSave() {
        // The SSH password now has its own section, so it must be stored here
        // rather than only when the push card happens to be open.
        let pid = config.name
        if sshPassword.isEmpty { SSHCredentialStore.delete(for: pid) }
        else { SSHCredentialStore.save(sshPassword, for: pid) }
        var updated = config
        updated.ip = config.ip.hasPrefix("http") ? config.ip : "http://\(config.ip)"
        if !updated.octoEverywhereURL.isEmpty && !updated.octoEverywhereURL.hasPrefix("http") {
            updated.octoEverywhereURL = "https://\(updated.octoEverywhereURL)"
        }
        // Auto-generate secret when push is enabled
        if updated.pushMode == .cloudflare && updated.cloudflareNotifySecret.isEmpty {
            updated.cloudflareNotifySecret = CloudflarePushService.generateSecret()
        }
        onSave(updated)
        // Register device token in background
        if updated.pushMode == .cloudflare,
           !updated.cloudflareNotifySecret.isEmpty,
           let token = CloudflarePushService.shared.storedDeviceToken {
            let secret = updated.cloudflareNotifySecret
            let pid = updated.name
            Task {
                try? await CloudflarePushService.shared.registerDeviceToken(
                    workerURL: CloudflarePushService.workerURL,
                    printerID: pid,
                    deviceToken: token,
                    secret: secret
                )
            }
        }
        onDismiss?()
        dismiss()
    }


    // MARK: Connection rows (one per mode — no more cramped toggle in between)
    private func connectionRow(mode: PrinterConfig.ConnectionMode, icon: String, tint: Color, title: String,
                               subtitle: String, help: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button { config.connectionMode = mode } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon).foregroundColor(tint).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundColor(.primary)
                        Text(subtitle).font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if config.connectionMode == mode {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(tint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: help) {
                Image(systemName: "questionmark.circle").foregroundColor(tint)
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
    }

    // MARK: Setup overview — what is set up, at a glance; each row opens its page
    @State private var bridgeOnPrinter: String? = nil      // nil: unknown, "": not installed

    private enum Light { case ok, warn, off }
    private func lightColor(_ l: Light) -> Color { l == .ok ? .green : (l == .warn ? .orange : Color.secondary.opacity(0.5)) }

    private func overviewRow(icon: String, tint: Color, title: String, lines: [(Light, String)]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundColor(tint).frame(width: 28).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundColor(.primary)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    HStack(spacing: 6) {
                        Circle().fill(lightColor(l.0)).frame(width: 7, height: 7)
                        Text(l.1).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var connectionLines: [(Light, String)] {
        var out: [(Light, String)] = []
        if config.connectionMode == .octoEverywhere {
            out.append((config.octoEverywhereURL.isEmpty ? .warn : .ok,
                        config.octoEverywhereURL.isEmpty
                        ? lz(en: "OctoEverywhere — link missing", de: "OctoEverywhere — Link fehlt", fr: "OctoEverywhere — lien manquant", es: "OctoEverywhere — falta el enlace", pt: "OctoEverywhere — link ausente", it: "OctoEverywhere — link mancante", zh: "OctoEverywhere — 缺少链接", tr: "OctoEverywhere — bağlantı eksik", ru: "OctoEverywhere — нет ссылки", pl: "OctoEverywhere — brak linku")
                        : "OctoEverywhere"))
        } else {
            out.append((.ok, lz(en: "Local network", de: "Lokales Netzwerk", fr: "Réseau local", es: "Red local", pt: "Rede local", it: "Rete locale", zh: "本地网络", tr: "Yerel ağ", ru: "Локальная сеть", pl: "Sieć lokalna")))
        }
        let hasSSH = !sshPassword.isEmpty
        out.append((hasSSH ? .ok : .off, hasSSH
                    ? lz(en: "SSH password saved", de: "SSH-Passwort hinterlegt", fr: "Mot de passe SSH enregistré", es: "Contraseña SSH guardada", pt: "Senha SSH salva", it: "Password SSH salvata", zh: "已保存 SSH 密码", tr: "SSH parolası kayıtlı", ru: "Пароль SSH сохранён", pl: "Hasło SSH zapisane")
                    : lz(en: "No SSH password", de: "Kein SSH-Passwort", fr: "Pas de mot de passe SSH", es: "Sin contraseña SSH", pt: "Sem senha SSH", it: "Nessuna password SSH", zh: "没有 SSH 密码", tr: "SSH parolası yok", ru: "Нет пароля SSH", pl: "Brak hasła SSH")))
        return out
    }

    private var notificationLines: [(Light, String)] {
        var out: [(Light, String)] = []
        if config.pushMode == .cloudflare {
            let v = bridgeOnPrinter
            let state: (Light, String)
            if v == nil {
                state = (.ok, lz(en: "Server Push", de: "Server-Push", fr: "Push serveur", es: "Push servidor", pt: "Push do Servidor", it: "Push dal Server", zh: "服务器推送", tr: "Sunucu Bildirimi", ru: "Серверные push", pl: "Push z serwera"))
            } else if v!.isEmpty {
                state = (.warn, lz(en: "Server Push — script not on the printer", de: "Server-Push — Skript nicht auf dem Drucker", fr: "Push serveur — script absent de l'imprimante", es: "Push servidor — el script no está en la impresora", pt: "Push do Servidor — script ausente na impressora", it: "Push dal Server — script assente sulla stampante", zh: "服务器推送 — 打印机上没有脚本", tr: "Sunucu Bildirimi — betik yazıcıda yok", ru: "Серверные push — скрипта нет на принтере", pl: "Push z serwera — brak skryptu na drukarce"))
            } else if v!.compare(paxxmakerExpectedBridgeVersion, options: .numeric) == .orderedAscending {
                state = (.warn, lz(en: "Server Push — script \(v!), update to \(paxxmakerExpectedBridgeVersion)", de: "Server-Push — Skript \(v!), Update auf \(paxxmakerExpectedBridgeVersion)", fr: "Push serveur — script \(v!), mettre à jour en \(paxxmakerExpectedBridgeVersion)", es: "Push servidor — script \(v!), actualizar a \(paxxmakerExpectedBridgeVersion)", pt: "Push do Servidor — script \(v!), atualizar para \(paxxmakerExpectedBridgeVersion)", it: "Push dal Server — script \(v!), aggiorna a \(paxxmakerExpectedBridgeVersion)", zh: "服务器推送 — 脚本 \(v!)，请更新到 \(paxxmakerExpectedBridgeVersion)", tr: "Sunucu Bildirimi — betik \(v!), \(paxxmakerExpectedBridgeVersion) sürümüne güncelle", ru: "Серверные push — скрипт \(v!), обновите до \(paxxmakerExpectedBridgeVersion)", pl: "Push z serwera — skrypt \(v!), zaktualizuj do \(paxxmakerExpectedBridgeVersion)"))
            } else {
                state = (.ok, lz(en: "Server Push — script \(v!)", de: "Server-Push — Skript \(v!)", fr: "Push serveur — script \(v!)", es: "Push servidor — script \(v!)", pt: "Push do Servidor — script \(v!)", it: "Push dal Server — script \(v!)", zh: "服务器推送 — 脚本 \(v!)", tr: "Sunucu Bildirimi — betik \(v!)", ru: "Серверные push — скрипт \(v!)", pl: "Push z serwera — skrypt \(v!)"))
            }
            out.append(state)
        } else {
            out.append((.ok, lz(en: "Local (App Pull)", de: "Lokal (App Pull)", fr: "Local (App Pull)", es: "Local (App Pull)", pt: "Local (App Pull)", it: "Locale (App Pull)", zh: "本地（应用拉取）", tr: "Yerel (Uygulama Çekme)", ru: "Локально (опрос приложением)", pl: "Lokalnie (pobieranie przez aplikację)")))
        }
        out.append((timeSensitiveAlerts ? .ok : .off, timeSensitiveAlerts
                    ? lz(en: "Urgent alerts on", de: "Dringende Mitteilungen an", fr: "Alertes urgentes activées", es: "Avisos urgentes activados", pt: "Alertas urgentes ativados", it: "Avvisi urgenti attivi", zh: "紧急通知已开启", tr: "Acil bildirimler açık", ru: "Срочные уведомления включены", pl: "Pilne powiadomienia włączone")
                    : lz(en: "Urgent alerts off", de: "Dringende Mitteilungen aus", fr: "Alertes urgentes désactivées", es: "Avisos urgentes desactivados", pt: "Alertas urgentes desativados", it: "Avvisi urgenti disattivati", zh: "紧急通知已关闭", tr: "Acil bildirimler kapalı", ru: "Срочные уведомления выключены", pl: "Pilne powiadomienia wyłączone")))
        return out
    }

    private var powerLines: [(Light, String)] {
        guard !config.smartPlugIP.isEmpty else {
            return [(.off, lz(en: "No smart plug set up", de: "Keine Smart-Steckdose eingerichtet", fr: "Aucune prise connectée configurée", es: "Ningún enchufe inteligente configurado", pt: "Nenhuma tomada inteligente configurada", it: "Nessuna presa smart configurata", zh: "未设置智能插座", tr: "Akıllı priz kurulmadı", ru: "Умная розетка не настроена", pl: "Brak skonfigurowanego gniazdka"))]
        }
        let plug = config.smartPlugType == .tuya ? "Tuya / SmartLife" : "Shelly"
        return [
            (.ok, plug),
            (config.autoShutdownEnabled ? .ok : .off, config.autoShutdownEnabled
             ? lz(en: "Auto Shutdown on", de: "Auto-Shutdown an", fr: "Arrêt automatique activé", es: "Apagado automático activado", pt: "Desligamento automático ativado", it: "Spegnimento automatico attivo", zh: "自动关机已开启", tr: "Otomatik Kapatma açık", ru: "Автовыключение включено", pl: "Automatyczne wyłączanie włączone")
             : lz(en: "Auto Shutdown off", de: "Auto-Shutdown aus", fr: "Arrêt automatique désactivé", es: "Apagado automático desactivado", pt: "Desligamento automático desativado", it: "Spegnimento automatico disattivato", zh: "自动关机已关闭", tr: "Otomatik Kapatma kapalı", ru: "Автовыключение выключено", pl: "Automatyczne wyłączanie wyłączone")),
            (config.energyTrackingEnabled ? .ok : .off, config.energyTrackingEnabled
             ? lz(en: "Power costs recorded", de: "Stromkosten werden erfasst", fr: "Coûts d'électricité enregistrés", es: "Se registran los costes de electricidad", pt: "Custos de energia registrados", it: "Costi elettrici registrati", zh: "正在记录电费", tr: "Elektrik maliyetleri kaydediliyor", ru: "Затраты на электроэнергию учитываются", pl: "Koszty energii są rejestrowane")
             : lz(en: "Power costs off", de: "Stromkosten aus", fr: "Coûts d'électricité désactivés", es: "Costes de electricidad desactivados", pt: "Custos de energia desativados", it: "Costi elettrici disattivati", zh: "电费记录已关闭", tr: "Elektrik maliyetleri kapalı", ru: "Учёт затрат выключен", pl: "Koszty energii wyłączone")),
        ]
    }

    private var advancedLines: [(Light, String)] {
        var out: [(Light, String)] = [(.off, lz(en: "Dashboard layout", de: "Dashboard-Layout", fr: "Disposition du tableau de bord", es: "Diseño del panel", pt: "Layout do painel", it: "Layout della dashboard", zh: "仪表板布局", tr: "Pano düzeni", ru: "Раскладка панели", pl: "Układ pulpitu"))]
        if config.type == .snapmakerU1, service?.mcHookInstalled == true {
            out.insert((.warn, lz(en: "Old 4-color tracking can be removed", de: "Altes 4-Farben-Tracking kann weg", fr: "L'ancien suivi 4 couleurs peut être retiré", es: "El seguimiento 4 colores antiguo se puede quitar", pt: "O rastreamento 4 cores antigo pode ser removido", it: "Il vecchio tracciamento 4 colori si può rimuovere", zh: "可移除旧的四色跟踪", tr: "Eski 4 renk takibi kaldırılabilir", ru: "Старый 4-цветный учёт можно удалить", pl: "Stare śledzenie 4 kolorów można usunąć")), at: 0)
        }
        return out
    }

    private var tConnection: String { lz(en: "Connection", de: "Verbindung", fr: "Connexion", es: "Conexión", pt: "Conexão", it: "Connessione", zh: "连接", tr: "Bağlantı", ru: "Подключение", pl: "Połączenie") }
    private var tNotifications: String { lz(en: "Notifications", de: "Benachrichtigungen", fr: "Notifications", es: "Notificaciones", pt: "Notificações", it: "Notifiche", zh: "通知", tr: "Bildirimler", ru: "Уведомления", pl: "Powiadomienia") }
    private var tPower: String { lz(en: "Power & costs", de: "Strom & Kosten", fr: "Électricité et coûts", es: "Electricidad y costes", pt: "Energia e custos", it: "Energia e costi", zh: "电源与费用", tr: "Elektrik ve maliyet", ru: "Питание и затраты", pl: "Prąd i koszty") }
    private var tAdvanced: String { lz(en: "Advanced", de: "Erweitert", fr: "Avancé", es: "Avanzado", pt: "Avançado", it: "Avanzate", zh: "高级", tr: "Gelişmiş", ru: "Дополнительно", pl: "Zaawansowane") }

    @ViewBuilder private var setupSection: some View {
        Section(header: Text(lz(en: "Setup", de: "Einrichtung", fr: "Configuration", es: "Configuración", pt: "Configuração", it: "Configurazione", zh: "设置", tr: "Kurulum", ru: "Настройка", pl: "Konfiguracja"))) {
            NavigationLink { Form { connectionSectionView; sshSectionView }.navigationTitle(tConnection).navigationBarTitleDisplayMode(.inline) } label: {
                overviewRow(icon: "network", tint: .blue, title: tConnection, lines: connectionLines)
            }
            NavigationLink { Form { pushNotificationsSection }.navigationTitle(tNotifications).navigationBarTitleDisplayMode(.inline) } label: {
                overviewRow(icon: "bell.badge.fill", tint: .red, title: tNotifications, lines: notificationLines)
            }
            NavigationLink { Form { smartPlugSectionView }.navigationTitle(tPower).navigationBarTitleDisplayMode(.inline) } label: {
                overviewRow(icon: "bolt.fill", tint: .green, title: tPower, lines: powerLines)
            }
            NavigationLink { Form { advancedSectionView }.navigationTitle(tAdvanced).navigationBarTitleDisplayMode(.inline) } label: {
                overviewRow(icon: "gearshape.2.fill", tint: .gray, title: tAdvanced, lines: advancedLines)
            }
        }
        .task(id: config.pushMode) { await probeBridge() }
    }

    /// Which push script version the printer carries (read-only, Moonraker).
    private func probeBridge() async {
        guard config.pushMode == .cloudflare, !config.ip.isEmpty else { return }
        let base = config.ip.hasPrefix("http") ? config.ip : "http://\(config.ip)"
        for path in ["extended/moonraker/paxxmaker.cfg", "paxxmaker-moonraker.conf"] {
            guard let u = URL(string: "\(base)/server/files/config/\(path)") else { continue }
            var req = URLRequest(url: u, timeoutInterval: 5); req.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (d, r) = try? await URLSession.shared.data(for: req) else { return }   // offline: unknown
            guard (r as? HTTPURLResponse)?.statusCode == 200, let text = String(data: d, encoding: .utf8) else { continue }
            var version = "?"
            for line in text.split(separator: "\n") where line.contains("paxxmaker-version:") {
                version = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "?"
            }
            bridgeOnPrinter = version
            return
        }
        bridgeOnPrinter = ""
    }

    @ViewBuilder private var connectionSectionView: some View {
                Section(header: Text(lz(en: "Connection", de: "Verbindung", fr: "Connexion", es: "Conexión", pt: "Conexão", it: "Connessione", zh: "连接", tr: "Bağlantı", ru: "Подключение", pl: "Połączenie"))) {
                    connectionRow(mode: .local, icon: "house.fill", tint: .blue,
                                  title: lz(en: "Local", de: "Lokal", fr: "Local", es: "Local", pt: "Local", it: "Locale", zh: "本地", tr: "Yerel", ru: "Локально", pl: "Lokalnie"),
                                  subtitle: lz(en: "Direct in your network (or via VPN)", de: "Direkt in deinem Netzwerk (oder per VPN)", fr: "Directement dans ton réseau (ou via VPN)", es: "Directo en tu red (o por VPN)", pt: "Direto na sua rede (ou via VPN)", it: "Direttamente nella tua rete (o via VPN)", zh: "直接在你的网络中（或通过 VPN）", tr: "Doğrudan ağında (veya VPN ile)", ru: "Напрямую в вашей сети (или через VPN)", pl: "Bezpośrednio w Twojej sieci (lub przez VPN)")) { showLocalGuide = true }
                    connectionRow(mode: .octoEverywhere, icon: "globe", tint: .orange,
                                  title: "OctoEverywhere",
                                  subtitle: lz(en: "From anywhere, through the internet", de: "Von überall, über das Internet", fr: "De partout, via Internet", es: "Desde cualquier lugar, por internet", pt: "De qualquer lugar, pela internet", it: "Da ovunque, tramite Internet", zh: "随时随地，通过互联网", tr: "Her yerden, internet üzerinden", ru: "Откуда угодно, через интернет", pl: "Z dowolnego miejsca, przez internet")) { showOctoGuide = true }
                    if config.connectionMode == .octoEverywhere {
                        HStack {
                            Image(systemName: "link").foregroundColor(.orange).frame(width: 24)
                            TextField("https://xxxx.octoeverywhere.com", text: $config.octoEverywhereURL)
                                .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                        }
                        HStack {
                            Image(systemName: "key.fill").foregroundColor(.orange).frame(width: 24)
                            SecureField(lz(en: "API key (optional)", de: "API-Key (optional)", fr: "Clé API (facultatif)", es: "Clave API (opcional)", pt: "Chave da API (opcional)", it: "Chiave API (facoltativa)", zh: "API 密钥（可选）", tr: "API anahtarı (isteğe bağlı)", ru: "API-ключ (необязательно)", pl: "Klucz API (opcjonalnie)"), text: $config.octoEverywhereAPIKey)
                                .autocapitalization(.none).disableAutocorrection(true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(lz(en: "You find the API key in Moonraker under", de: "Den API-Key findest du in Moonraker unter", fr: "La clé API se trouve dans Moonraker sous", es: "La clave API está en Moonraker en", pt: "A chave da API está no Moonraker em", it: "La chiave API si trova in Moonraker in", zh: "API 密钥位于 Moonraker 的", tr: "API anahtarını Moonraker'da şurada bulursun:", ru: "API-ключ находится в Moonraker в разделе", pl: "Klucz API znajdziesz w Moonraker w"))
                                .font(.caption2).foregroundColor(.secondary)
                            Text(lz(en: "Settings → API Key", de: "Einstellungen → API-Schlüssel", fr: "Paramètres → Clé API", es: "Ajustes → Clave API", pt: "Configurações → API Key", it: "Impostazioni → API Key", zh: "设置 → API Key", tr: "Ayarlar → API Key", ru: "Settings → API Key", pl: "Settings → API Key"))
                                .font(.caption2).foregroundColor(.secondary).bold()
                        }
                        .padding(.vertical, 2)
                    }
                }
    }

    @ViewBuilder private var sshSectionView: some View {
                // MARK: SSH Access
                // Its own section: both Server Push and Auto-Shutdown need these
                // credentials, so burying them inside the push card meant setting
                // them up twice — or not finding them at all.
                Section(header: Text(lz(en: "SSH Access", de: "SSH-Zugriff", fr: "Accès SSH", es: "Acceso SSH", pt: "Acesso SSH", it: "Accesso SSH", zh: "SSH 访问", tr: "SSH Erişimi", ru: "Доступ по SSH", pl: "Dostęp SSH"))) {
                    if config.type == .singleNozzle {
                        HStack {
                            Image(systemName: "person.fill").foregroundColor(.secondary).frame(width: 28)
                            TextField(lz(en: "SSH username", de: "SSH-Benutzername", fr: "Nom d'utilisateur SSH", es: "Usuario SSH", pt: "Usuário SSH", it: "Nome utente SSH", zh: "SSH 用户名", tr: "SSH kullanıcı adı", ru: "Имя пользователя SSH", pl: "Nazwa użytkownika SSH"), text: $sshUsername)
                                .textInputAutocapitalization(.never).disableAutocorrection(true)
                                // Persist as typed — the push card only saved it after a
                                // successful install, so Auto-Shutdown and power costs
                                // fell back to "pi" until then.
                                .onChange(of: sshUsername) { _, v in
                                    SSHUsernameStore.save(v.trimmingCharacters(in: .whitespaces), for: config.name)
                                }
                        }
                    }
                    HStack {
                        Image(systemName: "key.fill").foregroundColor(.secondary).frame(width: 28)
                        SecureField(lz(en: "SSH password", de: "SSH-Passwort", fr: "Mot de passe SSH", es: "Contraseña SSH", pt: "Senha SSH", it: "Password SSH", zh: "SSH 密码", tr: "SSH parolası", ru: "Пароль SSH", pl: "Hasło SSH"), text: $sshPassword)
                            .textInputAutocapitalization(.never).disableAutocorrection(true)
                    }
                    Text(lz(en: "Needed to install Server Push and Auto-Shutdown on the printer. Stored in the iOS keychain, never sent anywhere else.",
                            de: "Wird gebraucht, um Server-Push und Auto-Shutdown auf dem Drucker einzurichten. Liegt im iOS-Schlüsselbund und wird nirgendwo hin übertragen.",
                            fr: "Nécessaire pour installer le Push serveur et l'arrêt automatique sur l'imprimante. Stocké dans le trousseau iOS, jamais transmis ailleurs.",
                            es: "Necesaria para instalar el Push servidor y el apagado automático en la impresora. Se guarda en el llavero de iOS y no se envía a ningún sitio.",
                            pt: "Necessária para instalar o Push do Servidor e o desligamento automático na impressora. Fica no chaveiro do iOS e não é enviada a lugar nenhum.",
                            it: "Serve per installare il Push dal Server e lo spegnimento automatico sulla stampante. Resta nel portachiavi di iOS e non viene inviata altrove.",
                            zh: "用于在打印机上安装服务器推送和自动关机。保存在 iOS 钥匙串中，不会发送到别处。", tr: "Sunucu Bildirimi ve Otomatik Kapatmayı yazıcıya kurmak için gerekli. iOS anahtar zincirinde saklanır, başka hiçbir yere gönderilmez.", ru: "Нужен для установки серверных push и автовыключения на принтер. Хранится в связке ключей iOS и никуда больше не отправляется.", pl: "Potrzebne do zainstalowania push z serwera i automatycznego wyłączania na drukarce. Przechowywane w pęku kluczy iOS, nigdzie indziej nie wysyłane."))
                        .font(.caption).foregroundColor(.secondary)
                }

    }

    @ViewBuilder private var smartPlugSectionView: some View {
                // MARK: Smart Plug Section
                Section(header: HStack {
                    Text(lz(en: "Smart Plug", de: "Smart-Steckdose", fr: "Prise intelligente", es: "Enchufe inteligente", pt: "Tomada Inteligente", it: "Presa Intelligente", zh: "智能插座", tr: "Akıllı Priz", ru: "Умная розетка", pl: "Inteligentne gniazdko"))
                    Spacer()
                    if config.smartPlugType == .tuya {
                        Button { showSmartPlugGuide = true } label: {
                            Image(systemName: "questionmark.circle")
                                .foregroundColor(.secondary)
                                .font(.footnote)
                        }
                        .buttonStyle(.plain)
                    }
                }) {
                    Picker(lz(en: "Type", de: "Typ", fr: "Type", es: "Tipo", pt: "Tipo", it: "Tipo", zh: "类型", tr: "Tür", ru: "Тип", pl: "Typ"),
                           selection: $config.smartPlugType) {
                        Text("Tuya / SmartLife").tag(PrinterConfig.SmartPlugType.tuya)
                        Text("Shelly").tag(PrinterConfig.SmartPlugType.shelly)
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Image(systemName: "network").foregroundColor(.orange)
                        TextField(lz(en: "Plug IP e.g. 192.168.178.170", de: "Steckdosen-IP z.B. 192.168.178.170", fr: "IP prise ex. 192.168.178.170", es: "IP enchufe ej. 192.168.178.170", pt: "IP da tomada ex.: 192.168.178.170", it: "IP presa es. 192.168.178.170", zh: "插座 IP，例如 192.168.178.170", tr: "Priz IP'si örn. 192.168.178.170", ru: "IP розетки, напр. 192.168.178.170", pl: "IP gniazdka, np. 192.168.178.170"),
                                  text: $config.smartPlugIP)
                            .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                    }

                    if config.smartPlugType == .tuya {
                        HStack {
                            Image(systemName: "cpu").foregroundColor(.orange)
                            TextField(lz(en: "Device ID (from tinytuya wizard)", de: "Geräte-ID (aus tinytuya wizard)", fr: "ID appareil (tinytuya wizard)", es: "ID dispositivo (tinytuya wizard)", pt: "ID do dispositivo (do assistente tinytuya)", it: "ID dispositivo (dalla procedura tinytuya)", zh: "设备 ID（来自 tinytuya 向导）", tr: "Cihaz kimliği (tinytuya sihirbazından)", ru: "ID устройства (из мастера tinytuya)", pl: "ID urządzenia (z kreatora tinytuya)"),
                                      text: $config.smartPlugDeviceID)
                                .autocapitalization(.none).disableAutocorrection(true)
                        }
                        HStack {
                            Image(systemName: "key.fill").foregroundColor(.orange)
                            SecureField(lz(en: "Local Key (16 chars, from tinytuya wizard)", de: "Local Key (16 Zeichen, aus tinytuya wizard)", fr: "Clé locale (16 car., tinytuya wizard)", es: "Clave local (16 chars, tinytuya wizard)", pt: "Local Key (16 caracteres, do assistente tinytuya)", it: "Local Key (16 caratteri, dalla procedura tinytuya)", zh: "Local Key（16 位字符，来自 tinytuya 向导）", tr: "Local Key (16 karakter, tinytuya sihirbazından)", ru: "Local Key (16 символов, из мастера tinytuya)", pl: "Local Key (16 znaków, z kreatora tinytuya)"),
                                        text: $config.smartPlugLocalKey)
                                .autocapitalization(.none).disableAutocorrection(true)
                        }
                    }

                    // Auto-shutdown lives with the plug it switches. Needs a plug
                    // address — without one there is nothing to turn off.
                    Button { showAutoShutdown = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "power")
                                .foregroundColor(config.autoShutdownEnabled ? .green : .secondary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lz(en: "Auto Shutdown", de: "Auto-Shutdown", fr: "Arrêt automatique", es: "Apagado automático", pt: "Desligamento automático", it: "Spegnimento automatico", zh: "自动关机", tr: "Otomatik Kapatma", ru: "Автовыключение", pl: "Automatyczne wyłączanie"))
                                    .foregroundColor(.primary)
                                Text(config.autoShutdownEnabled
                                     ? (config.autoShutdownDelayMin == 0
                                        ? lz(en: "Active — immediately", de: "Aktiv — sofort", fr: "Actif — immédiat", es: "Activo — inmediato", pt: "Ativo — imediato", it: "Attivo — subito", zh: "已启用——立即", tr: "Etkin — hemen", ru: "Включено — сразу", pl: "Aktywne — od razu")
                                        : lz(en: "Active — after \(config.autoShutdownDelayMin) min", de: "Aktiv — nach \(config.autoShutdownDelayMin) Min", fr: "Actif — après \(config.autoShutdownDelayMin) min", es: "Activo — tras \(config.autoShutdownDelayMin) min", pt: "Ativo — após \(config.autoShutdownDelayMin) min", it: "Attivo — dopo \(config.autoShutdownDelayMin) min", zh: "已启用——\(config.autoShutdownDelayMin) 分钟后", tr: "Etkin — \(config.autoShutdownDelayMin) dk sonra", ru: "Включено — через \(config.autoShutdownDelayMin) мин", pl: "Aktywne — po \(config.autoShutdownDelayMin) min"))
                                     : lz(en: "Off", de: "Aus", fr: "Désactivé", es: "Desactivado", pt: "Desativado", it: "Disattivato", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .disabled(config.smartPlugIP.isEmpty)
                    .opacity(config.smartPlugIP.isEmpty ? 0.45 : 1)

                    // Directly below Auto-Shutdown: both are driven by the same
                    // daemon on the printer and need the same plug.
                    Button { showEnergySetup = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "bolt.fill")
                                .foregroundColor(config.energyTrackingEnabled ? .green : .secondary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lz(en: "Power costs", de: "Stromkosten", fr: "Coûts d'électricité", es: "Costes de electricidad", pt: "Custos de energia", it: "Costi di energia", zh: "电费", tr: "Elektrik maliyetleri", ru: "Затраты на электроэнергию", pl: "Koszty energii"))
                                    .foregroundColor(.primary)
                                Text(config.energyTrackingEnabled
                                     ? String(format: "%.2f %@/kWh", config.energyPricePerKWh, EnergyLog.symbol(config.energyCurrency))
                                     : lz(en: "Off", de: "Aus", fr: "Désactivé", es: "Desactivado", pt: "Desativado", it: "Disattivato", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .disabled(config.smartPlugIP.isEmpty)
                    .opacity(config.smartPlugIP.isEmpty ? 0.45 : 1)
                }

    }

    @ViewBuilder private var advancedSectionView: some View {
                // 4-color Spoolman hook removal — U1 only, appears only when
                // the hook is actually installed (the subview self-hides).
                if config.type == .snapmakerU1, let svc = service {
                    MultiColorHookRemoveSection(service: svc)
                }

                Section {
                    Button(role: .destructive) {
                        showResetLayoutConfirm = true
                    } label: {
                        HStack {
                            Spacer()
                            Label(lz(en: "Reset Dashboard Layout", de: "Dashboard Layout zurücksetzen", fr: "Réinitialiser la mise en page", es: "Restablecer diseño", pt: "Redefinir Layout do Painel", it: "Ripristina Layout Dashboard", zh: "重置仪表盘布局", tr: "Pano düzenini sıfırla", ru: "Сбросить раскладку панели", pl: "Zresetuj układ pulpitu"),
                                  systemImage: "arrow.counterclockwise")
                            Spacer()
                        }
                    }
                }

                Section {
                    if showResetLayoutConfirm {
                        Button(role: .destructive) {
                            let pid = config.id.uuidString
                            // Phone and open-iPhone-Duo layout alike, widths
                            // included (the thirds and the Duo's own layout
                            // used to survive a reset).
                            for base in ["dashboard_tile_order", "hidden_tiles", "tile_grid_mode", "tile_half_width", "tile_third_width"] {
                                UserDefaults.standard.removeObject(forKey: "\(base)_\(pid)")
                                UserDefaults.standard.removeObject(forKey: "\(base)_duo_\(pid)")
                            }
                            NotificationCenter.default.post(name: .paxxLayoutReset, object: pid)
                            showResetLayoutConfirm = false
                        } label: {
                            HStack {
                                Spacer()
                                Text(lz(en: "Reset", de: "Zurücksetzen", fr: "Réinitialiser", es: "Restablecer", pt: "Redefinir", it: "Ripristina", zh: "重置", tr: "Sıfırla", ru: "Сброс", pl: "Resetuj"))
                                    .bold()
                                Spacer()
                            }
                        }
                        Button {
                            showResetLayoutConfirm = false
                        } label: {
                            HStack {
                                Spacer()
                                Text(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"))
                                Spacer()
                            }
                        }
                    }
                }
    }

    var body: some View {
        NavigationView {
            Form {
                if scrollToPush { pushNotificationsSection }

                Section(header: Text(lz(en: "Printer Info", de: "Drucker Info", fr: "Infos imprimante", es: "Info impresora", pt: "Informações da Impressora", it: "Informazioni Stampante", zh: "打印机信息", tr: "Yazıcı bilgisi", ru: "Информация о принтере", pl: "Informacje o drukarce"))) {
                    HStack {
                        Image(systemName: "tag").foregroundColor(.blue)
                        TextField(lz(en: "Name", de: "Name", fr: "Nom", es: "Nombre", pt: "Nome", it: "Nome", zh: "名称", tr: "Ad", ru: "Название", pl: "Nazwa"), text: $config.name)
                    }
                    HStack {
                        Image(systemName: "network").foregroundColor(.blue)
                        TextField(lz(en: "Local IP e.g. 192.168.178.70", de: "Lokale IP z.B. 192.168.178.70", fr: "IP locale ex. 192.168.178.70", es: "IP local ej. 192.168.178.70", pt: "IP local ex.: 192.168.178.70", it: "IP locale es. 192.168.178.70", zh: "本地 IP，例如 192.168.178.70", tr: "Yerel IP örn. 192.168.178.70", ru: "Локальный IP, напр. 192.168.178.70", pl: "Lokalny IP, np. 192.168.178.70"), text: $config.ip)
                            .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                    }
                }
                Section(header: Text(lz(en: "Printer Type", de: "Drucker Typ", fr: "Type d'imprimante", es: "Tipo de impresora", pt: "Tipo de Impressora", it: "Tipo di Stampante", zh: "打印机类型", tr: "Yazıcı türü", ru: "Тип принтера", pl: "Typ drukarki"))) {
                    ForEach(PrinterConfig.PrinterType.allCases, id: \.self) { type in
                        Button(action: { config.type = type }) {
                            HStack(spacing: 14) {
                                Image(type.imageName)
                                    .resizable().scaledToFit()
                                    .frame(width: 38, height: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(type.rawValue).foregroundColor(.primary)
                                    Text("\(type.extruderCount) Extruder").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                if config.type == type { Image(systemName: "checkmark").foregroundColor(.blue) }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                Section(header: Text(lz(en: "Appearance", de: "Erscheinungsbild", fr: "Apparence", es: "Apariencia", pt: "Aparência", it: "Aspetto", zh: "外观", tr: "Görünüm", ru: "Оформление", pl: "Wygląd"))) {
                    HStack {
                        Image(systemName: "paintpalette.fill")
                            .foregroundColor(Color(hex: config.themeColor) ?? appThemes.first { $0.key == config.themeColor }?.color ?? .blue)
                            .frame(width: 28)
                        Text(lz(en: "Background Color", de: "Hintergrundfarbe", fr: "Couleur de fond", es: "Color de fondo", pt: "Cor de Fundo", it: "Colore di Sfondo", zh: "背景颜色", tr: "Arka plan rengi", ru: "Цвет фона", pl: "Kolor tła"))
                        Spacer()
                        ColorPicker("", selection: Binding(
                            get: { Color(hex: config.themeColor) ?? appThemes.first { $0.key == config.themeColor }?.color ?? .blue },
                            set: { config.themeColor = $0.hexString }
                        ), supportsOpacity: false)
                        .labelsHidden()
                    }
                }
                if !scrollToPush { setupSection }


            }
            .onAppear { if config.type == .snapmakerU1 { service?.fetchMultiColorHook() } }
            .navigationTitle(config.name.isEmpty ? lz(en: "New Printer", de: "Neuer Drucker", fr: "Nouvelle imprimante", es: "Nueva impresora", pt: "Nova Impressora", it: "Nuova Stampante", zh: "新建打印机", tr: "Yeni yazıcı", ru: "Новый принтер", pl: "Nowa drukarka") : config.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj")) { onDismiss?(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: { performSave() }) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(config.name.isEmpty || config.ip.isEmpty ? .gray : .blue)
                    }
                    .disabled(config.name.isEmpty || config.ip.isEmpty)
                    .accessibilityLabel(lz(en: "Save", de: "Speichern", fr: "Enregistrer", es: "Guardar", pt: "Salvar", it: "Salva", zh: "保存", tr: "Kaydet", ru: "Сохранить", pl: "Zapisz"))
                }
            }
        }
        .task {
            // Ask the printer what is really installed (Auto-Shutdown, power
            // costs) and mirror it — set up from another device, it would
            // otherwise look uninstalled here. No settings file = nothing
            // installed, in which case the local flags are cleared as well.
            let base = config.ip.hasPrefix("http") ? config.ip : "http://\(config.ip)"
            guard !config.smartPlugIP.isEmpty else { return }
            if let onPrinter = await AutoShutdownInstaller.readSettings(baseURL: base, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type)) {
                if AutoShutdownInstaller.adopt(onPrinter, into: &config) { onSave(config) }
            } else if await AutoShutdownInstaller.printerReachable(baseURL: base),
                      config.autoShutdownEnabled || config.energyTrackingEnabled {
                config.autoShutdownEnabled = false
                config.energyTrackingEnabled = false
                onSave(config)
            }
        }
        .onAppear {
            // Load the stored password up front: the SSH section is always
            // visible now, so it can't rely on the push card doing this.
            if sshPassword.isEmpty {
                // Note the !isEmpty: a stored-but-empty entry used to satisfy the
                // optional binding and leave the field blank, which is how the
                // U1 default below got skipped and Auto-Shutdown then asked for
                // a password that looked like it was already there.
                if let saved = SSHCredentialStore.load(for: config.name), !saved.isEmpty {
                    sshPassword = saved
                } else if config.type == .snapmakerU1 {
                    sshPassword = "snapmaker"      // U1 factory default
                }
            }
            // Saved username first (entered or detected earlier), detection
            // only when nothing is stored yet.
            if config.type == .singleNozzle && sshUsername.isEmpty,
               let saved = SSHUsernameStore.load(for: config.name), !saved.isEmpty {
                sshUsername = saved
            }
            if config.type == .singleNozzle && sshUsername.isEmpty {
                let host = config.ip
                    .replacingOccurrences(of: "http://", with: "")
                    .replacingOccurrences(of: "https://", with: "")
                    .components(separatedBy: ":").first ?? config.ip
                Task {
                    if let u = await SSHInstaller.detectUsername(host: host) {
                        await MainActor.run {
                            if sshUsername.isEmpty { sshUsername = u; SSHUsernameStore.save(u, for: config.name) }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showEnergySetup) {
            EnergyTrackingSheet(config: $config, sshUser: sshUsername, sshPassword: sshPassword) { updated in
                onSave(updated)
            }
        }
        .sheet(isPresented: $showAutoShutdown) {
            AutoShutdownSheet(config: $config, sshUser: sshUsername, sshPassword: sshPassword) { updated in
                onSave(updated)          // persist without closing the edit screen
            }
        }
        .sheet(isPresented: $showOctoGuide) {
            OctoEverywhereGuideView(printerType: config.type)
        }
        .sheet(isPresented: $showLocalGuide) {
            LocalConnectionGuideView()
        }
        .sheet(isPresented: $showPushInfo) {
            PushInfoView()
        }

        .sheet(isPresented: $showSmartPlugGuide) {
            SmartPlugGuideView()
        }
        .confirmationDialog(lz(en: "Push is still installed on the printer. Remove it now?", de: "Auf dem Drucker läuft noch das Push-Script. Jetzt entfernen?", fr: "Le push est encore installé sur l'imprimante. Le retirer maintenant ?", es: "El push sigue instalado en la impresora. ¿Quitarlo ahora?", pt: "O push ainda está instalado na impressora. Remover agora?", it: "Il push è ancora installato sulla stampante. Rimuoverlo ora?", zh: "打印机上仍装有推送脚本。现在移除吗？", tr: "Bildirim hâlâ yazıcıda yüklü. Şimdi kaldırılsın mı?", ru: "Push всё ещё установлен на принтере. Удалить сейчас?", pl: "Push jest nadal zainstalowany na drukarce. Usunąć go teraz?"),
                           isPresented: $showLocalSwitchConfirm, titleVisibility: .visible) {
            Button(lz(en: "Remove from printer", de: "Vom Drucker entfernen", fr: "Retirer de l'imprimante", es: "Quitar de la impresora", pt: "Remover da impressora", it: "Rimuovi dalla stampante", zh: "从打印机移除", tr: "Yazıcıdan kaldır", ru: "Удалить с принтера", pl: "Usuń z drukarki"), role: .destructive) {
                switchToLocal(removeViaSSH: true)
            }
            Button(lz(en: "Just switch to Local", de: "Nur auf Lokal umschalten", fr: "Passer en Local seulement", es: "Solo cambiar a Local", pt: "Só mudar para Local", it: "Passa solo a Locale", zh: "仅切换到本地", tr: "Sadece Yerel'e geç", ru: "Просто переключиться на «Локально»", pl: "Tylko przełącz na Lokalnie"), role: nil) {
                switchToLocal(removeViaSSH: false)
            }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: {
            Text(lz(en: "If you keep it, the script stops itself automatically once no device wants push anymore.", de: "Wenn du es behältst, stoppt sich das Script automatisch, sobald kein Gerät mehr Push möchte.", fr: "Si vous le gardez, le script s'arrête automatiquement dès qu'aucun appareil ne veut de push.", es: "Si lo mantienes, el script se detiene automáticamente cuando ningún dispositivo quiere push.", pt: "Se mantiver, o script para sozinho quando nenhum dispositivo quiser push.", it: "Se lo mantieni, lo script si ferma da solo quando nessun dispositivo vuole più il push.", zh: "如果保留，一旦没有设备需要推送，脚本会自动停止。", tr: "Bırakırsan, artık hiçbir cihaz bildirim istemediğinde betik kendini otomatik olarak durdurur.", ru: "Если оставить его, скрипт сам остановится, когда ни одному устройству больше не нужны push.", pl: "Jeśli go zostawisz, skrypt sam się zatrzyma, gdy żadne urządzenie nie będzie już chciało push."))
        }
    }
}
