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

// MARK: - SSH password storage (Keychain)
// The SSH password entered for a printer's auto-setup is needed again later
// (e.g. removing the bridge via SSH when switching to Local push) — store it
// in the Keychain, not UserDefaults, since it's a real credential.
enum SSHCredentialStore {
    private static let service = "com.paxxmaker.u1.sshpw"

    private static func query(for printerID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: printerID]
    }

    static func save(_ password: String, for printerID: String) {
        var q = query(for: printerID)
        SecItemDelete(q as CFDictionary)
        guard !password.isEmpty, let data = password.data(using: .utf8) else { return }
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func load(for printerID: String) -> String? {
        var q = query(for: printerID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(for printerID: String) {
        SecItemDelete(query(for: printerID) as CFDictionary)
    }
}

// The SSH username isn't secret, but it needs to be remembered alongside the
// password — standard Klipper hosts have a per-install username (auto-detected
// via Moonraker during setup, e.g. "Ender3S1"), not the fixed "pi" fallback.
// Without this, later SSH actions (like removing the bridge when switching to
// Local push) would authenticate as the wrong user even with the right password.
enum SSHUsernameStore {
    private static func key(_ printerID: String) -> String { "sshuser_\(printerID)" }
    static func save(_ user: String, for printerID: String) {
        if user.isEmpty { UserDefaults.standard.removeObject(forKey: key(printerID)) }
        else { UserDefaults.standard.set(user, forKey: key(printerID)) }
    }
    static func load(for printerID: String) -> String? {
        UserDefaults.standard.string(forKey: key(printerID))
    }
    static func delete(for printerID: String) {
        UserDefaults.standard.removeObject(forKey: key(printerID))
    }
}

// MARK: - SSH one-tap installer
// Connects to the printer over SSH (libssh2 via the CSSH prebuilt package) and
// runs the push-bridge installer / uninstaller — so the user doesn't have to
// open Terminal and paste commands.
//
// Why libssh2 and NOT swift-nio-ssh/Citadel: the Snapmaker U1 runs Dropbear,
// which only offers aes-ctr / chacha20-poly1305 ciphers. swift-nio-ssh only
// implements AES-GCM → no common cipher → connection always fails. libssh2
// speaks aes-ctr, so it connects (verified against the real printer).
//
// The feature is guarded by `#if canImport(CSSH)` so the project still builds
// WITHOUT the library. Package: https://github.com/migueldeicaza/Libssh2Prebuild.git
/// Why the printer could not be reached over SSH — each with a short code the
/// user can report ("SSH-2"), since "not reachable" alone says nothing.
enum SSHReach: Equatable {
    case resolve      // the address does not resolve (a name instead of an IP?)
    case refused      // the printer answers, but nothing listens on port 22
    case noRoute      // no way to the printer (other network, VPN, local network access)
    case timeout      // no answer at all
    case handshake    // port 22 answers, but the SSH greeting fails

    var code: String {
        switch self {
        case .resolve: return "SSH-1"
        case .refused: return "SSH-2"
        case .noRoute: return "SSH-3"
        case .timeout: return "SSH-4"
        case .handshake: return "SSH-5"
        }
    }
}

enum SSHInstallError: LocalizedError {
    case libraryMissing
    case connection(String)
    /// Not reachable, with the reason and the technical detail (errno text).
    case unreachable(SSHReach, String)
    case failed(String)
    var errorDescription: String? {
        switch self {
        case .libraryMissing:
            return "SSH library not installed. In Xcode: File → Add Package Dependencies → https://github.com/migueldeicaza/Libssh2Prebuild.git"
        case .connection(let m): return m
        case .unreachable(let r, let m): return "[\(r.code)] \(m)"
        case .failed(let m):     return m
        }
    }
}

enum SSHInstaller {
    // Let the printer fetch + run the installer itself via curl. We do NOT pipe
    // the script over SSH: Dropbear rejects long exec requests (the base64'd
    // installer is ~21 KB → "request denied"). A short `curl <url> | sh` command
    // stays well under the limit, and curl (unlike busybox wget) speaks HTTPS.
    // `curl` isn't in the non-interactive PATH on the U1, so we fall back to its
    // known absolute path.
    // `useSudo` is for standard Klipper hosts (MainsailOS/Debian etc.) where the
    // login user isn't root but needs root to write a systemd unit. The Snapmaker
    // U1 already logs in as root, so it keeps the plain (non-sudo) path.
    static func install(host: String, user: String, password: String,
                        workerURL: String, printerID: String, secret: String,
                        useSudo: Bool = false) async throws -> String {
        var comp = URLComponents(string: workerURL + "/install")
        comp?.queryItems = [
            URLQueryItem(name: "id", value: printerID),
            URLQueryItem(name: "secret", value: secret)
        ]
        guard let url = comp?.url?.absoluteString else { throw SSHInstallError.failed("Invalid worker URL") }
        let cmd = useSudo ? sudoRun(url, password: password) : curlPipe(url)
        return try await exec(host: host, user: user, password: password, command: cmd)
    }

    // Uninstall: the printer fetches + runs the /uninstall script the same way.
    static func uninstall(host: String, user: String, password: String,
                          workerURL: String, secret: String,
                          useSudo: Bool = false) async throws -> String {
        var comp = URLComponents(string: workerURL + "/uninstall")
        comp?.queryItems = [URLQueryItem(name: "secret", value: secret)]
        guard let url = comp?.url?.absoluteString else { throw SSHInstallError.failed("Invalid worker URL") }
        let cmd = useSudo ? sudoRun(url, password: password) : curlPipe(url)
        return try await exec(host: host, user: user, password: password, command: cmd)
    }

    private static func curlPipe(_ url: String) -> String {
        "C=$(command -v curl || echo /usr/local/bin/curl); \"$C\" -fsSL \"\(url)\" | sh"
    }

    // Download the installer to a temp file, then run it with `sudo -S`. We can't
    // pipe both the password (into sudo's stdin) and the script through the same
    // stream, so the script goes to a file and the password to stdin.
    private static func sudoRun(_ url: String, password: String) -> String {
        let pw = password.replacingOccurrences(of: "'", with: "'\\''")
        return "C=$(command -v curl || echo /usr/local/bin/curl); "
             + "\"$C\" -fsSL \"\(url)\" -o /tmp/pm_setup.sh && "
             + "printf '%s\\n' '\(pw)' | sudo -S sh /tmp/pm_setup.sh 2>&1; "
             + "rm -f /tmp/pm_setup.sh"
    }

    // Auto-detect the Linux login user from Moonraker (paths look like
    // /home/<user>/klipper). Saves the user from typing it for standard Klipper
    // printers whose username varies (pi, biqu, mks, the hostname, …).
    static func detectUsername(host: String) async -> String? {
        guard let url = URL(string: "http://\(host):7125/printer/info") else { return nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = obj["result"] as? [String: Any] else { return nil }
            for key in ["klipper_path", "python_path", "config_file", "log_file"] {
                if let p = result[key] as? String {
                    let comps = p.split(separator: "/")
                    if comps.count >= 2, comps[0] == "home" { return String(comps[1]) }
                }
            }
        } catch { }
        return nil
    }

    // Reads the push secret already installed on the printer (from the bridge
    // script). Lets a second device (iPad) adopt the same secret the printer
    // already reports with, so BOTH devices receive the push. Returns nil if the
    // printer isn't set up yet.
    static func readExistingSecret(host: String, user: String, password: String) async throws -> String? {
        // /home/*/printer_data deckt auch umbenannte/abweichende OS-User ab (nicht
        // nur das feste "lava" der U1) sowie Standard-Klipper-Hosts.
        let cmd = "for d in /home/lava/printer_data \"$HOME/printer_data\" /home/*/printer_data \"$HOME\"; do f=\"$d/paxxmaker_bridge.py\"; [ -f \"$f\" ] && { grep -m1 PAXX_SECRET \"$f\" | sed -n 's/.*\"PAXX_SECRET\"[^\"]*\"\\([^\"]*\\)\".*/\\1/p'; break; }; done"
        let out = try await exec(host: host, user: user, password: password, command: cmd)
        let s = out.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ignore the un-substituted template placeholder from the reference copy.
        return (s.isEmpty || s == "REPLACED-BY-INSTALLER") ? nil : s
    }

    // U1-only pre-check: without OctoEverywhere there is NO persistent autostart
    // hook on the paxx12 firmware (the rootfs is wiped every boot except /oem
    // and printer_data) — the bridge would only run until the next reboot.
    // Require OctoEverywhere before letting the installer run at all, instead
    // of quietly shipping a setup that silently stops working after a restart.
    static func checkOctoEverywhereInstalled(host: String, user: String, password: String) async throws -> Bool {
        let cmd = "[ -d /oem/apps/octoeverywhere ] && echo YES || echo NO"
        let out = try await exec(host: host, user: user, password: password, command: cmd)
        return out.trimmingCharacters(in: .whitespacesAndNewlines) == "YES"
    }

    // Self-heal: relaunch an already-installed bridge if it isn't running (e.g.
    // after a printer reboot on firmware without a persistent autostart hook).
    // Only touches an EXISTING install — never creates one. The bridge's flock
    // makes a redundant relaunch harmless. Returns "RUNNING"/"RELAUNCHED"/
    // "NOT_INSTALLED".
    @discardableResult
    static func ensureBridgeRunning(host: String, user: String, password: String) async throws -> String {
        let cmd = "P=$(command -v python3 || echo /usr/bin/python3); "
            + "for d in /home/lava/printer_data \"$HOME/printer_data\" /home/*/printer_data \"$HOME\"; do "
            + "f=\"$d/paxxmaker_bridge.py\"; [ -f \"$f\" ] || continue; "
            + "if pgrep -f paxxmaker_bridge.py >/dev/null 2>&1; then echo RUNNING; "
            + "else ( \"$P\" \"$f\" </dev/null >/dev/null 2>&1 & ); echo RELAUNCHED; fi; exit 0; done; "
            + "echo NOT_INSTALLED"
        let out = try await exec(host: host, user: user, password: password, command: cmd)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // libssh2 calls are blocking, so run them off the cooperative pool.
    // Not private: AutoShutdownInstaller runs its short commands through the
    // same, already-proven path instead of carrying a second SSH implementation.
    /// `timeout`: seconds without any answer before giving up — without it a
    /// printer that is out of reach (no VPN, switched off) left the app
    /// waiting forever with a spinner.
    static func exec(host: String, user: String, password: String, command: String,
                     timeout: Int = 180) async throws -> String {
        #if canImport(CSSH)
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do    { cont.resume(returning: try blockingExec(host: host, user: user, password: password, command: command, timeout: timeout)) }
                catch { cont.resume(throwing: error) }
            }
        }
        #else
        throw SSHInstallError.libraryMissing
        #endif
    }

    #if canImport(CSSH)
    private static let WIN_DEFAULT: UInt32 = 2 * 1024 * 1024
    private static let PKT_DEFAULT: UInt32 = 32768

    /// Connects with a time limit (a plain connect() can hang for minutes when
    /// the printer is out of reach).
    private static func connectTimed(_ sock: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t, seconds: Int) -> Int32 {
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
        defer { _ = fcntl(sock, F_SETFL, flags) }
        if connect(sock, addr, len) == 0 { return 0 }
        guard errno == EINPROGRESS else { return errno }
        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        let r = poll(&pfd, 1, Int32(seconds * 1000))
        if r == 0 { return ETIMEDOUT }
        if r < 0 { return errno }
        var err: Int32 = 0
        var l = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(sock, SOL_SOCKET, SO_ERROR, &err, &l)
        return err
    }

    private static func tcpConnect(_ host: String, _ port: Int32) throws -> Int32 {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        let gai = getaddrinfo(host, String(port), &hints, &res)
        guard gai == 0, let info = res else {
            throw SSHInstallError.unreachable(.resolve, "\(host): \(String(cString: gai_strerror(gai)))")
        }
        defer { freeaddrinfo(res) }
        var sock: Int32 = -1
        var lastErr: Int32 = 0
        var p: UnsafeMutablePointer<addrinfo>? = info
        while let cur = p {
            sock = socket(cur.pointee.ai_family, cur.pointee.ai_socktype, cur.pointee.ai_protocol)
            if sock >= 0 {
                let e = connectTimed(sock, cur.pointee.ai_addr, cur.pointee.ai_addrlen, seconds: 12)
                if e == 0 { break }
                lastErr = e
                close(sock); sock = -1
            }
            p = cur.pointee.ai_next
        }
        guard sock >= 0 else {
            // The kind of failure tells port-22-closed from no-network.
            let reason: SSHReach
            switch lastErr {
            case ECONNREFUSED: reason = .refused
            case ETIMEDOUT, EHOSTDOWN: reason = .timeout   // no answer — often simply switched off
            default: reason = .noRoute       // EHOSTUNREACH, ENETUNREACH, local network access off …
            }
            throw SSHInstallError.unreachable(reason, "\(host):\(port): \(String(cString: strerror(lastErr))) (errno \(lastErr))")
        }
        return sock
    }

    private static func blockingExec(host: String, user: String, password: String, command: String, timeout: Int) throws -> String {
        guard libssh2_init(0) == 0 else { throw SSHInstallError.failed("libssh2 init failed") }
        defer { libssh2_exit() }

        let sock = try tcpConnect(host, 22)
        defer { close(sock) }

        guard let session = libssh2_session_init_ex(nil, nil, nil, nil) else {
            throw SSHInstallError.failed("SSH session init failed")
        }
        libssh2_session_set_blocking(session, 1)
        // Every blocking call (handshake, login, read) gives up after this.
        libssh2_session_set_timeout(session, timeout * 1000)
        defer {
            libssh2_session_disconnect_ex(session, 11 /* BY_APPLICATION */, "bye", "")
            libssh2_session_free(session)
        }

        guard libssh2_session_handshake(session, sock) == 0 else {
            // The host key rotates every boot, so we don't pin it (trusted LAN/VPN).
            throw SSHInstallError.unreachable(.handshake, "\(host):22: SSH handshake failed")
        }
        guard libssh2_userauth_password_ex(session, user, UInt32(user.utf8.count),
                                           password, UInt32(password.utf8.count), nil) == 0 else {
            // Deliberately .failed, not .connection: the printer IS reachable,
            // only the credentials are wrong — callers use .connection to show
            // "printer not reachable", which would be misleading here.
            throw SSHInstallError.failed("SSH login failed — check the password (default for the U1 is \"snapmaker\").")
        }
        guard let channel = libssh2_channel_open_ex(session, "session", 7, WIN_DEFAULT, PKT_DEFAULT, nil, 0) else {
            throw SSHInstallError.failed("Could not open an SSH channel.")
        }
        defer { libssh2_channel_free(channel) }

        guard libssh2_channel_process_startup(channel, "exec", 4, command, UInt32(command.utf8.count)) == 0 else {
            throw SSHInstallError.failed("Could not start the command on the printer.")
        }

        var output = Data()
        var buf = [Int8](repeating: 0, count: 8192)
        for stream: Int32 in [0, 1] {   // 0 = stdout, 1 = stderr
            while true {
                let n = libssh2_channel_read_ex(channel, stream, &buf, buf.count)
                if n > 0 { buf.withUnsafeBytes { output.append($0.baseAddress!.assumingMemoryBound(to: UInt8.self), count: Int(n)) } }
                else if n == -9 /* LIBSSH2_ERROR_TIMEOUT */ {
                    let tail = String(decoding: output, as: UTF8.self)
                        .split(separator: "\n").suffix(4).joined(separator: "\n")
                    throw SSHInstallError.failed(lz(en: "The printer stopped answering (no reply for \(timeout) s).", de: "Der Drucker antwortet nicht mehr (\(timeout) s keine Rückmeldung).", fr: "L'imprimante ne répond plus (aucune réponse depuis \(timeout) s).", es: "La impresora dejó de responder (sin respuesta durante \(timeout) s).", pt: "A impressora parou de responder (sem resposta por \(timeout) s).", it: "La stampante non risponde più (nessuna risposta da \(timeout) s).", zh: "打印机已无响应（\(timeout) 秒无回复）。", tr: "Yazıcı yanıt vermiyor (\(timeout) sn yanıt yok).", ru: "Принтер перестал отвечать (нет ответа \(timeout) с).", pl: "Drukarka przestała odpowiadać (brak odpowiedzi od \(timeout) s).")
                                               + (tail.isEmpty ? "" : "\n" + tail))
                }
                else { break }
            }
        }
        libssh2_channel_close(channel)
        return String(decoding: output, as: UTF8.self)
    }
    #endif
}
