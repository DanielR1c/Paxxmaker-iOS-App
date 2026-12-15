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

struct TLFile: Identifiable {
    var id: String { path }
    var path: String
    var modified: Double
    var size: Int64
    var baseURL: String

    var filename: String { path.components(separatedBy: "/").last ?? path }
    var displayName: String {
        filename
            .replacingOccurrences(of: ".mp4", with: "")
            .replacingOccurrences(of: ".mkv", with: "")
            .replacingOccurrences(of: ".mov", with: "")
    }
    var formattedDate: String {
        DateFormatter.localizedString(from: Date(timeIntervalSince1970: modified),
                                      dateStyle: .medium, timeStyle: .short)
    }
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
    var downloadURL: URL? {
        let enc = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filename
        return URL(string: "\(baseURL)/server/files/timelapse/\(enc)")
    }
}

struct TimelapseView: View {
    let baseURL: String
    let apiKey: String

    @State private var files: [TLFile] = []
    @State private var isLoading = true
    @State private var loadError: String? = nil
    /// The printer has no timelapse folder at all (no Moonraker-Timelapse
    /// installed, e.g. a plain Klipper printer) — not an error, just absent.
    @State private var notInstalled = false
    @State private var playingFile: TLFile? = nil
    @State private var exportingPath: String? = nil
    @State private var exportURL: URL? = nil
    @State private var showShare = false
    /// Long press → "Delete": the video waiting for the confirmation.
    @State private var deleting: TLFile? = nil
    @State private var deleteError: String? = nil

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(lz(en: "Loading timelapse videos…", de: "Lade Timelapse-Videos…", fr: "Chargement des timelapse…", es: "Cargando timelapse…", pt: "Carregando vídeos timelapse…", it: "Caricamento video timelapse…", zh: "正在加载延时摄影视频…", tr: "Timelapse videoları yükleniyor…", ru: "Загрузка таймлапсов…", pl: "Wczytywanie filmów timelapse…"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if notInstalled {
                VStack(spacing: 16) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 40)).foregroundStyle(.secondary)
                    Text(lz(en: "Timelapse isn't set up on this printer.", de: "Timelapse ist auf diesem Drucker nicht eingerichtet.", fr: "Le timelapse n'est pas configuré sur cette imprimante.", es: "El timelapse no está configurado en esta impresora.", pt: "O timelapse não está configurado nesta impressora.", it: "Il timelapse non è configurato su questa stampante.", zh: "此打印机未设置延时摄影。", tr: "Bu yazıcıda timelapse kurulu değil.", ru: "На этом принтере таймлапс не настроен.", pl: "Timelapse nie jest skonfigurowany na tej drukarce."))
                        .font(.headline).multilineTextAlignment(.center)
                    Text(lz(en: "It needs the Moonraker-Timelapse add-on on the printer.", de: "Dafür braucht der Drucker die Erweiterung Moonraker-Timelapse.", fr: "Il faut l'extension Moonraker-Timelapse sur l'imprimante.", es: "La impresora necesita la extensión Moonraker-Timelapse.", pt: "A impressora precisa da extensão Moonraker-Timelapse.", it: "Serve l'estensione Moonraker-Timelapse sulla stampante.", zh: "打印机需要安装 Moonraker-Timelapse 扩展。", tr: "Yazıcıda Moonraker-Timelapse eklentisi gerekir.", ru: "Для этого на принтере нужно дополнение Moonraker-Timelapse.", pl: "Drukarka potrzebuje dodatku Moonraker-Timelapse."))
                        .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = loadError {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40)).foregroundStyle(.orange)
                    Text(err).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button(lz(en: "Retry", de: "Erneut laden", fr: "Réessayer", es: "Reintentar", pt: "Repetir", it: "Riprova", zh: "重试", tr: "Tekrar dene", ru: "Повторить", pl: "Ponów")) {
                        Task { await loadFiles() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 40)).foregroundStyle(.secondary)
                    Text(lz(en: "No timelapse videos found.\nStart a print to create one.", de: "Keine Timelapse-Videos vorhanden.\nStarte einen Druck, um eines zu erstellen.", fr: "Aucune vidéo timelapse trouvée.", es: "No se encontraron videos timelapse.", pt: "Nenhum vídeo timelapse encontrado.\nInicie uma impressão para criar um.", it: "Nessun video timelapse trovato.\nAvvia una stampa per crearne uno.", zh: "未找到延时摄影视频。\n开始一次打印即可创建。", tr: "Timelapse videosu bulunamadı.\nBir tane oluşturmak için baskı başlat.", ru: "Таймлапсы не найдены.\nНачните печать, чтобы создать его.", pl: "Nie znaleziono filmów timelapse.\nRozpocznij druk, aby go utworzyć."))
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button(lz(en: "Refresh", de: "Aktualisieren", fr: "Actualiser", es: "Actualizar", pt: "Atualizar", it: "Aggiorna", zh: "刷新", tr: "Yenile", ru: "Обновить", pl: "Odśwież")) {
                        Task { await loadFiles() }
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(files) { file in
                        TLRow(
                            file: file,
                            apiKey: apiKey,
                            isExporting: exportingPath == file.path,
                            onPlay: { playingFile = file },
                            onExport: { Task { await exportFile(file) } }
                        )
                        // One glass card per video, as the dashboard tiles —
                        // not the white list rows.
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16).fill(.thinMaterial)
                                RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
                                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                            }
                        }
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .contextMenu {
                            Button { playingFile = file } label: {
                                Label(lz(en: "Play", de: "Abspielen", fr: "Lire", es: "Reproducir", pt: "Reproduzir", it: "Riproduci", zh: "播放", tr: "Oynat", ru: "Воспроизвести", pl: "Odtwórz"), systemImage: "play.fill")
                            }
                            Button { Task { await exportFile(file) } } label: {
                                Label(lz(en: "Share", de: "Teilen", fr: "Partager", es: "Compartir", pt: "Compartilhar", it: "Condividi", zh: "分享", tr: "Paylaş", ru: "Поделиться", pl: "Udostępnij"), systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) { deleting = file } label: {
                                Label(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                // The printer's colour behind the list, as on the Files page —
                // not the plain black/grey list background.
                .scrollContentBackground(.hidden)
                .refreshable { await loadFiles() }
            }
        }
        .task { await loadFiles() }
        .confirmationDialog(
            lz(en: "Delete this timelapse?", de: "Dieses Timelapse löschen?", fr: "Supprimer ce timelapse ?", es: "¿Eliminar este timelapse?", pt: "Excluir este timelapse?", it: "Eliminare questo timelapse?", zh: "删除此延时摄影？", tr: "Bu timelapse silinsin mi?", ru: "Удалить этот таймлапс?", pl: "Usunąć ten timelapse?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { file in
            Button(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), role: .destructive) {
                Task { await deleteFile(file) }
            }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { file in
            Text(lz(en: "\"\(file.displayName)\" is removed from the printer. This cannot be undone.",
                    de: "„\(file.displayName)“ wird vom Drucker gelöscht. Das lässt sich nicht rückgängig machen.",
                    fr: "« \(file.displayName) » est supprimé de l'imprimante. Action irréversible.",
                    es: "«\(file.displayName)» se borra de la impresora. No se puede deshacer.",
                    pt: "“\(file.displayName)” é apagado da impressora. Não é possível desfazer.",
                    it: "«\(file.displayName)» viene eliminato dalla stampante. Non si può annullare.",
                    zh: "“\(file.displayName)”将从打印机删除，无法撤销。", tr: "\"\(file.displayName)\" yazıcıdan kaldırılır. Bu geri alınamaz.", ru: "\"\(file.displayName)\" будет удалён с принтера. Это нельзя отменить.", pl: "\"\(file.displayName)\" zostanie usunięty z drukarki. Tego nie można cofnąć."))
        }
        .alert(lz(en: "Could not delete", de: "Löschen fehlgeschlagen", fr: "Suppression impossible", es: "No se pudo eliminar", pt: "Não foi possível excluir", it: "Impossibile eliminare", zh: "无法删除", tr: "Silinemedi", ru: "Не удалось удалить", pl: "Nie można usunąć"),
               isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(deleteError ?? "") }
        .sheet(item: $playingFile) { file in
            if let url = file.downloadURL {
                TLPlayerSheet(url: url, apiKey: apiKey, title: file.displayName)
            }
        }
        .sheet(isPresented: $showShare, onDismiss: {
            if let url = exportURL { try? FileManager.default.removeItem(at: url) }
            exportURL = nil
        }) {
            if let url = exportURL {
                TLShareSheet(items: [url]).ignoresSafeArea()
            }
        }
    }

    private func loadFiles() async {
        await MainActor.run { isLoading = true; loadError = nil; notInstalled = false }
        guard let url = URL(string: "\(baseURL)/server/files/list?root=timelapse") else {
            await MainActor.run { isLoading = false; loadError = "Ungültige URL" }
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            // Moonraker answers an unknown file root with 400/404.
            if let code = (resp as? HTTPURLResponse)?.statusCode, code == 400 || code == 404 {
                await MainActor.run { isLoading = false; files = []; notInstalled = true }
                return
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [[String: Any]] else {
                await MainActor.run { isLoading = false; loadError = lz(en: "No response from server", de: "Keine Serverantwort", fr: "Pas de réponse du serveur", es: "Sin respuesta del servidor", pt: "Sem resposta do servidor", it: "Nessuna risposta dal server", zh: "服务器无响应", tr: "Sunucudan yanıt yok", ru: "Нет ответа от сервера", pl: "Brak odpowiedzi serwera") }
                return
            }
            let loaded = result.compactMap { d -> TLFile? in
                guard let path = d["path"] as? String else { return nil }
                let ext = (path as NSString).pathExtension.lowercased()
                guard ext == "mp4" || ext == "mkv" || ext == "mov" else { return nil }
                return TLFile(path: path,
                              modified: d["modified"] as? Double ?? 0,
                              size: d["size"] as? Int64 ?? Int64(d["size"] as? Int ?? 0),
                              baseURL: baseURL)
            }.sorted { $0.modified > $1.modified }
            await MainActor.run { files = loaded; isLoading = false }
        } catch {
            await MainActor.run { isLoading = false; loadError = SpoolmanService.localizedTransport(error) }
        }
    }

    private func deleteFile(_ file: TLFile) async {
        guard let url = file.downloadURL else { return }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "DELETE"
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        let code = ((try? await URLSession.shared.data(for: req))?.1 as? HTTPURLResponse)?.statusCode ?? 0
        await MainActor.run {
            // 404: already gone — just as good.
            if code == 200 || code == 204 || code == 404 {
                withAnimation { files.removeAll { $0.path == file.path } }
            } else {
                deleteError = code == 0
                    ? lz(en: "The printer did not answer.", de: "Der Drucker hat nicht geantwortet.", fr: "L'imprimante n'a pas répondu.", es: "La impresora no respondió.", pt: "A impressora não respondeu.", it: "La stampante non ha risposto.", zh: "打印机没有响应。", tr: "Yazıcı yanıt vermedi.", ru: "Принтер не ответил.", pl: "Drukarka nie odpowiedziała.")
                    : "HTTP \(code)"
            }
        }
    }

    private func exportFile(_ file: TLFile) async {
        guard let url = file.downloadURL else { return }
        await MainActor.run { exportingPath = file.path }
        var req = URLRequest(url: url, timeoutInterval: 300)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(file.filename)
            try data.write(to: tmp)
            await MainActor.run { exportingPath = nil; exportURL = tmp; showShare = true }
        } catch {
            await MainActor.run { exportingPath = nil }
        }
    }
}

struct TLRow: View {
    let file: TLFile
    let apiKey: String
    let isExporting: Bool
    let onPlay: () -> Void
    let onExport: () -> Void

    @State private var thumbnail: CGImage? = nil
    @State private var thumbLoading = true

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12))
                if let thumb = thumbnail {
                    Image(thumb, scale: 1.0, label: Text(""))
                        .resizable().scaledToFill()
                        .clipped()
                } else if thumbLoading {
                    ProgressView().scaleEffect(0.65)
                } else {
                    Image(systemName: "video.fill").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .task(id: file.path) { await loadThumbnail() }

            VStack(alignment: .leading, spacing: 3) {
                Text(file.displayName)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(file.formattedDate)
                    Text("·")
                    Text(file.formattedSize)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                Button(action: onPlay) {
                    Image(systemName: "play.circle.fill")
                        .font(.title).foregroundStyle(.blue)
                }
                .buttonStyle(.plain)

                Button(action: onExport) {
                    if isExporting {
                        ProgressView().frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .font(.title2).foregroundStyle(.blue)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isExporting)
            }
        }
        .padding(.vertical, 6)
    }

    private func loadThumbnail() async {
        guard let url = file.downloadURL else {
            await MainActor.run { thumbLoading = false }
            return
        }
        var options: [String: Any] = ["AVURLAssetPreferPreciseDurationAndTimingKey": false]
        if !apiKey.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = ["X-Api-Key": apiKey]
        }
        let asset = AVURLAsset(url: url, options: options)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 128, height: 90)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 5, preferredTimescale: 600)
        if let img = try? await gen.image(at: .zero).image {
            await MainActor.run { thumbnail = img; thumbLoading = false }
        } else {
            await MainActor.run { thumbLoading = false }
        }
    }
}

struct TLPlayerSheet: View {
    let url: URL
    let apiKey: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .padding(20)
            }
        }
        .onAppear {
            if apiKey.isEmpty {
                player = AVPlayer(url: url)
            } else {
                let asset = AVURLAsset(url: url,
                    options: ["AVURLAssetHTTPHeaderFieldsKey": ["X-Api-Key": apiKey]])
                player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            }
            player?.play()
        }
        .onDisappear { player?.pause(); player = nil }
    }
}

struct TLShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

#Preview {
    ContentView()
}
