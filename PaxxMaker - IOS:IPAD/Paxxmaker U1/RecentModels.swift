import Foundation
import SwiftUI
import Combine
import CryptoKit

// MARK: - Recently loaded models, from every source
//
// Thingiverse kept its own list; Printables, Snapmaker Space, the Files app
// and the plate's "+" did not. Every model that reaches the plate is copied
// here (30 days, at most 30), so it is one tap away again — no new download.
// Projects (3MF sliced as they are) are not kept: they are not models.

struct RecentModel: Codable, Identifiable, Hashable {
    enum Source: String, Codable { case files, printables, thingiverse, space, other }
    var id = UUID()
    var name: String
    var source: Source
    var file: String          // relative to the folder
    var date: Date
    var bytes: Int
    /// A slicer project (3MF with its plates and settings): opens again as a
    /// project, not onto the plate. Optional — older entries have none.
    var project: Bool? = nil
    var isProject: Bool { project == true }
    /// What PaxxMaker-Connect stores of this model (its upload names) — removed
    /// there too when the entry is removed here. Optional: older entries have none.
    var connectIDs: [String]? = nil

    var icon: String {
        if isProject { return "shippingbox" }
        switch source {
        case .files: return "folder"
        case .printables, .thingiverse: return "globe"
        case .space: return "storefront"
        case .other: return "cube"
        }
    }
    var sourceName: String {
        switch source {
        case .files: return lz(en: "Files", de: "Dateien", fr: "Fichiers", es: "Archivos", pt: "Arquivos", it: "File", zh: "文件", tr: "Dosyalar", ru: "Файлы", pl: "Pliki")
        case .printables: return "Printables"
        case .thingiverse: return "Thingiverse"
        case .space: return "Snapmaker Space"
        case .other: return "PaxxMaker"
        }
    }
}

@MainActor
final class RecentModels: ObservableObject {
    static let shared = RecentModels()
    @Published private(set) var entries: [RecentModel] = []
    private let maxCount = 30
    private let maxAge: TimeInterval = 30 * 24 * 3600

    private let root: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let u = base.appendingPathComponent("PaxxMakerRecent", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private var index: URL { root.appendingPathComponent("index.json") }

    private init() {
        entries = (try? JSONDecoder().decode([RecentModel].self, from: Data(contentsOf: index))) ?? []
        prune()
    }

    func url(of e: RecentModel) -> URL { root.appendingPathComponent(e.file) }

    /// Keeps a copy of a model file that was just put on the plate. Call it
    /// before a temporary download is deleted. Same name + size = the same
    /// model: it moves to the top instead of being stored twice.
    nonisolated static func record(_ file: URL, source: RecentModel.Source, project: Bool = false) {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return }
        let name = file.lastPathComponent
        Task { @MainActor in shared.store(data, name: name, source: source, project: project) }
    }

    private func store(_ data: Data, name: String, source: RecentModel.Source, project: Bool) {
        if let i = entries.firstIndex(where: { $0.name == name && $0.bytes == data.count }) {
            var e = entries.remove(at: i)
            e.date = Date(); e.source = source
            if project { e.project = true }
            entries.insert(e, at: 0)
            save(); return
        }
        let id = UUID()
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rel = id.uuidString + "/" + name
        guard (try? data.write(to: root.appendingPathComponent(rel))) != nil else { return }
        entries.insert(RecentModel(id: id, name: name, source: source, file: rel, date: Date(), bytes: data.count,
                                   project: project ? true : nil), at: 0)
        prune()
        save()
    }

    func remove(_ e: RecentModel) {
        // Connect names an upload after its content: a project is found from
        // the file itself, the parts of a model from what was noted at upload.
        var ids = e.connectIDs ?? []
        if e.isProject, let d = try? Data(contentsOf: url(of: e)) { ids.append(ConnectDeletions.id(of: d, ext: "3mf")) }
        if !ids.isEmpty { ConnectDeletions.enqueue(ids) }
        try? FileManager.default.removeItem(at: url(of: e).deletingLastPathComponent())
        entries.removeAll { $0.id == e.id }
        save()
    }

    /// A model went to PaxxMaker-Connect as `id` (Connect's name for it).
    /// Noted on the recent entry of the same name, so removing the entry
    /// removes it on the computer too.
    nonisolated static func noteUpload(name: String, id: String) {
        Task { @MainActor in
            let s = shared
            let base = (name as NSString).deletingPathExtension.lowercased()
            var changed = false
            for i in s.entries.indices where (s.entries[i].name as NSString).deletingPathExtension.lowercased() == base {
                var ids = s.entries[i].connectIDs ?? []
                if !ids.contains(id) { ids.append(id); s.entries[i].connectIDs = Array(ids.suffix(20)); changed = true }
            }
            if changed { s.save() }
        }
    }

    private func prune() {
        let limit = Date().addingTimeInterval(-maxAge)
        var keep: [RecentModel] = []
        for e in entries {
            if keep.count < maxCount, e.date >= limit, FileManager.default.fileExists(atPath: url(of: e).path) {
                keep.append(e)
            } else {
                try? FileManager.default.removeItem(at: url(of: e).deletingLastPathComponent())
            }
        }
        entries = keep
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: index) }
    }
}

// MARK: - Removing on PaxxMaker-Connect

/// Models to delete on the computer. Kept until Connect (1.8 or newer) has
/// taken them — when it is not reachable now, the next time it answers.
/// Connect itself clears unused uploads after 3 days, so nothing is lost
/// when an older Connect never deletes them.
enum ConnectDeletions {
    private static let key = "connect_pending_deletes"
    private struct Item: Codable { var id: String; var since: Date }

    nonisolated static func id(of data: Data, ext: String) -> String {
        String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(24)) + "." + ext
    }

    private static var pending: [Item] {
        get { (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? [] }
        set {
            // Older than 4 days: Connect's own clean-up has removed them already.
            let fresh = newValue.filter { $0.since > Date().addingTimeInterval(-4 * 86400) }.suffix(300)
            UserDefaults.standard.set(try? JSONEncoder().encode(Array(fresh)), forKey: key)
        }
    }

    @MainActor static func enqueue(_ ids: [String]) {
        var p = pending
        for id in ids where !p.contains(where: { $0.id == id }) { p.append(Item(id: id, since: Date())) }
        pending = p
        // Asking Connect who it is flushes the list when it can delete (see ConnectClient.info).
        if let cfg = ConnectConfig.load() { Task { _ = try? await ConnectClient(config: cfg, rediscover: false).info() } }
    }

    private static var flushing = false
    /// Called once Connect answered and said it can delete models.
    @MainActor static func flush(using client: ConnectClient) async {
        guard !flushing, !pending.isEmpty else { return }
        flushing = true; defer { flushing = false }
        for item in pending {
            guard await client.deleteModel(item.id) else { return }   // unreachable: later
            pending = pending.filter { $0.id != item.id }
        }
    }
}

// MARK: - Progress while a big model is read

/// How far ModelLoader got with the current file (nil = no figure yet).
/// Parsers report from a background thread; the badge shows it.
@MainActor
final class LoadProgress: ObservableObject {
    static let shared = LoadProgress()
    @Published var fraction: Double? = nil

    nonisolated static func report(_ f: Double?) {
        Task { @MainActor in
            if let f { shared.fraction = min(1, max(0, f)) } else { shared.fraction = nil }
        }
    }
}

/// Throttled reporter for a parser loop: at most ~50 updates per file.
nonisolated struct ProgressTicker {
    private var last = -1.0
    mutating func tick(_ f: Double) {
        guard f - last >= 0.02 else { return }
        last = f
        LoadProgress.report(f)
    }
}
