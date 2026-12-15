import SwiftUI
import SceneKit
import Combine
import UniformTypeIdentifiers
import Compression

// MARK: - EasyPrint, stage 1: look at a model and orient it, on the phone.
// STL files are parsed here (no library), shown on the printer's real bed with
// SceneKit, and turned by gestures, 90° buttons or "lay on face". Overhangs
// are shaded red the way the slicer preview does it. The result is a 4×4
// transform that stage 2 hands to the slicer on the Mac — nothing on the Mac
// is touched by this screen.

// MARK: Mesh

struct TriMesh {
    var vertices: [SIMD3<Float>] = []      // 3 per triangle, flat (per-face shading)
    var name: String = ""

    nonisolated init() {}

    nonisolated var triangleCount: Int { vertices.count / 3 }

    /// Binary STL of the mesh as held here — what goes to PaxxMaker-Connect, so
    /// both sides number the triangles identically (needed for painting).
    var stlData: Data {
        var d = Data(count: 80)
        var n = UInt32(triangleCount); d.append(Data(bytes: &n, count: 4))
        d.reserveCapacity(84 + triangleCount * 50)
        var zero: UInt16 = 0
        for i in 0..<triangleCount {
            var nrm = simd_cross(vertices[i * 3 + 1] - vertices[i * 3], vertices[i * 3 + 2] - vertices[i * 3])
            let len = simd_length(nrm); if len > 0 { nrm /= len }
            for v in [nrm, vertices[i * 3], vertices[i * 3 + 1], vertices[i * 3 + 2]] {
                var x = v.x, y = v.y, z = v.z
                d.append(Data(bytes: &x, count: 4)); d.append(Data(bytes: &y, count: 4)); d.append(Data(bytes: &z, count: 4))
            }
            d.append(Data(bytes: &zero, count: 2))
        }
        return d
    }

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let f = vertices.first else { return (.zero, .zero) }
        var lo = f, hi = f
        for v in vertices { lo = simd_min(lo, v); hi = simd_max(hi, v) }
        return (lo, hi)
    }

    func transformed(_ m: simd_float4x4) -> TriMesh {
        var out = self
        out.vertices = vertices.map { v in
            let p = m * SIMD4<Float>(v, 1)
            return SIMD3<Float>(p.x, p.y, p.z)
        }
        return out
    }
}

enum ModelFileError: LocalizedError {
    case unreadable, unsupported, empty
    var errorDescription: String? {
        switch self {
        case .unreadable: return lz(en: "The file could not be read.", de: "Die Datei konnte nicht gelesen werden.", fr: "Impossible de lire le fichier.", es: "No se pudo leer el archivo.", pt: "Não foi possível ler o arquivo.", it: "Impossibile leggere il file.", zh: "无法读取文件。", tr: "Dosya okunamadı.", ru: "Не удалось прочитать файл.", pl: "Nie można odczytać pliku.")
        case .unsupported: return lz(en: "Only STL files are supported.", de: "Nur STL-Dateien werden unterstützt.", fr: "Seuls les fichiers STL sont pris en charge.", es: "Solo se admiten archivos STL.", pt: "Apenas arquivos STL são suportados.", it: "Sono supportati solo file STL.", zh: "仅支持 STL 文件。", tr: "Yalnızca STL dosyaları desteklenir.", ru: "Поддерживаются только файлы STL.", pl: "Obsługiwane są tylko pliki STL.")
        case .empty: return lz(en: "The file contains no geometry.", de: "Die Datei enthält keine Geometrie.", fr: "Le fichier ne contient aucune géométrie.", es: "El archivo no contiene geometría.", pt: "O arquivo não contém geometria.", it: "Il file non contiene geometria.", zh: "文件不包含几何体。", tr: "Dosya geometri içermiyor.", ru: "Файл не содержит геометрии.", pl: "Plik nie zawiera geometrii.")
        }
    }
}

enum ModelLoader {
    nonisolated static func load(url: URL) throws -> TriMesh {
        LoadProgress.report(nil)
        defer { LoadProgress.report(nil) }
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { throw ModelFileError.unreadable }
        let ext = url.pathExtension.lowercased()
        // A 3MF here is taken as a shape (see ThreeMF.swift); projects are
        // routed to PaxxMaker-Connect before they get this far.
        if ext == "3mf" { return try ThreeMF.mesh(from: data, name: url.deletingPathExtension().lastPathComponent) }
        guard ext == "stl" else { throw ModelFileError.unsupported }
        var mesh = try STLParser.parse(data)
        guard mesh.triangleCount > 0 else { throw ModelFileError.empty }
        mesh.name = url.deletingPathExtension().lastPathComponent
        return mesh
    }
}

// MARK: STL (binary and ASCII)

enum STLParser {
    nonisolated static func parse(_ data: Data) throws -> TriMesh {
        // Binary: 80-byte header, uint32 count, 50 bytes per triangle. An ASCII
        // file starts with "solid" but so may a binary header — the size check
        // decides.
        if data.count >= 84 {
            let n = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self) }
            if data.count == 84 + Int(n) * 50 { return parseBinary(data, count: Int(n)) }
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii),
              text.lowercased().hasPrefix("solid") else { throw ModelFileError.unreadable }
        return parseASCII(text)
    }

    nonisolated private static func parseBinary(_ data: Data, count: Int) -> TriMesh {
        var mesh = TriMesh()
        mesh.vertices.reserveCapacity(count * 3)
        data.withUnsafeBytes { raw in
            var off = 84
            var ticker = ProgressTicker()
            for i in 0..<count {
                if i & 0x3FFF == 0 { ticker.tick(Double(i) / Double(max(count, 1))) }
                off += 12                                  // normal — recomputed anyway
                for _ in 0..<3 {
                    let x = raw.loadUnaligned(fromByteOffset: off, as: Float.self)
                    let y = raw.loadUnaligned(fromByteOffset: off + 4, as: Float.self)
                    let z = raw.loadUnaligned(fromByteOffset: off + 8, as: Float.self)
                    mesh.vertices.append(SIMD3(x, y, z))
                    off += 12
                }
                off += 2                                   // attribute byte count
            }
        }
        return mesh
    }

    nonisolated private static func parseASCII(_ text: String) -> TriMesh {
        var mesh = TriMesh()
        let lines = text.split(whereSeparator: \.isNewline)
        var ticker = ProgressTicker()
        for (i, line) in lines.enumerated() {
            if i & 0x7FFF == 0 { ticker.tick(Double(i) / Double(max(lines.count, 1))) }
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("vertex") else { continue }
            let p = t.split(separator: " ", omittingEmptySubsequences: true)
            guard p.count >= 4, let x = Float(p[1]), let y = Float(p[2]), let z = Float(p[3]) else { continue }
            mesh.vertices.append(SIMD3(x, y, z))
        }
        mesh.vertices.removeLast(mesh.vertices.count % 3)
        return mesh
    }
}

// MARK: Bed sizes (mm) — what the model sits on

struct BedSize {
    var x: Float, y: Float, z: Float

    /// The printable area. Klipper only knows its axis travel (larger than the
    /// bed), so this is the type default, or what the user entered in the
    /// slicer tab; stage 2 takes it from the Orca printer profile.
    static func `for`(_ config: PrinterConfig) -> BedSize {
        // The U1 is one machine with one bed — 270 × 270 × 270 from Snapmaker's
        // own profile (printable_area 0.5…270.5). Not editable.
        if config.type == .snapmakerU1 { return `for`(.snapmakerU1) }
        if let s = UserDefaults.standard.array(forKey: "bed_size_\(config.name)") as? [Double], s.count >= 3,
           s[0] > 10, s[1] > 10, s[2] > 10 {
            return BedSize(x: Float(s[0]), y: Float(s[1]), z: Float(s[2]))
        }
        return `for`(config.type)
    }
    static func save(_ b: BedSize, for config: PrinterConfig) {
        UserDefaults.standard.set([Double(b.x), Double(b.y), Double(b.z)], forKey: "bed_size_\(config.name)")
    }
    /// Axis travel as reported by Klipper, if the printer has been online.
    static func travel(for config: PrinterConfig) -> BedSize? {
        guard let s = UserDefaults.standard.array(forKey: "axis_travel_\(config.name)") as? [Double], s.count >= 3 else { return nil }
        return BedSize(x: Float(s[0]), y: Float(s[1]), z: Float(s[2]))
    }

    static func `for`(_ type: PrinterConfig.PrinterType) -> BedSize {
        switch type {
        case .snapmakerU1: return BedSize(x: 270, y: 270, z: 270)
        case .singleNozzle: return BedSize(x: 220, y: 220, z: 250)
        }
    }
}

// MARK: Placement of one object

/// The things that can be painted on an object, as in Orca: colour (which
/// head prints a face), fuzzy skin and supports (enforcers / blockers).
enum PaintLayer: Hashable { case color, fuzzy, support }

/// Painted support, Orca's EnforcerBlockerType: 1 = support here, 2 = none here.
enum SupportPaint {
    static let enforcer: UInt8 = 1
    static let blocker: UInt8 = 2
}

/// A height range of the whole plate printed with another head — Orca's
/// height range modifier with its own extruder (sent per object as
/// layer_config_ranges). Heights in mm above the bed.
struct LayerBand: Codable, Equatable, Identifiable {
    var id = UUID()
    var head: Int
    var from: Float
    var to: Float
}

/// Orca's volume types. Everything but `.part` belongs to the part it
/// overlaps and is sliced as one of that part's volumes (Connect 1.8.1).
enum PartRole: String, Codable, CaseIterable, Identifiable {
    case part, positive, negative, modifier, blocker, enforcer
    var id: String { rawValue }
    /// model_settings.config `subtype`.
    var orcaSubtype: String {
        switch self {
        case .part, .positive: return "normal_part"
        case .negative: return "negative_part"
        case .modifier: return "modifier_part"
        case .blocker: return "support_blocker"
        case .enforcer: return "support_enforcer"
        }
    }
    var icon: String {
        switch self {
        case .part: return "cube.fill"
        case .positive: return "plus.square"
        case .negative: return "minus.square"
        case .modifier: return "slider.horizontal.below.square.filled.and.square"
        case .blocker: return "nosign"
        case .enforcer: return "checkmark.shield"
        }
    }
    var colour: UIColor {
        switch self {
        case .part: return .systemGray
        case .positive: return .systemBlue
        case .negative: return .systemRed
        case .modifier: return .systemYellow
        case .blocker: return .systemPink
        case .enforcer: return .systemGreen
        }
    }
    var title: String {
        switch self {
        case .part: return lz(en: "Object", de: "Objekt", fr: "Objet", es: "Objeto", pt: "Objeto", it: "Oggetto", zh: "对象", tr: "Nesne", ru: "Объект", pl: "Obiekt")
        case .positive: return lz(en: "Positive", de: "Positiv", fr: "Positif", es: "Positiva", pt: "Positiva", it: "Positiva", zh: "正零件", tr: "Pozitif", ru: "Позитив", pl: "Pozytyw")
        case .negative: return lz(en: "Negative", de: "Negativ", fr: "Négatif", es: "Negativa", pt: "Negativa", it: "Negativa", zh: "负零件", tr: "Negatif", ru: "Негатив", pl: "Negatyw")
        case .modifier: return lz(en: "Modifier", de: "Modifier", fr: "Modificateur", es: "Modificador", pt: "Modificador", it: "Modificatore", zh: "修改器", tr: "Değiştirici", ru: "Модификатор", pl: "Modyfikator")
        case .blocker: return lz(en: "No support", de: "Kein Support", fr: "Sans support", es: "Sin soporte", pt: "Sem suporte", it: "Niente supporto", zh: "禁止支撑", tr: "Destek yok", ru: "Без поддержки", pl: "Bez podpór")
        case .enforcer: return lz(en: "Support here", de: "Support hier", fr: "Support ici", es: "Soporte aquí", pt: "Suporte aqui", it: "Supporto qui", zh: "强制支撑", tr: "Destek burada", ru: "Поддержка здесь", pl: "Podpory tutaj")
        }
    }
}

/// One object's placement: rotation and scale about its own centre, then a
/// position on the bed. Recomputed into one matrix for the slicer.
final class ModelPlacement: ObservableObject, Identifiable {
    let id = UUID()
    @Published var rotation = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1))
    /// Scale along the object's own axes — all equal unless the lock in the
    /// size panel is open. Scaling in object space keeps the shape when the
    /// object is turned afterwards.
    @Published var scale = SIMD3<Float>(repeating: 1)
    @Published var offset = SIMD2<Float>(0, 0)       // XY shift from bed centre
    /// How far the object is lowered into the bed (mm). What ends up below
    /// the bed is cut off when slicing — a flat face to stand on.
    @Published var sink: Float = 0
    /// The depth slider is being dragged: the 3D view only moves the object
    /// (no mesh rebuild per step) and the contact area keeps its last value;
    /// both catch up when the finger lifts.
    @Published var sinkLive = false
    private var contactDepth: Float = -1
    private var contactValue: Float = 0
    /// `contactArea()` for the panel: one mesh pass per depth, none while
    /// the slider moves.
    func contactAreaCached() -> Float {
        if sinkLive || contactDepth == sink { return contactValue }
        contactValue = contactArea(); contactDepth = sink
        return contactValue
    }
    /// What the object is to the slicer: a printed part, or a volume that
    /// acts on the part it overlaps — a hole (negative part), a modifier with
    /// its own settings, or a support blocker/enforcer (Orca's volume types).
    @Published var role: PartRole = .part
    /// A modifier's settings (Orca keys and spellings), e.g.
    /// sparse_infill_density = "100%", wall_loops = "4", extruder = "2".
    @Published var modifier: [String: String] = [:]
    var isVolume: Bool { role != .part }
    /// Which head prints this object (1-based, U1 only).
    @Published var extruder: Int = 1
    /// Colour mixing with a second head (U1, Connect 1.5): nil = one head.
    @Published var mix: ObjectMix? = nil
    /// A colour gradient over the height (any two colours); nil = none.
    @Published var ramp: ColourRamp? = nil
    /// The object's own process settings; nil = the general ones.
    @Published var settings: QuickSettings? = nil
    /// Colour painting (heads per face, with Orca-style subdivision); nil
    /// until the first fill or brush stroke.
    private(set) var selector: PaintSelector? = nil
    /// Painted fuzzy skin — Orca's second painting on the same triangles
    /// (state 1 = fuzzy), written as paint_fuzzy_skin. With "Fuzzy Skin:
    /// Painted only" Orca roughens exactly these faces.
    private(set) var fuzzySelector: PaintSelector? = nil
    /// Painted supports (state 1 = enforcer, 2 = blocker), written as
    /// paint_supports — Orca's support painting on the same triangles.
    private(set) var supportSelector: PaintSelector? = nil
    @Published private(set) var paintedHeads: Set<Int> = []
    /// Painted mixed colours: states 5… (slot = state − 5 in the plate's
    /// `paintMixes`).
    @Published private(set) var paintedMixes: Set<Int> = []
    @Published private(set) var hasFuzzy = false
    /// Painted support enforcers / blockers on this object.
    @Published private(set) var hasEnforcers = false
    @Published private(set) var hasBlockers = false
    var hasSupportPaint: Bool { hasEnforcers || hasBlockers }
    private(set) var paintVersion = 0
    /// One entry per fill, brush stroke or clear: the touched subtrees as
    /// they were — one history per painting.
    private var undoStacks: [PaintLayer: [[Int32: PaintSelector.Snap]]] = [:]
    @Published private(set) var undoCounts: [PaintLayer: Int] = [:]
    func undoCount(_ layer: PaintLayer = .color) -> Int { undoCounts[layer] ?? 0 }
    private var strokeOpen = false
    let mesh: TriMesh
    var bed: BedSize
    /// Centre of the raw mesh; rotation and scale pivot here.
    let pivot: SIMD3<Float>
    var name: String { mesh.name }

    init(mesh: TriMesh, bed: BedSize) {
        self.mesh = mesh
        self.bed = bed
        let b = mesh.bounds
        pivot = (b.min + b.max) / 2
    }

    /// Full transform in bed coordinates: origin at the bed's front-left
    /// corner, Z up, model resting on Z = 0.
    var matrix: simd_float4x4 { matrix(offset: offset) }

    // The placement without the XY shift and its bounds, computed once per
    // rotation/scale. Everything else (bounds, fit check, drag, brush) is then
    // a few floats instead of a pass over the whole mesh — which made every
    // SwiftUI update crawl on big models.
    private var cacheRotation = simd_quatf(vector: SIMD4(repeating: .nan))
    private var cacheScale = SIMD3<Float>(repeating: .nan)
    private var cacheBase = matrix_identity_float4x4
    private var cacheBounds: (min: SIMD3<Float>, max: SIMD3<Float>) = (.zero, .zero)

    private func base() -> (simd_float4x4, (min: SIMD3<Float>, max: SIMD3<Float>)) {
        if cacheScale == scale, cacheRotation.vector == rotation.vector { return (cacheBase, cacheBounds) }
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(-pivot, 1)                                     // centre at origin
        let rs = simd_float4x4(rotation) * simd_float4x4(diagonal: SIMD4(scale.x, scale.y, scale.z, 1))
        m = rs * m
        // Bounds of the rotated, scaled mesh in one pass without a copy.
        let c0 = m.columns.0, c1 = m.columns.1, c2 = m.columns.2, c3 = m.columns.3
        var lo = SIMD4<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD4<Float>(repeating: -.greatestFiniteMagnitude)
        for v in mesh.vertices {
            let p = c0 * v.x + c1 * v.y + c2 * v.z + c3
            lo = simd_min(lo, p); hi = simd_max(hi, p)
        }
        if mesh.vertices.isEmpty { lo = .zero; hi = .zero }
        // Drop onto the bed and move to the bed centre.
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4(bed.x / 2 - (lo.x + hi.x) / 2, bed.y / 2 - (lo.y + hi.y) / 2, -lo.z, 1)
        cacheBase = t * m
        let shift = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        cacheBounds = (SIMD3(lo.x, lo.y, lo.z) + shift, SIMD3(hi.x, hi.y, hi.z) + shift)
        cacheRotation = rotation; cacheScale = scale
        return (cacheBase, cacheBounds)
    }

    /// Rotation, scale, drop onto the bed and centre — the XY shift is a
    /// separate, cheap translation so dragging never rebuilds geometry.
    func matrix(offset o: SIMD2<Float>) -> simd_float4x4 {
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4(o.x, o.y, 0, 1)
        return t * base().0
    }

    var placed: TriMesh { mesh.transformed(matrix) }
    var placedBounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        let b = base().1
        let s = SIMD3<Float>(offset.x, offset.y, 0)
        return (b.min + s, b.max + s)
    }

    var fitsBed: Bool {
        let b = placedBounds
        return b.min.x >= -0.01 && b.min.y >= -0.01 && b.max.x <= bed.x + 0.01 && b.max.y <= bed.y + 0.01 && b.max.z - sink <= bed.z + 0.01
    }

    /// The deepest the object may go: half a millimetre of it must stay.
    var maxSink: Float { max(0, placedSize.z - 0.5) }

    /// Area the object stands on at the current depth (mm²). Straight from
    /// the triangles, no copy of the mesh: each one crossing the plane adds
    /// its piece of the outline.
    func contactArea(at depth: Float? = nil) -> Float {
        let z = depth ?? sink
        let m = matrix(offset: .zero)
        let c0 = m.columns.0, c1 = m.columns.1, c2 = m.columns.2, c3 = m.columns.3
        let v = mesh.vertices
        var s: Double = 0
        var i = 0
        while i + 2 < v.count {
            @inline(__always) func w(_ u: SIMD3<Float>) -> SIMD3<Float> { let q = c0 * u.x + c1 * u.y + c2 * u.z + c3; return SIMD3(q.x, q.y, q.z) }
            let p = (w(v[i]), w(v[i + 1]), w(v[i + 2]))
            @inline(__always) func at(_ k: Int) -> SIMD3<Float> { k == 0 ? p.0 : (k == 1 ? p.1 : p.2) }
            var down: SIMD3<Float>? = nil, up: SIMD3<Float>? = nil
            for k in 0..<3 {
                let a = at(k), b = at((k + 1) % 3)
                let ia = a.z > z, ib = b.z > z
                guard ia != ib else { continue }
                let x = a + (b - a) * ((z - a.z) / (b.z - a.z))
                if ia { down = x } else { up = x }
            }
            if let d = down, let u = up { s += Double(d.x) * Double(u.y) - Double(u.x) * Double(d.y) }
            i += 3
        }
        return abs(Float(s / 2))
    }

    /// What goes to the slicer: the mesh with its transform and painting —
    /// or, when lowered into the bed, the part above it, cut and closed on
    /// the phone. OrcaSlicer would lift a sunk object back onto the bed
    /// (tested), so the cut cannot be left to it. The painting follows the
    /// pieces: whole triangles keep theirs, cut ones keep a single head, the
    /// new bottom face gets the object's own.
    func printedPart() -> (mesh: TriMesh, transform: simd_float4x4, paint: [Int: String], fuzzy: [Int: String], supports: [Int: String]) {
        let paint = paintStrings, fuzzy = fuzzyStrings, supports = supportStrings
        guard sink > 0.001 else { return (mesh, matrix, paint, fuzzy, supports) }
        var world = matrix
        world.columns.3.z -= sink
        let c0 = world.columns.0, c1 = world.columns.1, c2 = world.columns.2, c3 = world.columns.3
        let soup = mesh.vertices.map { v -> SIMD3<Float> in let q = c0 * v.x + c1 * v.y + c2 * v.z + c3; return SIMD3(q.x, q.y, q.z) }
        let cut = ScanMesh.cutAtBed(soup)
        var m = TriMesh()
        m.vertices = cut.vertices
        m.name = mesh.name
        func remap(_ strings: [Int: String], _ sel: PaintSelector?) -> [Int: String] {
            var out: [Int: String] = [:]
            for (j, src) in cut.source.enumerated() where src >= 0 {
                guard let str = strings[Int(src)] else { continue }
                if !cut.clipped[j] || !(sel?.isSplit(original: Int(src)) ?? false) { out[j] = str }
            }
            return out
        }
        return (m, matrix_identity_float4x4, remap(paint, selector), remap(fuzzy, fuzzySelector), remap(supports, supportSelector))
    }

    /// A volume's shape in bed coordinates as it is shown — raised or
    /// lowered by `sink` (negative = above the bed), never cut at the bed.
    func worldVertices() -> [SIMD3<Float>] {
        var world = matrix
        world.columns.3.z -= sink
        let c0 = world.columns.0, c1 = world.columns.1, c2 = world.columns.2, c3 = world.columns.3
        return mesh.vertices.map { v in let q = c0 * v.x + c1 * v.y + c2 * v.z + c3; return SIMD3(q.x, q.y, q.z) }
    }

    /// Size of the placed object along the bed axes.
    var placedSize: SIMD3<Float> { let b = placedBounds; return b.max - b.min }

    // Size the object would have at 100 % with its current rotation — the
    // reference for the percent fields, one mesh pass per rotation.
    private var cacheUnitRotation = simd_quatf(vector: SIMD4(repeating: .nan))
    private var cacheUnitSize = SIMD3<Float>(repeating: 1)
    var unitSize: SIMD3<Float> {
        if cacheUnitRotation.vector == rotation.vector { return cacheUnitSize }
        let r = simd_float3x3(rotation)
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for v in mesh.vertices { let p = r * v; lo = simd_min(lo, p); hi = simd_max(hi, p) }
        cacheUnitSize = mesh.vertices.isEmpty ? SIMD3(repeating: 1) : simd_max(hi - lo, SIMD3(repeating: 1e-4))
        cacheUnitRotation = rotation
        return cacheUnitSize
    }

    /// Scale so the placed size along one bed axis (0 = X, 1 = Y, 2 = Z)
    /// becomes `mm`: the whole object uniformly, or — with the lock open —
    /// only along that axis. The object axis lying closest to the bed axis
    /// is stretched; for a tilted object a few passes home in on the size.
    func setPlacedSize(axis: Int, mm target: Float, uniform: Bool) {
        guard target > 0.05 else { return }
        let cur = placedSize[axis]
        guard cur > 1e-4 else { return }
        if uniform {
            scale = simd_max(scale * (target / cur), SIMD3(repeating: 0.001))
            return
        }
        let r = simd_float3x3(rotation)
        let share = SIMD3(abs(r.columns.0[axis]), abs(r.columns.1[axis]), abs(r.columns.2[axis]))
        var j = 0
        if share.y > share[j] { j = 1 }
        if share.z > share[j] { j = 2 }
        for _ in 0..<8 {
            let now = placedSize[axis]
            if abs(now - target) < 0.01 { break }
            scale[j] = max(0.001, scale[j] * target / now)
        }
    }

    func rotate(axis: SIMD3<Float>, degrees: Float) {
        let q = simd_quatf(angle: degrees * .pi / 180, axis: simd_normalize(axis))
        rotation = simd_normalize(q * rotation)
    }

    /// Turn the model so the face with this (placed-space) normal points
    /// straight down — Orca's "lay on face".
    func layOnFace(normal n: SIMD3<Float>) {
        let from = simd_normalize(n), to = SIMD3<Float>(0, 0, -1)
        let d = simd_dot(from, to)
        if d > 0.9999 { return }
        let q: simd_quatf
        if d < -0.9999 {
            q = simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0))
        } else {
            q = simd_normalize(simd_quatf(angle: acos(d), axis: simd_normalize(simd_cross(from, to))))
        }
        rotation = simd_normalize(q * rotation)
    }

    func reset() { rotation = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1)); scale = SIMD3(repeating: 1); offset = .zero; sink = 0 }

    // MARK: smallest footprint

    /// Turns the object about the vertical axis so the rectangle around its
    /// outline seen from above is as small as possible (minimum-area bounding
    /// rectangle: one side of it always lies along an edge of the convex
    /// hull), then puts the long side along X.
    func turnToSmallestFootprint() {
        let (m, _) = base()
        let c0 = m.columns.0, c1 = m.columns.1, c2 = m.columns.2, c3 = m.columns.3
        // Outline at 0.5 mm: per column of the grid only the front- and
        // backmost point — the hull of those is the hull of the object.
        let cell: Float = 0.5
        var lo: [Int: Float] = [:], hi: [Int: Float] = [:]
        for v in mesh.vertices {
            let p = c0 * v.x + c1 * v.y + c2 * v.z + c3
            guard p.x.isFinite, p.y.isFinite else { continue }
            let k = Int((p.x / cell).rounded(.down))
            lo[k] = min(lo[k] ?? .greatestFiniteMagnitude, p.y)
            hi[k] = max(hi[k] ?? -.greatestFiniteMagnitude, p.y)
        }
        var pts: [SIMD2<Float>] = []
        for (k, y) in lo { let x = (Float(k) + 0.5) * cell; pts.append(SIMD2(x, y)); pts.append(SIMD2(x, hi[k] ?? y)) }
        let hull = Self.convexHull(pts)
        guard hull.count >= 3 else { return }
        func extent(_ a: Float) -> (w: Float, d: Float) {
            let ca = cos(a), sa = sin(a)
            var x0 = Float.greatestFiniteMagnitude, x1 = -Float.greatestFiniteMagnitude, y0 = x0, y1 = x1
            for p in hull {
                let x = p.x * ca - p.y * sa, y = p.x * sa + p.y * ca
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
            return (x1 - x0, y1 - y0)
        }
        let now = extent(0)
        var best: (a: Float, area: Float) = (0, now.w * now.d)
        for i in 0..<hull.count {
            let e = hull[(i + 1) % hull.count] - hull[i]
            guard simd_length(e) > 1e-4 else { continue }
            let a = -atan2(e.y, e.x)                       // turns this edge onto the X axis
            let r = extent(a)
            if r.w * r.d < best.area - 1e-3 { best = (a, r.w * r.d) }
        }
        var angle = best.a
        // Only worth a turn when it really saves room (more than 1 %).
        if best.area > now.w * now.d * 0.99 { angle = 0 }
        let r = extent(angle)
        if r.d > r.w + 0.01 { angle += .pi / 2 }
        // Smallest equivalent turn, so nothing flips around for no reason.
        while angle > .pi / 2 + 1e-4 { angle -= .pi }
        while angle < -.pi / 2 - 1e-4 { angle += .pi }
        guard abs(angle) > 1e-3 else { return }
        rotation = simd_normalize(simd_quatf(angle: angle, axis: SIMD3(0, 0, 1)) * rotation)
    }

    /// Andrew's monotone chain, counter-clockwise.
    private static func convexHull(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let p = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard p.count > 2 else { return p }
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [SIMD2<Float>] = [], upper: [SIMD2<Float>] = []
        for q in p {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }
            lower.append(q)
        }
        for q in p.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }
            upper.append(q)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }

    // MARK: footprint

    // The placed object seen from above as occupied 1 mm cells (without the
    // XY shift), computed once per rotation/scale. The prime tower is checked
    // against this instead of the bounding box, so it may stand in a hole of
    // an object — Orca slices that without complaint.
    private static let fpCell: Float = 1
    private var fpRotation = simd_quatf(vector: SIMD4(repeating: .nan))
    private var fpScale = SIMD3<Float>(repeating: .nan)
    private var fpOrigin = SIMD2<Float>(0, 0)
    private var fpWidth = 0, fpHeight = 0
    private var fpCells: [Bool] = []

    private func footprint() -> (origin: SIMD2<Float>, w: Int, h: Int, cells: [Bool]) {
        if fpScale == scale, fpRotation.vector == rotation.vector { return (fpOrigin, fpWidth, fpHeight, fpCells) }
        let (m, b) = base()
        let cell = Self.fpCell
        let origin = SIMD2(floor(b.min.x / cell) * cell, floor(b.min.y / cell) * cell)
        let w = max(1, Int(ceil((b.max.x - origin.x) / cell)) + 1)
        let h = max(1, Int(ceil((b.max.y - origin.y) / cell)) + 1)
        var cells = [Bool](repeating: false, count: w * h)
        let c0 = m.columns.0, c1 = m.columns.1, c2 = m.columns.2, c3 = m.columns.3
        @inline(__always) func place(_ v: SIMD3<Float>) -> SIMD2<Float> { let p = c0 * v.x + c1 * v.y + c2 * v.z + c3; return SIMD2(p.x, p.y) }
        let verts = mesh.vertices
        var i = 0
        while i + 2 < verts.count {
            Self.rasterize(place(verts[i]), place(verts[i + 1]), place(verts[i + 2]), origin: origin, cell: cell, w: w, h: h, into: &cells)
            i += 3
        }
        fpRotation = rotation; fpScale = scale; fpOrigin = origin; fpWidth = w; fpHeight = h; fpCells = cells
        return (origin, w, h, cells)
    }

    /// Marks the cells a triangle covers: tiny triangles by their box, big
    /// ones cell by cell with a separating-axis test against the square.
    private static func rasterize(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, origin: SIMD2<Float>, cell: Float,
                                  w: Int, h: Int, into cells: inout [Bool]) {
        let lo = simd_min(simd_min(a, b), c), hi = simd_max(simd_max(a, b), c)
        guard lo.x.isFinite, lo.y.isFinite, hi.x.isFinite, hi.y.isFinite else { return }
        let x0 = max(0, Int((lo.x - origin.x) / cell)), x1 = min(w - 1, Int((hi.x - origin.x) / cell))
        let y0 = max(0, Int((lo.y - origin.y) / cell)), y1 = min(h - 1, Int((hi.y - origin.y) / cell))
        if x1 < x0 || y1 < y0 { return }
        if (x1 - x0 + 1) * (y1 - y0 + 1) <= 4 {
            for y in y0...y1 { for x in x0...x1 { cells[y * w + x] = true } }
            return
        }
        // Triangle edge normals and the triangle's extent along each.
        let n0 = SIMD2(-(b.y - a.y), b.x - a.x), n1 = SIMD2(-(c.y - b.y), c.x - b.x), n2 = SIMD2(-(a.y - c.y), a.x - c.x)
        let t0 = (min(simd_dot(n0, a), simd_dot(n0, c)), max(simd_dot(n0, a), simd_dot(n0, c)))
        let t1 = (min(simd_dot(n1, b), simd_dot(n1, a)), max(simd_dot(n1, b), simd_dot(n1, a)))
        let t2 = (min(simd_dot(n2, c), simd_dot(n2, b)), max(simd_dot(n2, c), simd_dot(n2, b)))
        @inline(__always) func separated(_ n: SIMD2<Float>, _ t: (Float, Float), _ sx: Float, _ sy: Float) -> Bool {
            let p0 = simd_dot(n, SIMD2(sx, sy)), p1 = simd_dot(n, SIMD2(sx + cell, sy))
            let p2 = simd_dot(n, SIMD2(sx, sy + cell)), p3 = simd_dot(n, SIMD2(sx + cell, sy + cell))
            let smin = min(min(p0, p1), min(p2, p3)), smax = max(max(p0, p1), max(p2, p3))
            return smax < t.0 || smin > t.1
        }
        for y in y0...y1 {
            let sy = origin.y + Float(y) * cell
            for x in x0...x1 {
                let sx = origin.x + Float(x) * cell
                if separated(n0, t0, sx, sy) || separated(n1, t1, sx, sy) || separated(n2, t2, sx, sy) { continue }
                cells[y * w + x] = true
            }
        }
    }

    /// Does the object's real footprint touch this rectangle (bed coordinates)?
    /// How many 1 mm cells of the footprint lie in the rectangle.
    func footprintOverlapCount(min rmin: SIMD2<Float>, max rmax: SIMD2<Float>) -> Int {
        let fp = footprint()
        let cell = Self.fpCell
        let lo = rmin - offset - fp.origin, hi = rmax - offset - fp.origin
        guard hi.x >= 0, hi.y >= 0, lo.x <= Float(fp.w) * cell, lo.y <= Float(fp.h) * cell else { return 0 }
        let x0 = max(0, Int(floor(lo.x / cell))), x1 = min(fp.w - 1, Int(floor(hi.x / cell)))
        let y0 = max(0, Int(floor(lo.y / cell))), y1 = min(fp.h - 1, Int(floor(hi.y / cell)))
        if x1 < x0 || y1 < y0 { return 0 }
        var n = 0
        for y in y0...y1 { for x in x0...x1 where fp.cells[y * fp.w + x] { n += 1 } }
        return n
    }

    func footprintOverlaps(min rmin: SIMD2<Float>, max rmax: SIMD2<Float>) -> Bool {
        let fp = footprint()
        let cell = Self.fpCell
        let lo = rmin - offset - fp.origin, hi = rmax - offset - fp.origin
        guard hi.x >= 0, hi.y >= 0, lo.x <= Float(fp.w) * cell, lo.y <= Float(fp.h) * cell else { return false }
        let x0 = max(0, Int(floor(lo.x / cell))), x1 = min(fp.w - 1, Int(floor(hi.x / cell)))
        let y0 = max(0, Int(floor(lo.y / cell))), y1 = min(fp.h - 1, Int(floor(hi.y / cell)))
        if x1 < x0 || y1 < y0 { return false }
        for y in y0...y1 {
            for x in x0...x1 where fp.cells[y * fp.w + x] { return true }
        }
        return false
    }

    // MARK: painting

    private func selector(_ layer: PaintLayer) -> PaintSelector? {
        switch layer { case .color: selector; case .fuzzy: fuzzySelector; case .support: supportSelector }
    }
    func paintSelector(_ layer: PaintLayer) -> PaintSelector? { selector(layer) }
    /// Original triangles the last fill changed — drawn at once as an overlay.
    private(set) var lastChanged: Set<Int32> = []
    /// Original triangles the running brush stroke has changed.
    var strokeTouched: Set<Int32> { selector(strokeLayer)?.strokeTouched ?? [] }

    private func selectorOrCreate(_ layer: PaintLayer = .color) -> PaintSelector {
        if let s = selector(layer) { return s }
        let s = PaintSelector(raw: mesh.vertices)
        switch layer { case .color: selector = s; case .fuzzy: fuzzySelector = s; case .support: supportSelector = s }
        return s
    }

    /// Orca's paint_color strings per original triangle, for the slicer.
    var paintStrings: [Int: String] { selector?.serialize() ?? [:] }
    /// Orca's paint_fuzzy_skin strings per original triangle.
    var fuzzyStrings: [Int: String] { fuzzySelector?.serialize() ?? [:] }
    /// Orca's paint_supports strings per original triangle.
    var supportStrings: [Int: String] { supportSelector?.serialize() ?? [:] }

    /// Colour: the head (the object's own one erases). Fuzzy skin: anything
    /// above 0 paints it, 0 erases.
    private func state(for head: Int, _ layer: PaintLayer) -> UInt8 {
        if layer == .fuzzy { return head > 0 ? 1 : 0 }
        // Support: the brush passes the state itself (1 enforcer, 2 blocker, 0 erase).
        if layer == .support { return UInt8(max(0, min(2, head))) }
        // A mixed colour (state 5…) paints as it is; a head 1…4.
        if head >= PaintMix.firstState { return UInt8(min(head, PaintMix.firstState + PaintMix.maxSlots - 1)) }
        return head == extruder ? 0 : UInt8(max(1, min(4, head)))
    }

    /// The whole object in one colour value: a mixed colour (state 5…) is
    /// painted over every face; undo brings the earlier painting back.
    func paintWhole(state: Int) {
        let sel = selectorOrCreate(.color)
        sel.beginAction()
        sel.fillAll(state: UInt8(max(0, min(state, PaintMix.firstState + PaintMix.maxSlots - 1))))
        push(sel.endAction(), .color)
        lastFill = nil
        paintChanged()
    }

    /// The mixed colour the whole object carries, if it is one.
    var wholeMix: Int? {
        guard !paintedMixes.isEmpty, let s = selector?.uniformState, Int(s) >= PaintMix.firstState else { return nil }
        return Int(s)
    }

    /// Does the colour painting use this state — now, or in a step that
    /// undo could bring back? A mixed-colour slot is only given a new recipe
    /// when no face could ever show the old one again.
    func mentions(state: Int) -> Bool {
        if selector?.usedStates.contains(state) ?? false { return true }
        func inSnap(_ s: PaintSelector.Snap) -> Bool { Int(s.state) == state || s.children.contains(where: inSnap) }
        for step in undoStacks[.color] ?? [] where step.values.contains(where: inSnap) { return true }
        return false
    }

    /// Fills the face (or the rounding) the tap landed on with `head`;
    /// `angle` is how far a neighbouring facet may tilt and still belong to it.
    /// Painting with the object's own head is the eraser.
    func fill(from tri: Int, head: Int, angle: Float = 5, layer: PaintLayer = .color) {
        let sel = selectorOrCreate(layer)
        sel.beginAction()
        sel.fill(from: tri, state: state(for: head, layer), angle: angle)
        let snaps = sel.endAction()
        push(snaps, layer)
        lastChanged = Set(snaps.keys)
        lastFill = snaps.isEmpty ? nil : (tri, head, layer)
        paintChanged()
    }

    /// The last fill, so moving the angle slider can redo it right away
    /// instead of making people undo and tap again.
    private(set) var lastFill: (tri: Int, head: Int, layer: PaintLayer)? = nil

    /// Runs the last fill again with a different angle.
    func refill(angle: Float) {
        guard let f = lastFill, let sel = selector(f.layer), let snaps = undoStacks[f.layer]?.popLast() else { return }
        sel.restore(snaps)
        undoCounts[f.layer] = undoStacks[f.layer]?.count ?? 0
        fill(from: f.tri, head: f.head, angle: angle, layer: f.layer)
    }

    /// The painting as saved with the project, and the way back in.
    var paintSnapshot: [Int32: PaintSelector.Snap] { selector?.fullSnapshot() ?? [:] }
    var fuzzySnapshot: [Int32: PaintSelector.Snap] { fuzzySelector?.fullSnapshot() ?? [:] }
    var supportSnapshot: [Int32: PaintSelector.Snap] { supportSelector?.fullSnapshot() ?? [:] }

    func restorePaint(_ snaps: [Int32: PaintSelector.Snap], layer: PaintLayer = .color) {
        guard !snaps.isEmpty else { return }
        let sel = selectorOrCreate(layer)
        sel.restore(snaps)
        undoStacks[layer] = []; undoCounts[layer] = 0
        paintChanged()
    }

    private func push(_ snaps: [Int32: PaintSelector.Snap], _ layer: PaintLayer) {
        guard !snaps.isEmpty else { return }
        var st = undoStacks[layer] ?? []
        st.append(snaps)
        if st.count > 30 { st.removeFirst() }
        undoStacks[layer] = st
        undoCounts[layer] = st.count
    }

    /// Takes back the last fill, stroke or clear of that painting.
    func undoPaint(_ layer: PaintLayer = .color) {
        lastFill = nil
        guard let sel = selector(layer), let snaps = undoStacks[layer]?.popLast() else { return }
        sel.restore(snaps)
        undoCounts[layer] = undoStacks[layer]?.count ?? 0
        paintChanged()
    }

    var hasPaint: Bool { !(selector?.isEmpty ?? true) }
    func hasPaint(_ layer: PaintLayer) -> Bool { !(selector(layer)?.isEmpty ?? true) }

    /// One brush dab at a point on the placed object (bed coordinates, mm),
    /// seen along `viewDir`. The stroke publishes nothing until `endStroke`;
    /// the scene refreshes itself meanwhile.
    private var strokeLayer: PaintLayer = .color
    func dab(atBed p: SIMD3<Float>, radius: Float, viewDir: SIMD3<Float>, orig: Int, head: Int, layer: PaintLayer = .color) {
        lastFill = nil
        let sel = selectorOrCreate(layer)
        if !strokeOpen { sel.beginAction(); strokeOpen = true; strokeLayer = layer }
        let inv = matrix.inverse
        let c4 = inv * SIMD4<Float>(p, 1)
        let s = max((scale.x + scale.y + scale.z) / 3, 1e-4)
        let r = radius / s
        sel.edgeLimitSqr = pow(max(r / 5, 0.35 / s), 2)
        sel.dab(at: SIMD3(c4.x, c4.y, c4.z), radius: r, dir: simd_normalize(rotation.inverse.act(viewDir)),
                startOrig: orig, state: state(for: head, layer))
    }

    func endStroke() {
        let sel = selector(strokeLayer)
        sel?.finishStroke()
        if strokeOpen, let sel { push(sel.endAction(), strokeLayer); strokeOpen = false }
        paintChanged()
    }

    private func paintChanged() {
        paintVersion += 1
        let states = selector?.usedStates ?? []
        paintedHeads = Set(states.filter { $0 < PaintMix.firstState })
        paintedMixes = Set(states.filter { $0 >= PaintMix.firstState })
        hasFuzzy = !(fuzzySelector?.isEmpty ?? true)
        let sup = Set(supportSelector?.usedStates ?? [])
        hasEnforcers = sup.contains(Int(SupportPaint.enforcer))
        hasBlockers = sup.contains(Int(SupportPaint.blocker))
    }

    func clearPaint(_ layer: PaintLayer = .color) {
        lastFill = nil
        guard let sel = selector(layer), !sel.isEmpty else { return }
        sel.beginAction()
        sel.clearAll()
        push(sel.endAction(), layer)
        paintChanged()
    }

    /// All paintings, e.g. for Reset.
    func clearAllPaint() { clearPaint(.color); clearPaint(.fuzzy); clearPaint(.support) }

    /// Per-face overhang flags for the current placement: a face counts when
    /// it points down more than `threshold` degrees past horizontal, unless it
    /// lies on the bed.
    func overhangFlags(threshold: Float = 45) -> [Bool] {
        let m = matrix(offset: .zero)
        let c0 = m.columns.0, c1 = m.columns.1, c2 = m.columns.2, c3 = m.columns.3
        let v = mesh.vertices
        let limit = -sin(threshold * .pi / 180)
        var out = [Bool](repeating: false, count: v.count / 3)
        for i in 0..<out.count {
            let pa = c0 * v[i * 3].x + c1 * v[i * 3].y + c2 * v[i * 3].z + c3
            let pb = c0 * v[i * 3 + 1].x + c1 * v[i * 3 + 1].y + c2 * v[i * 3 + 1].z + c3
            let pc = c0 * v[i * 3 + 2].x + c1 * v[i * 3 + 2].y + c2 * v[i * 3 + 2].z + c3
            let a = SIMD3(pa.x, pa.y, pa.z), b = SIMD3(pb.x, pb.y, pb.z), c = SIMD3(pc.x, pc.y, pc.z)
            let n = simd_cross(b - a, c - a)
            let len = simd_length(n)
            guard len > 0 else { continue }
            let nz = n.z / len
            let onBed = a.z < 0.05 && b.z < 0.05 && c.z < 0.05
            out[i] = nz < limit && !onBed
        }
        return out
    }
}

// MARK: The plate — several objects, one selected

final class PlateModel: ObservableObject {
    @Published var objects: [ModelPlacement] = []
    /// The mixed colours painted on this plate: slot k = painted state 5 + k.
    @Published var paintMixes: [PaintMix] = []

    /// The slot for a mixed colour: the one it already has, else a removed
    /// one, else a new one. nil = all 14 slots taken (remove unused ones in
    /// the Mix tool). Mixes made but not used yet stay — they were made for a
    /// reason.
    func slot(for mix: PaintMix) -> Int? {
        guard mix.isValid else { return nil }
        if let i = paintMixes.firstIndex(of: mix) { return i }
        if let free = paintMixes.firstIndex(where: { !$0.isValid }) {
            paintMixes[free] = mix
            return free
        }
        guard paintMixes.count < PaintMix.maxSlots else { return nil }
        paintMixes.append(mix)
        return paintMixes.count - 1
    }

    /// A mixed colour (slot) used anywhere: painted (also in undo steps), a
    /// whole object, or a height band.
    func mixInUse(_ k: Int) -> Bool {
        let v = PaintMix.firstState + k
        return objects.contains { $0.mentions(state: v) || $0.ramp?.from == v || $0.ramp?.to == v } || layerBands.contains { $0.head == v }
    }

    /// Removes an unused mixed colour. Later slots keep their numbers.
    func removeMix(_ k: Int) {
        guard paintMixes.indices.contains(k), !mixInUse(k) else { return }
        paintMixes[k] = .free
        while let last = paintMixes.last, !last.isValid { paintMixes.removeLast() }
    }

    /// Mixed colours painted somewhere on the plate (slot indexes).
    var paintedMixSlots: Set<Int> {
        Set(objects.flatMap { $0.paintedMixes.map { $0 - PaintMix.firstState } }).filter { paintMixes[safe: $0]?.isValid ?? false }
    }

    /// Mixed colours the slice needs: painted ones and height bands in one.
    var usedMixSlots: Set<Int> {
        paintedMixSlots.union(activeBands.map { $0.head - PaintMix.firstState }.filter { paintMixes[safe: $0]?.isValid ?? false })
    }

    /// The heads a colour value prints with: itself, or a mix's heads.
    func heads(of v: Int) -> [Int] {
        v < PaintMix.firstState ? [v] : (paintMixes[safe: v - PaintMix.firstState]?.heads ?? [])
    }
    @Published var selectedID: UUID? = nil
    private(set) var bed: BedSize
    private var subs: [UUID: AnyCancellable] = [:]

    init(bed: BedSize) {
        self.bed = bed
        committed = snapshot()
        // Every change to the plate or an object passes through here; once
        // things have been still for a moment the state before counts as one
        // step — a slider drag or a drag on the bed is one undo, not hundreds.
        historySub = objectWillChange.sink { [weak self] _ in self?.scheduleCommit() }
    }

    // MARK: undo (one step per settled change)

    /// Everything a step can change, with the objects themselves kept alive
    /// so a removed one comes back with its mesh and painting.
    private struct PlateState {
        struct Obj { let o: ModelPlacement; let rotation: SIMD4<Float>; let scale: SIMD3<Float>; let offset: SIMD2<Float>; let sink: Float; let extruder: Int; let mix: ObjectMix?; let ramp: ColourRamp? }
        var objects: [Obj]
        var towerPos: SIMD2<Float>?
        var bands: [LayerBand]
        var pauses: [Float]
        func same(as other: PlateState) -> Bool {
            guard objects.count == other.objects.count, towerPos == other.towerPos, bands == other.bands, pauses == other.pauses else { return false }
            for (a, b) in zip(objects, other.objects) {
                if a.o !== b.o || a.rotation != b.rotation || a.scale != b.scale || a.offset != b.offset || a.sink != b.sink || a.extruder != b.extruder || a.mix != b.mix || a.ramp != b.ramp { return false }
            }
            return true
        }
    }
    private var history: [PlateState] = []
    private var committed: PlateState! = nil
    private var historySub: AnyCancellable? = nil
    private var pendingCommit: DispatchWorkItem? = nil
    private var restoring = false
    @Published private(set) var undoSteps = 0

    private func snapshot() -> PlateState {
        PlateState(objects: objects.map { .init(o: $0, rotation: $0.rotation.vector, scale: $0.scale, offset: $0.offset, sink: $0.sink, extruder: $0.extruder, mix: $0.mix, ramp: $0.ramp) },
                   towerPos: towerPos, bands: layerBands, pauses: pauseHeights)
    }

    private func scheduleCommit() {
        guard !restoring else { return }
        pendingCommit?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.commit() }
        pendingCommit = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    private func commit() {
        let now = snapshot()
        guard !now.same(as: committed) else { return }
        history.append(committed)
        if history.count > 50 { history.removeFirst() }
        committed = now
        undoSteps = history.count
    }

    /// Back one step.
    func undo() {
        pendingCommit?.cancel()
        commit()                                  // a change still settling counts first
        guard let prev = history.popLast() else { return }
        restoring = true
        for id in Set(objects.map(\.id)).subtracting(prev.objects.map(\.o.id)) { subs[id] = nil }
        for s in prev.objects {
            let o = s.o
            if subs[o.id] == nil { attach(o) }
            o.rotation = simd_quatf(vector: s.rotation)
            o.scale = s.scale
            o.offset = s.offset
            o.sink = s.sink
            o.extruder = s.extruder
            o.mix = s.mix
            o.ramp = s.ramp
        }
        objects = prev.objects.map(\.o)
        towerPos = prev.towerPos
        layerBands = prev.bands
        pauseHeights = prev.pauses
        if !objects.contains(where: { $0.id == selectedID }) { selectedID = objects.last?.id }
        committed = snapshot()
        undoSteps = history.count
        // Let the published changes of the restore pass before listening again.
        DispatchQueue.main.async { self.restoring = false }
    }

    /// A freshly opened plate starts without history.
    func resetHistory() {
        pendingCommit?.cancel()
        history.removeAll()
        committed = snapshot()
        undoSteps = 0
    }

    private func attach(_ p: ModelPlacement) {
        // Forward the object's changes so views observing the plate redraw.
        subs[p.id] = p.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Another printer was picked while the plate stayed: keep the objects and
    /// put them on the new bed rather than starting over.
    func setBed(_ b: BedSize) {
        guard b.x != bed.x || b.y != bed.y || b.z != bed.z else { return }
        bed = b
        for o in objects { o.bed = b }
        towerPos = nil            // the old spot belonged to the old bed
        arrange()
        objectWillChange.send()
    }

    var selected: ModelPlacement? { objects.first { $0.id == selectedID } }

    /// Objects prepared elsewhere (a saved plate, loaded in the background)
    /// go onto the plate as they are — no arranging, no history.
    func adopt(_ placements: [ModelPlacement]) {
        for p in placements {
            p.bed = bed
            attach(p)
            objects.append(p)
        }
        selectedID = objects.first?.id
        resetHistory()
    }

    /// `arrange: false` when a saved plate is rebuilt — its objects come with
    /// their own positions, which a re-arrange per added object would undo.
    /// A shape or text from the shape sheet; letters on a base come painted.
    func addShape(_ r: ShapeResult, on target: ModelPlacement? = nil) {
        // A positive part, hole or modifier sits on its part: centred on it,
        // at a height that does what one expects — a positive part on top
        // (raised text), text engraved from the top, other shapes in the
        // middle of the part's height (or from the bed up).
        if r.role != .part, let h = target ?? parts.first {
            let v = ModelPlacement(mesh: r.mesh, bed: bed)
            v.role = r.role
            v.extruder = h.extruder
            if r.role == .modifier { v.modifier = ["sparse_infill_density": "100%"] }
            let hb = h.placedBounds
            // Raised or engraved text wider than the part's top: shrunk to fit
            // (90 %), letter depth unchanged — overhanging letters would print in the air.
            if r.kind == .text, r.role == .positive || r.role == .negative {
                let room = SIMD2(hb.max.x - hb.min.x, hb.max.y - hb.min.y) * 0.9
                let f = min(1, min(room.x / max(0.1, v.placedSize.x), room.y / max(0.1, v.placedSize.y)))
                if f < 1 { v.scale.x *= f; v.scale.y *= f }
            }
            v.offset = SIMD2((hb.min.x + hb.max.x) / 2 - bed.x / 2, (hb.min.y + hb.max.y) / 2 - bed.y / 2)
            let top = hb.max.z - h.sink
            // A hole as tall as the part: 0.5 mm more at both ends, so it cuts
            // cleanly through instead of leaving a skin on the faces.
            if r.role == .negative, r.kind != .text, abs(v.placedSize.z - top) < 0.6 {
                v.scale.z *= (top + 1) / max(0.1, v.placedSize.z)
            }
            let height = v.placedSize.z
            let engraved = r.role == .negative && r.kind == .text && height < top
            if r.role == .positive {
                v.sink = -(top - 0.2)                             // 0.2 mm into the part: fused, no gap
            } else if engraved {
                v.sink = -(top - height + 0.2)                    // top 0.2 mm above the part: a clean cut
            } else if height < top {
                v.sink = -(top - height) / 2
            }
            attach(v)
            objects.append(v)
            selectedID = v.id
            return
        }
        add(r.mesh)
        guard !r.paint.isEmpty, let o = objects.last else { return }
        o.restorePaint(Dictionary(uniqueKeysWithValues: r.paint.map { ($0.key, PaintSelector.Snap(state: $0.value, splits: 0, special: 0, children: [])) }))
    }

    func add(_ mesh: TriMesh, arrange rearrange: Bool = true) {
        let p = ModelPlacement(mesh: mesh, bed: bed)
        attach(p)
        objects.append(p)
        selectedID = p.id
        if rearrange && objects.count > 1 { arrange() }
    }

    /// A second copy of an object with everything done to it — turn, size,
    /// sinking, head, own settings and both paintings — set down beside it.
    func duplicate(_ id: UUID) {
        guard let i = objects.firstIndex(where: { $0.id == id }) else { return }
        let src = objects[i]
        let p = ModelPlacement(mesh: src.mesh, bed: bed)
        p.rotation = src.rotation
        p.scale = src.scale
        p.sink = src.sink
        p.extruder = src.extruder
        p.role = src.role
        p.modifier = src.modifier
        p.mix = src.mix
        p.ramp = src.ramp
        p.settings = src.settings
        p.restorePaint(src.paintSnapshot, layer: .color)
        p.restorePaint(src.fuzzySnapshot, layer: .fuzzy)
        p.restorePaint(src.supportSnapshot, layer: .support)
        attach(p)
        objects.insert(p, at: i + 1)
        selectedID = p.id
        // Right beside the original if there is room, else pack the plate.
        let b = src.placedBounds
        let w = b.max.x - b.min.x, d = b.max.y - b.min.y, gap = Self.arrangeGap
        var others = objects.filter { $0.id != p.id }.map(\.placedBounds)
        if showsTower {
            let t = towerRect
            others.append((SIMD3(t.min.x - towerBrim, t.min.y - towerBrim, 0), SIMD3(t.max.x + towerBrim, t.max.y + towerBrim, 0)))
        }
        for step in [SIMD2<Float>(w + gap, 0), SIMD2(-(w + gap), 0), SIMD2(0, d + gap), SIMD2(0, -(d + gap))] {
            p.offset = src.offset + step
            let pb = p.placedBounds
            let free = !others.contains { o in
                pb.min.x < o.max.x + gap / 2 && pb.max.x > o.min.x - gap / 2 && pb.min.y < o.max.y + gap / 2 && pb.max.y > o.min.y - gap / 2
            }
            if p.fitsBed && free { return }
        }
        arrange()
    }

    func remove(_ id: UUID) {
        objects.removeAll { $0.id == id }
        subs[id] = nil
        if selectedID == id { selectedID = objects.last?.id }
    }

    /// Minimum distance between objects (mm), set in the Arrange panel.
    static var arrangeGap: Float {
        let v = UserDefaults.standard.double(forKey: "arrange_gap")
        return v > 0 ? Float(v) : 6
    }

    /// Arranging: the rectangle around all objects together — the area the
    /// printer probes before printing — as small as possible. Objects are set
    /// one by one right against the ones already placed, each where that
    /// rectangle grows least (then squarer, then nearer the middle). Several
    /// orders (and, with `minimizeFootprint`, quarter turns) are tried and
    /// the smallest rectangle wins; at the end the group is centred on the
    /// bed. `minimizeFootprint` first also turns every object about the
    /// vertical axis to its own smallest rectangle; how it stands stays.
    func arrange(gap: Float = PlateModel.arrangeGap, minimizeFootprint: Bool = false) {
        // Holes and modifiers are not placed themselves: they keep their
        // place on their part.
        let objects = parts
        let followers = self.objects.filter(\.isVolume).compactMap { v in host(of: v).map { (v, $0, v.offset - $0.offset) } }
        defer { for (v, h, rel) in followers { v.offset = h.offset + rel } }
        if minimizeFootprint { for o in objects { o.turnToSmallestFootprint() } }
        guard !objects.isEmpty else { return }
        let sizes = objects.map { o -> SIMD2<Float> in
            o.offset = .zero
            let b = o.placedBounds
            return SIMD2(b.max.x - b.min.x, b.max.y - b.min.y)
        }
        // The prime tower gets the back of the plate — close to the tool
        // docks — and the objects the room in front of it.
        let tower = showsTower
        let towerInset = towerBrim + 2
        let usableDepth = tower ? max(bed.y - (towerSize.y + 2 * towerBrim + gap + 2), bed.y * 0.3) : bed.y
        let idx = Array(sizes.indices)
        let orders: [[Int]] = [
            idx.sorted { sizes[$0].x * sizes[$0].y > sizes[$1].x * sizes[$1].y },
            idx.sorted { max(sizes[$0].x, sizes[$0].y) > max(sizes[$1].x, sizes[$1].y) },
            idx.sorted { sizes[$0].x > sizes[$1].x },
            idx.sorted { sizes[$0].y > sizes[$1].y },
        ]
        var best: ArrangeResult? = nil
        for order in orders {
            for turns in minimizeFootprint ? [false, true] : [false] {
                let r = Self.greedyArrange(sizes, order: order, bed: SIMD2(bed.x, usableDepth), gap: gap, allowTurn: turns)
                // Clearly smaller wins; about equal: fewer turns, then squarer.
                if best == nil || r.area < best!.area * 0.995
                    || (r.area < best!.area * 1.005 && (r.turns, r.squareness) < (best!.turns, best!.squareness)) { best = r }
            }
        }
        guard let res = best else { return }
        let lo = res.centres.enumerated().map { $0.element - res.sizes[$0.offset] / 2 }.reduce(SIMD2<Float>(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1) }
        let hi = res.centres.enumerated().map { $0.element + res.sizes[$0.offset] / 2 }.reduce(SIMD2<Float>(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1) }
        // Centred across the bed, and in the depth in front of the tower.
        let shift = SIMD2(bed.x / 2, usableDepth / 2) - (lo + hi) / 2
        for (i, o) in objects.enumerated() {
            if res.turned[i] { o.rotate(axis: SIMD3(0, 0, 1), degrees: 90) }
            // Offset 0 = the object's box centred on the bed centre.
            o.offset = res.centres[i] + shift - SIMD2(bed.x / 2, bed.y / 2)
        }
        if tower {
            // Behind the middle of the group, at the back edge, never turned.
            let w = towerSize.x, d = towerSize.y
            let midX = (lo.x + hi.x) / 2 + shift.x
            towerPos = SIMD2(min(max(midX - w / 2, towerInset), bed.x - w - towerInset), bed.y - towerInset - d)
        }
    }

    private struct ArrangeResult {
        var centres: [SIMD2<Float>]; var sizes: [SIMD2<Float>]; var turned: [Bool]
        var area: Float; var turns: Int; var squareness: Float
    }

    /// One placing pass in the given order (see `arrange`).
    private static func greedyArrange(_ sizes: [SIMD2<Float>], order: [Int], bed: SIMD2<Float>, gap: Float, allowTurn: Bool) -> ArrangeResult {
        struct Rect { var lo: SIMD2<Float>; var hi: SIMD2<Float> }
        let centre = bed / 2, margin: Float = 2
        var centres = [SIMD2<Float>](repeating: .zero, count: sizes.count)
        var used = sizes, turned = [Bool](repeating: false, count: sizes.count)
        var placed: [Rect] = []
        var pile: Rect? = nil
        for i in order {
            var best: (score: Float, c: SIMD2<Float>, turn: Bool)? = nil
            for turn in allowTurn ? [false, true] : [false] {
                let s = turn ? SIMD2(sizes[i].y, sizes[i].x) : sizes[i]
                let h = s / 2
                // Touching positions: beside each placed box, flush with its edges.
                var xs: Set<Float> = [centre.x], ys: Set<Float> = [centre.y]
                for r in placed {
                    xs.formUnion([r.hi.x + gap + h.x, r.lo.x - gap - h.x, r.lo.x + h.x, r.hi.x - h.x])
                    ys.formUnion([r.hi.y + gap + h.y, r.lo.y - gap - h.y, r.lo.y + h.y, r.hi.y - h.y])
                }
                for x in xs {
                    for y in ys {
                        let c = SIMD2(x, y)
                        let lo = c - h, hi = c + h
                        if placed.contains(where: { lo.x < $0.hi.x + gap - 0.01 && hi.x > $0.lo.x - gap + 0.01 && lo.y < $0.hi.y + gap - 0.01 && hi.y > $0.lo.y - gap + 0.01 }) { continue }
                        let plo = pile.map { simd_min($0.lo, lo) } ?? lo, phi = pile.map { simd_max($0.hi, hi) } ?? hi
                        let p = phi - plo
                        var score = p.x * p.y + 0.05 * abs(p.x - p.y) * max(p.x, p.y) + 0.01 * simd_distance(c, centre)
                        if p.x > bed.x - 2 * margin || p.y > bed.y - 2 * margin { score += 1e9 }     // must fit the bed
                        if best == nil || score < best!.score { best = (score, c, turn) }
                    }
                }
            }
            guard let b = best else { continue }
            let s = b.turn ? SIMD2(sizes[i].y, sizes[i].x) : sizes[i]
            let r = Rect(lo: b.c - s / 2, hi: b.c + s / 2)
            placed.append(r)
            centres[i] = b.c; used[i] = s; turned[i] = b.turn
            pile = pile.map { Rect(lo: simd_min($0.lo, r.lo), hi: simd_max($0.hi, r.hi)) } ?? r
        }
        let p = (pile?.hi ?? .zero) - (pile?.lo ?? .zero)
        return ArrangeResult(centres: centres, sizes: used, turned: turned, area: p.x * p.y,
                             turns: turned.filter { $0 }.count, squareness: abs(p.x - p.y))
    }

    var allFit: Bool { printed.allSatisfy(\.fitsBed) }
    /// Everything that puts plastic down: parts and their positive parts.
    var printed: [ModelPlacement] { objects.filter { !$0.isVolume || $0.role == .positive } }
    /// The printed objects — holes, modifiers and support volumes left out.
    var parts: [ModelPlacement] { objects.filter { !$0.isVolume } }

    /// The part a volume acts on: the one its box overlaps most (in 3D,
    /// raised/lowered as shown). nil = it touches no part.
    func host(of v: ModelPlacement) -> ModelPlacement? {
        func box(_ o: ModelPlacement) -> (SIMD3<Float>, SIMD3<Float>) {
            let b = o.placedBounds; let dz = SIMD3<Float>(0, 0, -o.sink)
            return (b.min + dz, b.max + dz)
        }
        let a = box(v)
        var best: (ModelPlacement, Float)? = nil
        for o in parts {
            let b = box(o)
            let d = simd_min(a.1, b.1) - simd_max(a.0, b.0)
            // A positive part may just sit on its part (touching is enough).
            guard d.x > 0, d.y > 0, d.z > (v.role == .positive ? -0.05 : 0) else { continue }
            let vol = d.x * d.y * max(d.z, 0.01)
            if vol > (best?.1 ?? 0) { best = (o, vol) }
        }
        return best?.0
    }

    /// Volumes with their parts: they travel along when a part is moved.
    func volumesHosted(by o: ModelPlacement) -> [ModelPlacement] {
        objects.filter { $0.isVolume && host(of: $0) === o }
    }

    /// Geometry builds running in the background (spinner while > 0).
    @Published var building = 0
    /// A model file being read (spinner).
    @Published var loading = false

    // MARK: prime tower (multi-material)

    /// Shown and sent to the slicer when several heads print (U1). Off: the
    /// slice runs without a prime tower (enable_prime_tower = 0).
    @Published var towerEnabled = false
    /// Front-left corner of the prime tower in bed mm — Orca's wipe_tower_x/y.
    /// nil = automatic corner; set once the user drags it.
    @Published var towerPos: SIMD2<Float>? = nil
    @Published var towerSelected = false
    /// The prime tower as Orca prints it: the profile's prime_tower_width
    /// across, and as deep as the purges need — Orca does not state that, it
    /// follows from the purge volume per layer. Measured: 2 colours ≈ 6–13 mm
    /// (with a 5 mm brim around). Until a slice told the real depth (see
    /// `rememberTower`), an estimate by the number of heads is shown.
    var towerSize: SIMD2<Float> {
        // Colour mixing changes heads on every layer: the tower gets far
        // deeper (measured ≈ 37 × 103 mm on the U1).
        if objects.contains(where: { $0.mix != nil || $0.ramp != nil || !$0.paintedMixes.isEmpty }) || activeBands.contains(where: { $0.head >= PaintMix.firstState }) { return Self.mixTowerSize }
        return SIMD2(Self.towerWidth, Self.towerDepth(heads: usedHeads.count))
    }

    static var mixTowerSize: SIMD2<Float> {
        let w = UserDefaults.standard.double(forKey: "prime_tower_width_mix")
        let d = UserDefaults.standard.double(forKey: "prime_tower_depth_mix")
        return SIMD2(w > 5 ? Float(w) : 37, d > 5 ? Float(d) : 103)
    }
    /// The tower a slice with colour mixing really printed.
    static func rememberMixTower(width: Float, depth: Float) {
        if width > 5 { UserDefaults.standard.set(Double(width), forKey: "prime_tower_width_mix") }
        if depth > 5 { UserDefaults.standard.set(Double(depth), forKey: "prime_tower_depth_mix") }
    }

    static var towerWidth: Float {
        let v = UserDefaults.standard.double(forKey: "prime_tower_width")
        return v > 5 ? Float(v) : 35
    }
    static func towerDepth(heads: Int) -> Float {
        let learned = UserDefaults.standard.double(forKey: "prime_tower_depth_\(max(heads, 2))")
        if learned > 2 { return Float(learned) }
        return 6 + 7 * Float(max(heads, 2) - 1)
    }
    /// Orca's prime_tower_brim_width — the room kept free around the tower.
    static var towerBrimWidth: Float {
        let v = UserDefaults.standard.object(forKey: "prime_tower_brim_width") as? Double ?? 5
        return Float(max(0, v))
    }

    /// What a slice showed: width and depth of the tower actually printed
    /// for this many heads — from then on the plate shows that.
    static func rememberTower(width: Float, depth: Float, heads: Int) {
        if width > 5 { UserDefaults.standard.set(Double(width), forKey: "prime_tower_width") }
        if depth > 2 { UserDefaults.standard.set(Double(depth), forKey: "prime_tower_depth_\(max(heads, 2))") }
    }

    var usedHeads: Set<Int> {
        var s = Set<Int>()
        for o in objects {
            // A positive part prints in its own head, a modifier can print its
            // region in another head; other volumes print nothing.
            if o.role == .positive { s.insert(o.extruder); continue }
            if o.isVolume {
                if o.role == .modifier, let h = o.modifier["extruder"].flatMap(Int.init), (1...4).contains(h) { s.insert(h) }
                continue
            }
            if o.wholeMix == nil { s.insert(o.extruder) }; s.formUnion(o.paintedHeads)
            if let m = o.mix { s.insert(m.head) }
            if let r = o.ramp { s.formUnion(r.heads(mixes: paintMixes)) }
            // A painted mixed colour prints with both its heads.
            for st in o.paintedMixes { s.formUnion(paintMixes[safe: st - PaintMix.firstState]?.heads ?? []) }
        }
        for b in activeBands { s.formUnion(heads(of: b.head)) }
        return s
    }

    // MARK: pauses

    /// Heights (mm) at which the printer pauses — before the first layer
    /// above each one. Inserted into the G-code when it is sent.
    @Published var pauseHeights: [Float] = []

    /// A new pause in the middle of the largest stretch without one.
    func addPause() {
        let h = printHeight
        guard h > 0.6 else { return }
        let marks = [0] + pauseHeights.sorted() + [h]
        var best: (Float, Float) = (0, h)
        for i in 0..<(marks.count - 1) where marks[i + 1] - marks[i] > best.1 - best.0 || (best == (0, h) && i == 0) {
            best = (marks[i], marks[i + 1])
        }
        let z = ((best.0 + best.1) / 2 * 10).rounded() / 10
        guard z > 0.2, z < h - 0.1, !pauseHeights.contains(where: { abs($0 - z) < 0.15 }) else { return }
        pauseHeights.append(z)
        pauseHeights.sort()
    }

    // MARK: layer colours

    /// Height ranges in another colour (several heads only), lowest first.
    @Published var layerBands: [LayerBand] = []

    /// The highest printed point on the plate (mm).
    var printHeight: Float { printed.map { $0.placedSize.z - $0.sink }.max() ?? 0 }

    /// Bands that reach into something printed.
    var activeBands: [LayerBand] { layerBands.filter { $0.to > $0.from && $0.from < printHeight } }

    /// A new band: the upper half of the largest free stretch of height —
    /// or, when everything is coloured already, the upper half of the largest
    /// band. In a head not yet used for a band. Up to four bands.
    func addBand(heads: [Int]) {
        let h = printHeight
        guard h > 0.4, layerBands.count < 4 else { return }
        let taken = Set(layerBands.map(\.head))
        let own = Set(objects.map(\.extruder))
        let head = heads.first { !taken.contains($0) && !own.contains($0) } ?? heads.first { !taken.contains($0) } ?? 1
        let sorted = layerBands.sorted { $0.from < $1.from }
        var gaps: [(Float, Float)] = []
        var z: Float = 0
        for b in sorted {
            if b.from - z > 0.4 { gaps.append((z, b.from)) }
            z = max(z, b.to)
        }
        if h - z > 0.4 { gaps.append((z, h)) }
        func snap(_ v: Float) -> Float { (v * 10).rounded() / 10 }
        if let g = gaps.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }) {
            layerBands.append(LayerBand(head: head, from: snap((g.0 + g.1) / 2), to: snap(g.1)))
        } else if let big = sorted.max(by: { $0.to - $0.from < $1.to - $1.from }), big.to - big.from > 0.8,
                  let i = layerBands.firstIndex(where: { $0.id == big.id }) {
            let mid = snap((big.from + big.to) / 2)
            layerBands[i].to = mid
            layerBands.append(LayerBand(head: head, from: mid, to: big.to))
        }
        layerBands.sort { $0.from < $1.from }
    }
    var showsTower: Bool { towerEnabled && usedHeads.count > 1 }

    /// Object footprints with the margin the slicer's brim needs.
    private func footprints(margin: Float = 12) -> [(SIMD2<Float>, SIMD2<Float>)] {
        parts.map { o in
            let b = o.placedBounds
            return (SIMD2(b.min.x - margin, b.min.y - margin), SIMD2(b.max.x + margin, b.max.y + margin))
        }
    }

    private func overlaps(_ p: SIMD2<Float>, _ boxes: [(SIMD2<Float>, SIMD2<Float>)]) -> Bool {
        boxes.contains { b in p.x < b.1.x && p.x + towerSize.x > b.0.x && p.y < b.1.y && p.y + towerSize.y > b.0.y }
    }

    /// Last automatic spot and what it was worked out for — the plate view
    /// asks several times per frame, the search runs only when something moved.
    private var autoTowerCache: (key: [Float], pos: SIMD2<Float>)?

    /// A free spot for the tower. First a roomy one (12 mm around every
    /// object's box, corners first — back-left like Orca's default), then any
    /// spot where the tower and its brim miss the real footprints (between
    /// round parts, in a corner), scanned in 4 mm steps. With no free spot at
    /// all: where it overlaps least. The tower's brim always stays on the bed.
    func autoTowerPos() -> SIMD2<Float> {
        var key: [Float] = [bed.x, bed.y, towerSize.x, towerSize.y, towerBrim]
        for o in parts {
            let b = o.placedBounds
            key += [b.min.x, b.min.y, b.max.x, b.max.y, o.rotation.vector.x, o.rotation.vector.y, o.rotation.vector.z, o.rotation.vector.w]
        }
        if let c = autoTowerCache, c.key == key { return c.pos }
        let p = searchTowerPos()
        autoTowerCache = (key, p)
        return p
    }

    private func searchTowerPos() -> SIMD2<Float> {
        let size = towerSize, brim = towerBrim
        let edge = max(brim + 2, 6)                    // the brim must stay on the bed
        let maxX = bed.x - edge - size.x, maxY = bed.y - edge - size.y
        guard maxX >= edge, maxY >= edge else { return SIMD2(max(0, (bed.x - size.x) / 2), max(0, (bed.y - size.y) / 2)) }
        let roomy: Float = 12
        var candidates: [SIMD2<Float>] = [SIMD2(roomy, bed.y - roomy - size.y), SIMD2(bed.x - roomy - size.x, bed.y - roomy - size.y),
                                          SIMD2(roomy, roomy), SIMD2(bed.x - roomy - size.x, roomy)]
            .map { SIMD2(min(max($0.x, edge), maxX), min(max($0.y, edge), maxY)) }
        // Back to front, outside in — a tower at the back is out of the nozzle's way.
        var y = maxY
        while y >= edge {
            var x = edge
            while x <= maxX { candidates.append(SIMD2(x, y)); x += 4 }
            if maxX - (x - 4) > 0.5 { candidates.append(SIMD2(maxX, y)) }
            y -= 4
        }
        if maxY - edge > 0, (maxY - edge).truncatingRemainder(dividingBy: 4) > 0.5 {
            var x = edge
            while x <= maxX { candidates.append(SIMD2(x, edge)); x += 4 }
        }
        let boxes = footprints()
        if let p = candidates.first(where: { !overlaps($0, boxes) }) { return p }
        let gap = brim + 1
        func hits(_ p: SIMD2<Float>) -> Int {
            parts.reduce(0) { $0 + $1.footprintOverlapCount(min: p - gap, max: p + size + gap) }
        }
        var best = candidates[0], bestHits = Int.max
        for p in candidates {
            let h = hits(p)
            if h == 0 { return p }
            if h < bestHits { best = p; bestHits = h }
        }
        return best
    }

    /// "Automatisch" with a full plate: no free spot for the tower anywhere.
    /// Then the parts move — all together, as they lie to each other — by the
    /// least distance that frees a strip at one edge of the bed for the
    /// tower. Nothing moves when a free spot exists or no shift helps (the
    /// parts must stay on the bed). Undo takes it back like any move.
    func makeRoomForTower() {
        towerPos = nil
        guard showsTower, !parts.isEmpty, towerCollides || towerNearEdge else { return }
        let size = towerSize, brim = towerBrim
        let edge = max(brim + 2, 6), gap = brim + 1
        var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for o in parts {                                   // holes and modifiers move along, they need no room
            let b = o.placedBounds
            lo = simd_min(lo, SIMD2(b.min.x, b.min.y)); hi = simd_max(hi, SIMD2(b.max.x, b.max.y))
        }
        // Room each side must have: edge + tower + gap to the parts (+1 mm slack).
        let needX = edge + size.x + gap + 1, needY = edge + size.y + gap + 1
        var options: [SIMD2<Float>] = []
        func add(_ shift: SIMD2<Float>) {
            let nlo = lo + shift, nhi = hi + shift
            // The group must still lie on the bed.
            guard nlo.x >= 0.5, nlo.y >= 0.5, nhi.x <= bed.x - 0.5, nhi.y <= bed.y - 0.5 else { return }
            options.append(shift)
        }
        add(SIMD2(max(0, needX - lo.x), 0))                      // strip on the left: parts to the right
        add(SIMD2(-max(0, needX - (bed.x - hi.x)), 0))           // strip on the right
        add(SIMD2(0, -max(0, needY - (bed.y - hi.y))))           // strip at the back: parts to the front
        add(SIMD2(0, max(0, needY - lo.y)))                      // strip at the front
        let before = objects.map(\.offset)
        for shift in options.sorted(by: { simd_length($0) < simd_length($1) }) where simd_length(shift) > 0.01 {
            for (o, off) in zip(objects, before) { o.offset = off + shift }
            if !towerCollides && !towerNearEdge { return }
        }
        for (o, off) in zip(objects, before) { o.offset = off }   // nothing helped: as it was
    }

    /// Where the tower stands right now (manual or automatic).
    var towerRect: (min: SIMD2<Float>, max: SIMD2<Float>) {
        let p = towerPos ?? autoTowerPos()
        return (p, p + towerSize)
    }

    /// Room the tower's brim needs around it.
    private var towerBrim: Float { Self.towerBrimWidth }

    /// The tower (with brim) must not touch an object's real footprint —
    /// standing in a hole of a part is fine, Orca slices that.
    var towerCollides: Bool {
        let r = towerRect
        return parts.contains { $0.footprintOverlaps(min: r.min - towerBrim, max: r.max + towerBrim) }
    }

    /// Orca refuses a tower whose brim leaves the printable area.
    var towerNearEdge: Bool {
        let r = towerRect
        return r.min.x - towerBrim < 0 || r.min.y - towerBrim < 0 || r.max.x + towerBrim > bed.x || r.max.y + towerBrim > bed.y
    }

    func moveTower(to p: SIMD2<Float>) {
        let inset: Float = max(8, towerBrim + 1)     // the brim stays on the bed: never red at the edge
        towerPos = SIMD2(min(max(p.x, inset), bed.x - towerSize.x - inset), min(max(p.y, inset), bed.y - towerSize.y - inset))
    }
}

// MARK: SceneKit view
//
// Model and bed live in PRINTER coordinates (X right, Y away, Z up). SceneKit
// is Y-up and its built-in camera control orbits around Y — building the
// scene Z-up made the view tumble around the wrong axis and the X/Y/Z buttons
// looked wrong against the bed. So every point is converted on the way in:
// scene(x, y, z) = (bed.x, bed.z, -bed.y). All maths stays in bed space.

@inline(__always) private func toScene(_ v: SIMD3<Float>) -> SCNVector3 { SCNVector3(v.x, v.z, -v.y) }

struct ModelSceneView: UIViewRepresentable {
    @ObservedObject var plate: PlateModel
    var accent: UIColor
    /// U1: the filament colour loaded in each head — objects take the colour
    /// of the head they are assigned to.
    var headColors: [UIColor] = []
    var faceMode: Bool
    /// While painting: the head a tapped region gets (nil = not painting).
    var paintHead: Int? = nil
    /// Brush radius in mm while the brush tool is active (nil = fill tool).
    var brushRadius: Float? = nil
    /// How far a facet may tilt against the tapped one and still be filled.
    var fillAngle: Float = 5
    /// Which painting is edited and shown: colour or fuzzy skin.
    var paintLayer: PaintLayer = .color
    /// A long press on an object (outside painting): offer duplicate/remove.
    var onLongPress: (ModelPlacement) -> Void = { _ in }
    var onFaceTap: (ModelPlacement, SIMD3<Float>) -> Void

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.allowsCameraControl = true
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        v.autoenablesDefaultLighting = false
        v.scene = context.coordinator.buildScene()
        v.pointOfView = context.coordinator.camera
        v.delegate = context.coordinator
        // The camera controller installs its own recognizers; without the
        // delegate ours are silently blocked.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        v.addGestureRecognizer(tap)
        // Dragging an object moves it on the bed; a drag that starts on empty
        // space is left to the camera.
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        v.addGestureRecognizer(pan)
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.delegate = context.coordinator
        hold.minimumPressDuration = 0.5
        v.addGestureRecognizer(hold)
        context.coordinator.view = v
        context.coordinator.sync()
        return v
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync()
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
        var parent: ModelSceneView
        weak var view: SCNView?
        let root = SCNNode()
        let objectsNode = SCNNode()
        let camera = SCNNode()
        private var plateNode: SCNNode?
        private var belowPlate = false

        /// Looking up from under the bed (to check overhangs) the plate would
        /// hide everything, so it fades out while the camera is below it.
        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            guard let pov = renderer.pointOfView, let plate = plateNode else { return }
            let below = pov.worldPosition.y < 0
            guard below != belowPlate else { return }
            belowPlate = below
            // Faded, it must not hide anything either: a see-through plate that
            // still wrote depth was, depending on SceneKit's draw order, drawn
            // before the objects and blanked out every part behind it — so
            // from below only bits outside the plate's outline showed.
            plate.geometry?.firstMaterial?.writesToDepthBuffer = !below
            plate.renderingOrder = below ? 100 : 0
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.25
            plate.opacity = below ? 0.15 : 1
            SCNTransaction.commit()
        }
        private var nodes: [UUID: SCNNode] = [:]
        private var keys: [UUID: String] = [:]
        private var dragging: ModelPlacement? = nil
        private var dragStartOffset = SIMD2<Float>(0, 0)
        private var followers: [(ModelPlacement, SIMD2<Float>)] = []
        private var dragStartPoint = SIMD2<Float>(0, 0)
        private var painting: ModelPlacement? = nil
        private var lastPaintRefresh: TimeInterval = 0
        private var towerNode: SCNNode? = nil
        private var towerKey = ""
        private var generation: [UUID: Int] = [:]
        private var draggingTower = false
        private var towerDragStart = SIMD2<Float>(0, 0)
        /// Rendered triangle → original triangle, per object (painting splits faces).
        private var leafSources: [UUID: [Int32]] = [:]

        init(_ p: ModelSceneView) { parent = p }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Our pan must not run together with the camera's pan.
            if g is UIPanGestureRecognizer || other is UIPanGestureRecognizer { return false }
            return true
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g is UIPanGestureRecognizer, let view else { return true }
            // Start point = current location minus the movement so far.
            let pan = g as! UIPanGestureRecognizer
            let loc = pan.location(in: view), t = pan.translation(in: view)
            let start = CGPoint(x: loc.x - t.x, y: loc.y - t.y)
            // The selected prime tower is dragged like an object.
            if parent.plate.towerSelected, let first = view.hitTest(start, options: [.categoryBitMask: NSNumber(value: 1)]).first, first.node.name == "tower" {
                draggingTower = true
                towerDragStart = parent.plate.towerRect.min
                dragStartPoint = bedPoint(at: start) ?? .zero
                view.allowsCameraControl = false
                return true
            }
            // Only the selected object is dragged or painted; a pan over
            // anything else turns the camera, so the view can be rotated
            // freely and an object is picked by tapping first.
            guard let obj = object(at: start), obj.id == parent.plate.selectedID else { return false }
            if parent.brushRadius != nil, parent.paintHead != nil {
                painting = obj
                view.allowsCameraControl = false
                brush(at: start)
                return true
            }
            dragging = obj
            dragStartOffset = obj.offset
            // A part takes its holes and modifiers along.
            followers = obj.isVolume ? [] : parent.plate.volumesHosted(by: obj).map { ($0, $0.offset - obj.offset) }
            dragStartPoint = bedPoint(at: start) ?? .zero
            view.allowsCameraControl = false
            return true
        }

        func buildScene() -> SCNScene {
            let scene = SCNScene()
            scene.rootNode.addChildNode(root)
            let bed = parent.plate.bed

            let plate = SCNNode(geometry: SCNBox(width: CGFloat(bed.x), height: 1.2, length: CGFloat(bed.y), chamferRadius: 0))
            plate.geometry?.firstMaterial?.diffuse.contents = UIColor(white: 0.18, alpha: 1)
            plate.geometry?.firstMaterial?.lightingModel = .constant
            plate.position = toScene(SIMD3(bed.x / 2, bed.y / 2, -0.6))
            plate.name = "bed"
            root.addChildNode(plate)
            plateNode = plate
            root.addChildNode(gridNode(bed))

            let box = SCNNode(geometry: SCNBox(width: CGFloat(bed.x), height: CGFloat(bed.z), length: CGFloat(bed.y), chamferRadius: 0))
            box.geometry?.firstMaterial?.fillMode = .lines
            box.geometry?.firstMaterial?.diffuse.contents = UIColor.white.withAlphaComponent(0.12)
            box.geometry?.firstMaterial?.lightingModel = .constant
            box.position = toScene(SIMD3(bed.x / 2, bed.y / 2, bed.z / 2))
            box.categoryBitMask = 2
            root.addChildNode(box)

            for (dir, colour) in [(SIMD3<Float>(1, 0, 0), UIColor.systemRed), (SIMD3<Float>(0, 1, 0), UIColor.systemGreen), (SIMD3<Float>(0, 0, 1), UIColor.systemBlue)] {
                let src = SCNGeometrySource(vertices: [toScene(.zero), toScene(dir * 25)])
                let el = SCNGeometryElement(indices: [Int32(0), Int32(1)], primitiveType: .line)
                let g = SCNGeometry(sources: [src], elements: [el])
                g.firstMaterial?.diffuse.contents = colour
                g.firstMaterial?.lightingModel = .constant
                let n = SCNNode(geometry: g); n.categoryBitMask = 2
                root.addChildNode(n)
            }

            root.addChildNode(objectsNode)

            let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional; key.light?.intensity = 900
            key.position = toScene(SIMD3(bed.x, -bed.y * 0.5, bed.z * 2))
            key.look(at: toScene(SIMD3(bed.x / 2, bed.y / 2, 0)))
            root.addChildNode(key)
            let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .directional; fill.light?.intensity = 350
            fill.position = toScene(SIMD3(-bed.x * 0.5, bed.y * 1.5, bed.z))
            fill.look(at: toScene(SIMD3(bed.x / 2, bed.y / 2, 0)))
            root.addChildNode(fill)
            let amb = SCNNode(); amb.light = SCNLight(); amb.light?.type = .ambient; amb.light?.intensity = 250   // less flat light: more shape
            root.addChildNode(amb)

            camera.camera = SCNCamera()
            // A light that travels with the view: whichever side one looks at,
            // faces turned away get darker — relief stays readable.
            let head = SCNNode(); head.light = SCNLight(); head.light?.type = .directional; head.light?.intensity = 520
            camera.addChildNode(head)
            camera.camera?.zFar = 5000
            camera.camera?.fieldOfView = 45
            if LandscapeSide.shared.phoneLandscape {
                // iPhone on its side: the view is wide and low — look down
                // more steeply and closer, so the plate fills it instead of
                // the empty build volume above it.
                camera.position = toScene(SIMD3(bed.x / 2, -bed.y * 0.5, bed.z * 1.18))
                camera.look(at: toScene(SIMD3(bed.x / 2, bed.y * 0.47, 0)))
            } else if UIDevice.current.userInterfaceIdiom == .phone && !(DuoState.shared.isFoldable && DuoState.shared.isLandscape) {
                // iPhone upright: the view runs the full height now, so the
                // width is what limits — fit the plate's width, a little
                // from above, centred in the free space above the tool dock.
                camera.camera?.projectionDirection = .horizontal
                camera.camera?.fieldOfView = 50
                camera.position = toScene(SIMD3(bed.x / 2, -bed.y * 0.55, bed.z * 1.25))
                camera.look(at: toScene(SIMD3(bed.x / 2, bed.y * 0.40, 0)))
            } else {
                camera.position = toScene(SIMD3(bed.x / 2, -bed.y * 1.2, bed.z * 1.0))
                camera.look(at: toScene(SIMD3(bed.x / 2, bed.y / 2, bed.z * 0.2)))
            }
            scene.rootNode.addChildNode(camera)
            return scene
        }

        private func gridNode(_ bed: BedSize) -> SCNNode {
            var verts: [SCNVector3] = []
            var i: Float = 0
            while i <= bed.x + 0.01 { verts.append(toScene(SIMD3(i, 0, 0))); verts.append(toScene(SIMD3(i, bed.y, 0))); i += 10 }
            i = 0
            while i <= bed.y + 0.01 { verts.append(toScene(SIMD3(0, i, 0))); verts.append(toScene(SIMD3(bed.x, i, 0))); i += 10 }
            let src = SCNGeometrySource(vertices: verts)
            let idx = (0..<verts.count).map { Int32($0) }
            let el = SCNGeometryElement(indices: idx, primitiveType: .line)
            let g = SCNGeometry(sources: [src], elements: [el])
            g.firstMaterial?.diffuse.contents = UIColor.white.withAlphaComponent(0.13)
            g.firstMaterial?.lightingModel = .constant
            let n = SCNNode(geometry: g); n.categoryBitMask = 2
            return n
        }

        /// Adds/removes/rebuilds object nodes to match the plate. Only objects
        /// whose placement changed are re-meshed.
        /// The loaded colours: another spool repaints the objects (and the
        /// mixed colours made from it).
        private var colourKey: String {
            parent.headColors.map { c -> String in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                c.getRed(&r, green: &g, blue: &b, alpha: &a)
                return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
            }.joined()
        }

        func sync() {
            let plate = parent.plate
            let live = Set(plate.objects.map(\.id))
            for (id, n) in nodes where !live.contains(id) { n.removeFromParentNode(); nodes[id] = nil; keys[id] = nil; leafSources[id] = nil; overlays[id] = nil }
            for o in plate.objects {
                let node = nodes[o.id] ?? { let n = SCNNode(); n.name = o.id.uuidString; objectsNode.addChildNode(n); nodes[o.id] = n; return n }()
                let selected = o.id == plate.selectedID
                // The shift is only the node's position: a drag moves the
                // object at frame rate instead of rebuilding its mesh each time.
                node.position = SCNVector3(o.offset.x, -o.sink, -o.offset.y)
                Self.styleVolume(node, o)
                // Selecting only tints the material — no rebuild for that.
                Self.tint(node, selected: selected)
                applyBands(node)
                let key = "\(o.role)|\(o.rotation.vector)|\(o.scale)|\(o.fitsBed)|\(o.extruder)|\(o.mix.map { "\($0.head),\($0.share),\($0.shareTop),\($0.gradient)" } ?? "")|\(o.ramp.map { "\($0.from)>\($0.to)" } ?? "")|\(o.paintVersion)|\(colourKey)|\(plate.paintMixes.count)|\(o.sinkLive ? -1 : o.sink)|\(parent.paintLayer)"
                guard keys[o.id] != key else { continue }
                keys[o.id] = key
                buildAsync(o)
            }
            syncTower()
            syncPauses()
        }

        /// A thin yellow sheet across the bed at every pause height.
        private var pauseNodes: [SCNNode] = []
        private var pauseKey = ""
        private func syncPauses() {
            let plate = parent.plate
            let key = plate.pauseHeights.map { String(format: "%.2f", $0) }.joined(separator: ",") + "|\(plate.bed.x)"
            guard key != pauseKey else { return }
            pauseKey = key
            pauseNodes.forEach { $0.removeFromParentNode() }
            pauseNodes = plate.pauseHeights.map { z in
                let box = SCNBox(width: CGFloat(plate.bed.x), height: 0.25, length: CGFloat(plate.bed.y), chamferRadius: 0)
                box.firstMaterial?.diffuse.contents = UIColor.systemYellow.withAlphaComponent(0.28)
                box.firstMaterial?.lightingModel = .constant
                box.firstMaterial?.isDoubleSided = true
                box.firstMaterial?.writesToDepthBuffer = false
                let n = SCNNode(geometry: box)
                n.categoryBitMask = 2                     // never picked
                n.position = toScene(SIMD3(plate.bed.x / 2, plate.bed.y / 2, z))
                root.addChildNode(n)
                return n
            }
        }

        /// Holes, modifiers and support volumes: see-through and drawn over
        /// their part, as in Orca — a hole inside a cube is still visible.
        static func styleVolume(_ node: SCNNode, _ o: ModelPlacement) {
            let clear = o.isVolume && o.role != .positive      // a positive part is solid plastic
            node.opacity = clear ? 0.5 : 1
            node.renderingOrder = clear ? 10 : 0
            node.geometry?.firstMaterial?.readsFromDepthBuffer = !clear
        }

        /// Unselected objects are dimmed a little so the active one stands out.
        static func tint(_ node: SCNNode, selected: Bool) {
            node.geometry?.firstMaterial?.multiply.contents = UIColor(white: selected ? 1 : 0.55, alpha: 1)
        }

        /// The prime tower as a translucent block the user can tap and drag;
        /// red when it overlaps an object (Orca would refuse to slice).
        private func syncTower() {
            let plate = parent.plate
            guard plate.showsTower else {
                towerNode?.removeFromParentNode(); towerNode = nil; towerKey = ""
                return
            }
            let r = plate.towerRect
            let height = max(plate.objects.map { $0.placedBounds.max.z }.max() ?? 20, 20)
            let collides = plate.towerCollides || plate.towerNearEdge
            let key = "\(r.min)|\(r.max)|\(height)|\(collides)|\(plate.towerSelected)"
            guard key != towerKey else { return }
            towerKey = key
            let node = towerNode ?? { let n = SCNNode(); n.name = "tower"; n.categoryBitMask = 1; root.addChildNode(n); towerNode = n; return n }()
            let box = SCNBox(width: CGFloat(plate.towerSize.x), height: CGFloat(height), length: CGFloat(plate.towerSize.y), chamferRadius: 0.5)
            let colour: UIColor = collides ? .systemRed : (plate.towerSelected ? .systemTeal : .systemGray)
            box.firstMaterial?.diffuse.contents = colour.withAlphaComponent(plate.towerSelected ? 0.6 : 0.4)
            box.firstMaterial?.lightingModel = .blinn
            box.firstMaterial?.isDoubleSided = true
            node.geometry = box
            node.position = toScene(SIMD3((r.min.x + r.max.x) / 2, (r.min.y + r.max.y) / 2, height / 2))
        }

        /// Everything the geometry build needs, gathered on the main thread so
        /// the heavy part can run in the background.
        struct GeometryJob {
            var matrix: simd_float4x4
            var raw: [SIMD3<Float>]
            /// The painting, frozen (no copy) — walked in the background.
            var painting: PaintSelector.Frozen?
            var base: SIMD4<Float>
            /// Colour mixing as a gradient: `base` at the bottom, this at the top.
            var baseTop: SIMD4<Float>? = nil
            var headCols: [SIMD4<Float>]
            var fits: Bool
            /// Lowered into the bed by this much: the part below is not drawn.
            var sink: Float = 0
            /// Showing the fuzzy-skin painting: its faces in their own colour.
            var fuzzyView = false
        }

        /// Filament colours are drawn as they are.
        static func shade(_ c: SIMD4<Float>) -> SIMD4<Float> { c }

        /// Layer colours drawn by height on the GPU: moving a slider only
        /// changes these values, the object is not rebuilt. World Y is the
        /// height above the bed (the node is already lowered by its sink).
        static let bandShader = """
        #pragma arguments
        float4 bandFrom;
        float4 bandTo;
        float4 bandC0;
        float4 bandC1;
        float4 bandC2;
        float4 bandC3;
        #pragma body
        if (_surface.diffuse.a > 0.995) {
            float z = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).y;
            if (z >= bandFrom.x && z < bandTo.x) { _surface.diffuse = bandC0; }
            else if (z >= bandFrom.y && z < bandTo.y) { _surface.diffuse = bandC1; }
            else if (z >= bandFrom.z && z < bandTo.z) { _surface.diffuse = bandC2; }
            else if (z >= bandFrom.w && z < bandTo.w) { _surface.diffuse = bandC3; }
        }
        _surface.diffuse.a = 1.0;
        """

        /// Puts the plate's layer colours into an object's material.
        private func applyBands(_ node: SCNNode) {
            guard let m = node.geometry?.firstMaterial else { return }
            let bands = parent.paintLayer != .color ? [] : Array(parent.plate.activeBands.prefix(4))
            var from = [Float](repeating: -1, count: 4), to = [Float](repeating: -1, count: 4)
            var cols = [SIMD4<Float>](repeating: .zero, count: 4)
            for (i, b) in bands.enumerated() {
                from[i] = b.from; to[i] = b.to
                var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, a: CGFloat = 0
                // A band in a mixed colour shows the blend of its heads.
                let mix = b.head >= PaintMix.firstState ? parent.plate.paintMixes[safe: b.head - PaintMix.firstState] : nil
                (mix.flatMap { $0.isValid ? $0.colour(parent.headColors) : nil } ?? parent.headColors[safe: b.head - 1] ?? parent.accent)
                    .getRed(&r, green: &g, blue: &bl, alpha: &a)
                cols[i] = Self.shade(SIMD4(Float(r), Float(g), Float(bl), 1))
            }
            m.setValue(SCNVector4(from[0], from[1], from[2], from[3]), forKey: "bandFrom")
            m.setValue(SCNVector4(to[0], to[1], to[2], to[3]), forKey: "bandTo")
            for i in 0..<4 { m.setValue(SCNVector4(cols[i].x, cols[i].y, cols[i].z, 1), forKey: "bandC\(i)") }
        }

        /// OrcaSlicer's own look (its gouraud shader): two lights fixed to the
        /// view — top-left and front-right — over a 0.3 ambient, never brighter
        /// than 0.96, so white keeps its shading and every colour stays true;
        /// plus a fine highlight. On top, a little of what plastic mirrors at
        /// grazing angles (brighter above, darker below): rounded edges and
        /// steps of dark parts stay readable without greying the colour.
        static let lookShader = """
        float3 n = normalize(_surface.normal);
        float3 v = normalize(-_surface.position);
        if (dot(n, v) < 0.0) { n = -n; }
        float3 lt = float3(-0.4574957, 0.4574957, 0.7624929);
        float3 lf = float3(0.6985074, 0.1397015, 0.6985074);
        float diff = 0.3 + 0.48 * max(dot(n, lt), 0.0) + 0.18 * max(dot(n, lf), 0.0);
        float spec = 0.12 * pow(max(dot(v, reflect(-lt, n)), 0.0), 20.0);
        float fres = 0.02 + 0.32 * pow(1.0 - max(dot(n, v), 0.0), 4.0);
        float env = mix(0.12, 0.85, 0.5 + 0.5 * n.y);
        float3 col = mix(_surface.diffuse.rgb * diff, float3(env), fres) + spec;
        _output.color.rgb = col * _surface.multiply.rgb;
        """

        /// The material every object is drawn with (with or without layer colours).
        static func gloss(_ m: SCNMaterial?, bands: Bool = false) {
            m?.lightingModel = .constant
            m?.shaderModifiers = bands ? [.surface: bandShader, .fragment: lookShader] : [.fragment: lookShader]
        }

        /// Painted fuzzy skin on screen — a colour no filament is likely to have.
        static let fuzzyColour = SIMD4<Float>(0.93, 0.36, 0.86, 1)
        /// Painted support on screen: green enforcers as in Orca; blockers violet,
        /// since red already marks the overhangs.
        static let enforcerColour = SIMD4<Float>(0.16, 0.78, 0.33, 1)
        static let blockerColour = SIMD4<Float>(0.45, 0.36, 0.96, 1)

        private func job(for o: ModelPlacement) -> GeometryJob {
            var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
            (parent.headColors[safe: o.extruder - 1] ?? parent.accent).getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
            var headCols: [SIMD4<Float>] = (0..<4).map { i in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                (parent.headColors[safe: i] ?? parent.accent).getRed(&r, green: &g, blue: &b, alpha: &a)
                return Self.shade(SIMD4(Float(r), Float(g), Float(b), 1))
            }
            // Painted mixed colours (states 5…): the blend of their heads.
            let mixes = parent.plate.paintMixes
            for k in 0..<PaintMix.maxSlots {
                var r: CGFloat = 0.5, g: CGFloat = 0.5, b: CGFloat = 0.5, a: CGFloat = 1
                if let m = mixes[safe: k], m.isValid { m.colour(parent.headColors).getRed(&r, green: &g, blue: &b, alpha: &a) }
                headCols.append(Self.shade(SIMD4(Float(r), Float(g), Float(b), 1)))
            }
            let fuzzyView = parent.paintLayer == .fuzzy
            // Support painting: enforcers green, blockers red — Orca's colours.
            if parent.paintLayer == .support { headCols = [Self.enforcerColour, Self.blockerColour, Self.blockerColour, Self.blockerColour] }
            // Collecting 1.5 million pieces here used to stall the main
            // thread; the frozen painting is handed over as it is.
            let painting = o.paintSelector(parent.paintLayer)?.frozen
            var base = Self.shade(SIMD4(Float(ar), Float(ag), Float(ab), 1))
            var baseTop: SIMD4<Float>? = nil
            // A hole, modifier or support volume: its own colour, see-through (sync()).
            if o.isVolume {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                o.role.colour.getRed(&r, green: &g, blue: &b, alpha: &a)
                // A positive part: plastic in its head's colour.
                let col = o.role == .positive ? base : SIMD4(Float(r), Float(g), Float(b), 1)
                return GeometryJob(matrix: o.matrix(offset: .zero), raw: o.mesh.vertices, painting: nil, base: col,
                                   headCols: headCols, fits: true, sink: 0)
            }
            // Colour mixing: drawn in the colour the blend gives, roughly —
            // bottom to top for a gradient.
            if let m = o.mix, m.head != o.extruder, (1...4).contains(m.head) {
                let a = base, b = headCols[m.head - 1]
                base = ObjectMix.blend(a, b, share: m.share)
                if m.gradient { baseTop = ObjectMix.blend(a, b, share: m.shareTop) }
            }
            // A colour ramp: its start colour at the bottom, its end at the top.
            if let r = o.ramp, let a = headCols[safe: r.from - 1], let b = headCols[safe: r.to - 1] {
                base = a; baseTop = b
            }
            return GeometryJob(matrix: o.matrix(offset: .zero), raw: o.mesh.vertices, painting: painting,
                               base: base, baseTop: baseTop, headCols: headCols,
                               fits: o.fitsBed, sink: o.sink, fuzzyView: fuzzyView)
        }

        /// Placed triangles with normals, overhang colouring and paint —
        /// pure computation, safe off the main thread.
        static func build(_ j: GeometryJob) -> (SCNGeometry, [Int32]?) {
            let c0 = j.matrix.columns.0, c1 = j.matrix.columns.1, c2 = j.matrix.columns.2, c3 = j.matrix.columns.3
            @inline(__always) func place(_ v: SIMD3<Float>) -> SIMD3<Float> { let p = c0 * v.x + c1 * v.y + c2 * v.z + c3; return SIMD3(p.x, p.y, p.z) }
            let n = j.painting != nil ? j.raw.count + j.raw.count / 4 : j.raw.count
            let overhangLimit: Float = -sin(45 * Float.pi / 180)
            var pos = [SCNVector3](); pos.reserveCapacity(n)
            var nor = [SCNVector3](); nor.reserveCapacity(n)
            var col = [SIMD4<Float>](); col.reserveCapacity(n)
            let red = SIMD4<Float>(0.95, 0.25, 0.2, 1)
            let outside = SIMD4<Float>(0.95, 0.6, 0.1, 1)
            let marked = SIMD4<Float>(1, 1, 1, 0.99)
            let floor = j.sink
            // A gradient blend runs over the printed height of the object.
            var zLo: Float = 0, zHi: Float = 1
            if j.baseTop != nil, !j.raw.isEmpty {
                zLo = .greatestFiniteMagnitude; zHi = -.greatestFiniteMagnitude
                for v in j.raw { let z = place(v).z; zLo = min(zLo, z); zHi = max(zHi, z) }
                zLo = max(zLo, floor)
                if zHi - zLo < 0.01 { zHi = zLo + 0.01 }
            }
            @inline(__always) func baseAt(_ z: Float) -> SIMD4<Float> {
                guard let top = j.baseTop else { return j.base }
                let t = max(0, min(1, (z - zLo) / (zHi - zLo)))
                return j.base + (top - j.base) * t
            }
            @inline(__always) func put(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, painted: SIMD4<Float>?) {
                var nn = simd_cross(b - a, c - a)
                let len = simd_length(nn); if len > 0 { nn /= len }
                let overhang = nn.z < overhangLimit && !(a.z < floor + 0.05 && b.z < floor + 0.05 && c.z < floor + 0.05)
                // Alpha 0.99 marks colours of their own (painting, overhang,
                // outside): the layer-colour shader leaves those alone.
                let own: SIMD4<Float>? = !j.fits ? outside * marked : (painted.map { $0 * marked } ?? (overhang ? red * marked : nil))
                pos.append(toScene(a)); pos.append(toScene(b)); pos.append(toScene(c))
                let sn = toScene(nn); nor.append(sn); nor.append(sn); nor.append(sn)
                if let own {
                    col.append(own); col.append(own); col.append(own)
                } else {
                    col.append(baseAt(a.z)); col.append(baseAt(b.z)); col.append(baseAt(c.z))
                }
            }
            /// Only what stands above the bed is drawn; a triangle crossing it
            /// is cut there. Returns how many pieces were drawn.
            @inline(__always) func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, painted: SIMD4<Float>?) -> Int {
                if floor <= 0 || (a.z >= floor && b.z >= floor && c.z >= floor) { put(a, b, c, painted: painted); return 1 }
                if a.z < floor && b.z < floor && c.z < floor { return 0 }
                var poly: [SIMD3<Float>] = []
                let v = [a, b, c]
                for k in 0..<3 {
                    let p = v[k], q = v[(k + 1) % 3]
                    let ip = p.z >= floor, iq = q.z >= floor
                    if ip { poly.append(p) }
                    if ip != iq { var x = p + (q - p) * ((floor - p.z) / (q.z - p.z)); x.z = floor; poly.append(x) }
                }
                guard poly.count >= 3 else { return 0 }
                for k in 1..<(poly.count - 1) { put(poly[0], poly[k], poly[k + 1], painted: painted) }
                return poly.count - 2
            }
            var sources: [Int32]? = nil
            if let painting = j.painting {
                var src: [Int32] = []; src.reserveCapacity(n / 3)
                painting.forEachLeaf { a, b, c, st, s in
                    let n = add(place(a), place(b), place(c), painted: st > 0 ? (j.fuzzyView ? fuzzyColour : j.headCols[Int(st) - 1]) : nil)
                    for _ in 0..<n { src.append(s) }
                }
                sources = src
            } else {
                let raw = j.raw
                // Without painting, picking maps drawn triangles back to the
                // mesh through this list as soon as a cut changes the count.
                var src: [Int32] = []
                if floor > 0 { src.reserveCapacity(raw.count / 3) }
                for i in 0..<(raw.count / 3) {
                    let n = add(place(raw[i * 3]), place(raw[i * 3 + 1]), place(raw[i * 3 + 2]), painted: nil)
                    if floor > 0 { for _ in 0..<n { src.append(Int32(i)) } }
                }
                if floor > 0 { sources = src }
            }
            let count = pos.count
            let colData = col.withUnsafeBufferPointer { Data(buffer: $0) }
            let colSrc = SCNGeometrySource(data: colData, semantic: .color, vectorCount: count, usesFloatComponents: true,
                                           componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
            let idx = (0..<count).map { Int32($0) }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor), colSrc],
                                elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            gloss(g.firstMaterial, bands: true)
            g.firstMaterial?.isDoubleSided = true
            return (g, sources)
        }

        /// While painting, only the changed pieces are drawn — as a thin
        /// layer just above the surface — instead of rebuilding the whole
        /// object on every dab (1.5 million triangles made that lag). The
        /// full rebuild then runs in the background and replaces the layer.
        private var overlays: [UUID: SCNNode] = [:]

        private func showOverlay(_ o: ModelPlacement, originals: Set<Int32>) {
            guard !originals.isEmpty, let node = nodes[o.id],
                  let sel = o.paintSelector(parent.paintLayer) else { return }
            let j = job(for: o)
            let painting = sel.frozen
            let c0 = j.matrix.columns.0, c1 = j.matrix.columns.1, c2 = j.matrix.columns.2, c3 = j.matrix.columns.3
            @inline(__always) func place(_ v: SIMD3<Float>) -> SIMD3<Float> { let p = c0 * v.x + c1 * v.y + c2 * v.z + c3; return SIMD3(p.x, p.y, p.z) }
            var pos: [SCNVector3] = [], nor: [SCNVector3] = [], col: [SIMD4<Float>] = []
            painting.forEachLeaf(of: originals) { a0, b0, c0v, st, _ in
                var a = place(a0), b = place(b0), c = place(c0v)
                if j.sink > 0, a.z < j.sink, b.z < j.sink, c.z < j.sink { return }
                var n = simd_cross(b - a, c - a)
                let len = simd_length(n); guard len > 0 else { return }
                n /= len
                // Lifted a hair along the face so it covers the old colour.
                let lift = n * 0.04
                a += lift; b += lift; c += lift
                let colour = st > 0 ? (j.fuzzyView ? Self.fuzzyColour : j.headCols[Int(st) - 1]) : j.base
                pos.append(toScene(a)); pos.append(toScene(b)); pos.append(toScene(c))
                let sn = toScene(n); nor.append(sn); nor.append(sn); nor.append(sn)
                col.append(colour); col.append(colour); col.append(colour)
            }
            guard !pos.isEmpty else { return }
            let colData = col.withUnsafeBufferPointer { Data(buffer: $0) }
            let colSrc = SCNGeometrySource(data: colData, semantic: .color, vectorCount: col.count, usesFloatComponents: true,
                                           componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor), colSrc],
                                elements: [SCNGeometryElement(indices: (0..<Int32(pos.count)).map { $0 }, primitiveType: .triangles)])
            Self.gloss(g.firstMaterial)
            g.firstMaterial?.isDoubleSided = true
            let layer = overlays[o.id] ?? {
                let n = SCNNode()
                n.categoryBitMask = 4                  // never picked: hits map to the object's own triangles
                node.addChildNode(n)
                overlays[o.id] = n
                return n
            }()
            layer.geometry = g
        }

        private func dropOverlay(_ id: UUID) {
            overlays[id]?.removeFromParentNode()
            overlays[id] = nil
        }

        /// Background build; the result lands on the node only if nothing
        /// newer was requested meanwhile. The plate shows a spinner meanwhile.
        private func buildAsync(_ o: ModelPlacement) {
            let gen = (generation[o.id] ?? 0) + 1
            generation[o.id] = gen
            let j = job(for: o)
            let id = o.id
            let plate = parent.plate
            // sync() runs inside a SwiftUI update; publish the counter one tick later.
            DispatchQueue.main.async { plate.building += 1 }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let (g, src) = Self.build(j)
                DispatchQueue.main.async {
                    plate.building = max(0, plate.building - 1)
                    guard let self, self.generation[id] == gen, let node = self.nodes[id] else { return }
                    node.geometry = g
                    Self.tint(node, selected: plate.selectedID == id)
                    if let o = plate.objects.first(where: { $0.id == id }) { Self.styleVolume(node, o) }
                    self.applyBands(node)
                    self.leafSources[id] = src
                    // The new geometry has the painting: the overlay can go —
                    // unless a stroke is running on this object right now.
                    if self.painting?.id != id { self.dropOverlay(id) }
                }
            }
        }

        // MARK: picking

        private func object(at point: CGPoint) -> ModelPlacement? {
            guard let view else { return nil }
            let hits = view.hitTest(point, options: [.searchMode: NSNumber(value: SCNHitTestSearchMode.all.rawValue),
                                                     .categoryBitMask: NSNumber(value: 1)])
            for h in hits {
                if let id = h.node.name.flatMap(UUID.init), let o = parent.plate.objects.first(where: { $0.id == id }) { return o }
            }
            return nil
        }

        /// Where a screen point meets the bed plane (Z = 0), in bed coordinates.
        private func bedPoint(at point: CGPoint) -> SIMD2<Float>? {
            guard let view else { return nil }
            let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0))
            let far  = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
            // Scene Y is bed Z: intersect with y = 0.
            let dy = far.y - near.y
            guard abs(dy) > 1e-6 else { return nil }
            let t = -near.y / dy
            let x = near.x + (far.x - near.x) * t
            let z = near.z + (far.z - near.z) * t
            return SIMD2(x, -z)                       // scene z = -bed y
        }

        @objc func tapped(_ gr: UITapGestureRecognizer) {
            guard let view else { return }
            // A tap into the scene also puts the number pad away.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            let point = gr.location(in: view)
            let hits = view.hitTest(point, options: [.searchMode: NSNumber(value: SCNHitTestSearchMode.all.rawValue),
                                                     .categoryBitMask: NSNumber(value: 1)])
            if hits.first?.node.name == "tower" {
                parent.plate.towerSelected = true
                return
            }
            guard let hit = hits.first(where: { $0.node.name.flatMap(UUID.init) != nil }),
                  let id = hit.node.name.flatMap(UUID.init),
                  let obj = parent.plate.objects.first(where: { $0.id == id }) else {
                // Tap on empty space: keep the selection, nothing else.
                return
            }
            parent.plate.towerSelected = false
            if let head = parent.paintHead {
                parent.plate.selectedID = obj.id
                let orig = Int(leafSources[obj.id]?[safe: hit.faceIndex] ?? Int32(hit.faceIndex))
                if parent.brushRadius == nil {
                    obj.fill(from: orig, head: head, angle: parent.fillAngle, layer: parent.paintLayer)
                    showOverlay(obj, originals: obj.lastChanged)
                }
            } else if parent.faceMode {
                let sn = hit.localNormal
                var n = SIMD3<Float>(sn.x, -sn.z, sn.y)
                if simd_length(n) < 0.001 {
                    let v = obj.placed.vertices
                    let i = hit.faceIndex * 3
                    guard i + 2 < v.count else { return }
                    n = simd_cross(v[i + 1] - v[i], v[i + 2] - v[i])
                }
                parent.onFaceTap(obj, n)
            } else {
                parent.plate.selectedID = obj.id
            }
        }

        /// Long press on an object: select it and let the screen offer
        /// duplicate / remove. Not while painting — there a press is a dab.
        @objc func held(_ gr: UILongPressGestureRecognizer) {
            guard gr.state == .began, let view, parent.paintHead == nil, !parent.faceMode,
                  dragging == nil, painting == nil,
                  let obj = object(at: gr.location(in: view)) else { return }
            parent.plate.towerSelected = false
            parent.plate.selectedID = obj.id
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onLongPress(obj)
        }

        @objc func panned(_ gr: UIPanGestureRecognizer) {
            guard let view else { return }
            if draggingTower {
                switch gr.state {
                case .changed:
                    if let p = bedPoint(at: gr.location(in: view)) { parent.plate.moveTower(to: towerDragStart + (p - dragStartPoint)) }
                case .ended, .cancelled, .failed:
                    draggingTower = false
                    view.allowsCameraControl = true
                default: break
                }
                return
            }
            if let obj = painting {
                switch gr.state {
                case .changed:
                    brush(at: gr.location(in: view))
                case .ended, .cancelled, .failed:
                    showOverlay(obj, originals: obj.strokeTouched)
                    painting = nil
                    view.allowsCameraControl = true
                    obj.endStroke()
                default: break
                }
                return
            }
            guard let obj = dragging else { return }
            switch gr.state {
            case .changed:
                guard let p = bedPoint(at: gr.location(in: view)) else { return }
                obj.offset = dragStartOffset + (p - dragStartPoint)
                for (v, rel) in followers { v.offset = obj.offset + rel }
            case .ended, .cancelled, .failed:
                dragging = nil
                view.allowsCameraControl = true
            default: break
            }
        }

        /// One dab of the brush where the finger is; the object's geometry
        /// is refreshed a few times a second while the stroke runs.
        private func brush(at point: CGPoint) {
            guard let view, let obj = painting, let head = parent.paintHead, let radius = parent.brushRadius else { return }
            // Only this object, nearest hit — not every triangle of the plate.
            guard let objNode = nodes[obj.id] else { return }
            let hits = view.hitTest(point, options: [.searchMode: NSNumber(value: SCNHitTestSearchMode.closest.rawValue),
                                                     .rootNode: objNode,
                                                     .categoryBitMask: NSNumber(value: 1)])
            guard let hit = hits.first(where: { $0.node === objNode }) else { return }
            let w = hit.worldCoordinates
            let cam = view.pointOfView?.worldPosition ?? SCNVector3(0, 0, 0)
            let d = SIMD3<Float>(w.x - cam.x, w.y - cam.y, w.z - cam.z)
            let orig = Int(leafSources[obj.id]?[safe: hit.faceIndex] ?? Int32(hit.faceIndex))
            // The node sits lower by the sink; the mesh maths does not.
            obj.dab(atBed: SIMD3(w.x, -w.z, w.y + obj.sink), radius: radius, viewDir: SIMD3(d.x, -d.z, d.y), orig: orig, head: head, layer: parent.paintLayer)
            let now = CACurrentMediaTime()
            if now - lastPaintRefresh > 0.04 {
                showOverlay(obj, originals: obj.strokeTouched)
                lastPaintRefresh = now
            }
        }
    }
}

// MARK: Screen

/// Keeps the plate alive while the slicer screens come and go: leaving the
/// plate view to switch printers used to throw the model, its orientation and
/// its painting away.
final class SlicerSession: ObservableObject {
    static let shared = SlicerSession()
    @Published var plate: PlateModel? = nil
    /// Which printer the plate was built for, to notice a switch.
    var printerID: String = ""
    /// The saved project this plate belongs to, if it was saved or opened.
    @Published var projectID: String? = nil
    @Published var projectName: String = ""

    func start(mesh: TriMesh, printer: PrinterConfig) {
        let p = PlateModel(bed: BedSize.for(printer))
        p.towerEnabled = printer.type == .snapmakerU1
        applyTowerPosition(p, printer: printer)
        p.add(mesh)
        p.resetHistory()
        printerID = printer.id.uuidString
        projectID = nil
        projectName = ""
        plate = p
    }

    /// Opens a saved plate, with everything on it.
    /// The plate view opens right away with a "loading" badge; the models
    /// (and their painting) are read in the background and appear when ready.
    @discardableResult
    func open(_ project: PlateProject, printer: PrinterConfig) -> Bool {
        let bed = BedSize.for(printer)
        let p = PlateModel(bed: bed)
        p.towerEnabled = project.towerEnabled
        if let t = project.towerPos, t.count == 2 { p.towerPos = SIMD2(t[0], t[1]) }
        p.layerBands = project.layerBands ?? []
        p.pauseHeights = project.pauseHeights ?? []
        p.paintMixes = (project.paintMixes ?? []).prefix(PaintMix.maxSlots).map { $0 }
        p.loading = true
        plate = p
        printerID = printer.id.uuidString
        projectID = project.id
        projectName = project.name
        Task.detached(priority: .userInitiated) { [weak self] in
            let parsed = PlateStore.loadMeshes(project)
            await MainActor.run {
                p.adopt(PlateStore.placements(parsed, bed: bed))
                p.loading = false
                guard let self, self.plate === p else { return }
                if p.objects.isEmpty {
                    // Nothing could be read back (files gone): no empty plate
                    // left behind that can only be cleared.
                    if project.id == PlateStore.autosaveID { self.clear() } else { self.plate = nil }
                } else {
                    // The slicer's start page watches the session, not the
                    // plate — without this it kept showing an empty plate
                    // after a restart ("Continue editing" missing).
                    self.objectWillChange.send()
                }
            }
        }
        return true
    }

    /// Writes the plate away — under its own name, or under a new one.
    @discardableResult
    func save(as name: String, printer: PrinterConfig) -> Bool {
        guard let plate, !plate.objects.isEmpty else { return false }
        guard let p = try? PlateStore.save(plate: plate, printerID: printer.id.uuidString,
                                           name: name, id: projectID) else { return false }
        projectID = p.id
        projectName = p.name
        return true
    }

    /// Reopening with another printer chosen: same objects, new bed.
    func adopt(printer: PrinterConfig) {
        guard let p = plate, printerID != printer.id.uuidString else { return }
        p.setBed(BedSize.for(printer))
        p.towerEnabled = printer.type == .snapmakerU1
        applyTowerPosition(p, printer: printer)
        printerID = printer.id.uuidString
    }

    func clear() {
        plate = nil; printerID = ""; projectID = nil; projectName = ""
        PlateStore.delete(PlateStore.autosaveID)
    }

    /// App to the background: the plate is written away, so it is still there
    /// when iOS ends the app meanwhile ("Continue editing" after a restart).
    func autosave() {
        guard let plate, !plate.objects.isEmpty, !plate.loading else { return }
        guard (try? PlateStore.save(plate: plate, printerID: printerID, name: projectName, id: PlateStore.autosaveID)) != nil else { return }
        UserDefaults.standard.set(projectID, forKey: "plate_autosave_project")
    }

    /// After a restart: the plate that was open comes back (once).
    func restoreAutosave(printers: [PrinterConfig]) {
        guard plate == nil, let saved = PlateStore.read(PlateStore.autosaveID),
              let printer = printers.first(where: { $0.id.uuidString == saved.printerID }) ?? printers.first else { return }
        open(saved, printer: printer)
        // Still linked to the saved plate it came from (if any), not to the autosave.
        let link = UserDefaults.standard.string(forKey: "plate_autosave_project")
        projectID = link.flatMap { PlateStore.read($0) != nil ? $0 : nil }
        if projectID == nil { projectName = "" }
    }

    private func applyTowerPosition(_ p: PlateModel, printer: PrinterConfig) {
        if let saved = UserDefaults.standard.array(forKey: "wipe_tower_\(printer.name)") as? [Double], saved.count == 2 {
            p.towerPos = SIMD2(Float(saved[0]), Float(saved[1]))
        } else {
            p.towerPos = nil
        }
    }
}

struct ModelOrientView: View {
    let printerType: PrinterConfig.PrinterType
    var accentHex: String = "3B82F6"
    @ObservedObject var plate: PlateModel
    @EnvironmentObject var printerServices: PrinterServicesManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("app_language") private var appLanguage: String = "en"
    @State private var faceMode = false
    @State private var paintMode = false
    @State private var paintHead = 1
    @State private var paintBrush = false
    /// Which painting the brush works on.
    @State private var chosenPaintLayer: PaintLayer = .color
    /// What the brush works on. Without several heads there is no colour
    /// painting — only fuzzy skin and supports.
    private var paintLayer: PaintLayer {
        printerType == .snapmakerU1 || chosenPaintLayer != .color ? chosenPaintLayer : .fuzzy
    }
    /// Support brush: 1 = enforcer, 2 = blocker, 0 = erase (Orca's states).
    @State private var supportState = Int(SupportPaint.enforcer)
    /// Fuzzy skin: erase instead of paint.
    @State private var fuzzyErase = false
    /// Long-pressed object: offer duplicate / remove.
    @State private var pressed: ModelPlacement? = nil
    @State private var brushSize: Double = 6
    /// Fill tool: how far a facet may tilt against the tapped one and still be
    /// filled. Small keeps a face and the radius beside it apart.
    @AppStorage("paint_fill_angle") private var fillAngle: Double = 5
    @State private var confirmClear = false
    /// The tool whose panel is open above the icon row.
    enum Tool: String, Hashable, CaseIterable { case undo, head, rotate, face, sink, scale, paint, layers, mix, pause, arrange, role, reset }
    /// The tool bar as the user arranged it: shown tools in order, and the
    /// ones put away (comma lists of Tool raw values; empty = as delivered).
    @AppStorage("plate_tool_order") private var toolOrderRaw = ""
    @AppStorage("plate_tool_hidden") private var toolHiddenRaw = ""
    @State private var editingTools = false
    @State private var activeTool: Tool? = nil
    /// The line over the bed opened to its details.
    @State private var infoOpen = false
    @State private var showPicker = false
    @State private var loadError: String? = nil
    @State private var showSlice = false
    /// Saving the plate as a project.
    @ObservedObject private var session = SlicerSession.shared
    @State private var showShapes = false
    @State private var showScan = false
    @State private var showLibrary = false
    @ObservedObject private var recent = RecentModels.shared
    @State private var showPrintables = false
    @State private var askName = false
    @State private var nameText = ""
    @State private var savedFlash = false
    /// The "building view" badge, but only for builds that take a moment —
    /// small models rebuild faster than the badge could be read.
    @State private var showBuilding = false
    /// Size panel fields: mm per bed axis, percent per bed axis (lock open)
    /// or one percent for everything (lock closed). What is typed lives in
    /// `fieldText` and is applied when the field is left.
    enum SizeField: Hashable { case mm(Int), pct(Int), pctAll }
    @FocusState private var sizeFocus: SizeField?
    @State private var fieldText = ""
    /// Closed lock: every axis scales together, as in Orca.
    @AppStorage("scale_uniform") private var uniformScale = true
    /// How far one tap on a rotate arrow turns the object.
    @AppStorage("rotate_step") private var rotateStep: Double = 90
    /// Arrange panel, as in Orca: turn objects to save room, and the gap.
    @AppStorage("arrange_rotate") private var arrangeRotate = true
    @AppStorage("arrange_gap") private var arrangeGap: Double = 6
    var printerConfig: PrinterConfig? = nil

    init(plate: PlateModel, printerType: PrinterConfig.PrinterType, accentHex: String = "3B82F6", printerConfig: PrinterConfig? = nil) {
        self.printerType = printerType
        self.accentHex = accentHex
        self.printerConfig = printerConfig
        self.plate = plate
    }

    private var sel: ModelPlacement? { plate.selected }
    /// iPhone Duo open across, iPad in landscape: the tools as a column at the
    /// left edge — the bed keeps its height and every tool is in reach
    /// without scrolling.
    @ObservedObject private var duo = DuoState.shared
    private var sideTools: Bool {
        ((duo.isOpen || UIDevice.current.userInterfaceIdiom == .pad) && duo.isLandscape) || phoneLand
    }
    /// iPhone on its side: no title bar and no tool row below — the tools
    /// as a column on the left, Close/…/+/Next as a rail on the right, so
    /// the bed keeps the little height there is.
    @ObservedObject private var landscape = LandscapeSide.shared
    /// iPhone on its side: the object list drawn in from the right edge.
    @State private var listOpen = false
    /// Typing the sink depth directly (tap on the number).
    @State private var sinkEntryOpen = false
    @State private var sinkEntry = ""
    /// iPhone on its side: the tool column folded away to a thin handle.
    @AppStorage("plate_tools_hidden_land") private var toolsHidden = false
    /// A sideways swipe is under way: the button under the finger must not
    /// fire when it lifts.
    @State private var swiping = false
    private func swipeMoved(_ v: DragGesture.Value) {
        if abs(v.translation.width) > 12, abs(v.translation.width) > abs(v.translation.height) { swiping = true }
    }
    private func swipeEnded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { swiping = false }
    }
    /// Live offset while the drawer is being swiped.
    @State private var drawerDrag: CGFloat = 0
    /// iPhone upright, no tool open: the object chips swiped away (only the
    /// handle stays) or swiped up into a list of all objects.
    @State private var chipsHidden = false
    @State private var chipsExpanded = false
    private var phoneLand: Bool { landscape.phoneLandscape }
    /// An iPhone held upright (also the Duo upright, closed or open): the bed
    /// runs to the bottom edge, the tool ribbon and the open tool's card float
    /// over it on glass. The Duo on its side keeps the tool column.
    private var phonePortrait: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && !(duo.isFoldable && duo.isLandscape) && !phoneLand
    }
    /// iPhone Duo: the middle of the 3D view (global x) — the title is
    /// centred over it rather than squeezed next to "Close".
    @State private var sceneMidX: CGFloat? = nil
    private var toolColumn: some View {
        // Two columns: all eleven tools fit the 669 pt height without scrolling.
        // iPhone on its side: one column that scrolls — the bed needs the width.
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: phoneLand ? [GridItem(.fixed(74))] : [GridItem(.fixed(74), spacing: 8), GridItem(.fixed(74), spacing: 8)], spacing: 8) {
                toolButtons(width: 74)
            }
            .padding(.vertical, 10)
        }
        .frame(width: phoneLand ? 90 : 176)
        .background(.ultraThinMaterial)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }
    /// The printer's live channel info (U1): colour and material per head.
    private var service: PrinterService? { printerServices.services.first { $0.name == printerConfig?.name } }
    // Both sources survive the printer being offline: the channel info is
    // cached by PrinterService, the spool tile keeps its last content too.
    private func headColor(_ i: Int) -> Color? {
        if let hex = service?.slotColorHexes[safe: i], !hex.isEmpty { return Color(hex: hex) }
        if let slot = service?.filamentSlots[safe: i], slot.detected, slot.colorHex != "888888" { return Color(hex: slot.colorHex) }
        return nil
    }
    private func headLabel(_ i: Int) -> String {
        let m = service?.slotMaterials[safe: i] ?? ""
        if !m.isEmpty { return m }
        if let slot = service?.filamentSlots[safe: i], slot.detected, slot.material != "–" { return slot.material }
        return ""
    }
    private var headUIColors: [UIColor] {
        (0..<4).map { i in headColor(i).map { UIColor($0) } ?? UIColor(Color(hex: accentHex) ?? .blue) }
    }
    var body: some View {
        NavigationStack {
            AnyView(
            HStack(spacing: 0) {
            // iPhone on its side: the tools float over the bed instead (glassTools).
            if sideTools && !phoneLand { toolColumn }
            VStack(spacing: 0) {
                AnyView(
                ZStack(alignment: .topLeading) {
                    ModelSceneView(plate: plate, accent: UIColor(Color(hex: accentHex) ?? .blue),
                                   headColors: printerType == .snapmakerU1 ? headUIColors : [], faceMode: faceMode,
                                   paintHead: paintMode ? (paintLayer == .fuzzy ? (fuzzyErase ? 0 : 1) : paintLayer == .support ? supportState : paintHead) : nil,
                                   brushRadius: paintMode && paintBrush ? Float(brushSize) : nil,
                                   fillAngle: Float(fillAngle), paintLayer: paintMode ? paintLayer : .color,
                                   onLongPress: { o in pressed = o }) { obj, normal in
                        haptic(.light)
                        plate.selectedID = obj.id
                        withAnimation { obj.layOnFace(normal: normal) }
                        faceMode = false
                    }
                    .background(Color.black.opacity(0.85))
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX.rounded() } action: { v in
                        if duo.isFoldable { sceneMidX = v }
                    }
                    .sheet(isPresented: $showShapes) {
                        let target = sel.flatMap { $0.isVolume ? plate.host(of: $0) : $0 }
                        ShapeSheet(headColors: printerType == .snapmakerU1 ? (0..<4).map { headColor($0) ?? Color.gray } : [],
                                   target: target?.name) { r in
                            withAnimation { plate.addShape(r, on: target) }
                        }
                        .presentationDetents([.large])
                    }
                    .sheet(isPresented: $editingTools) {
                        ToolBarEditor(all: allTools, order: $toolOrderRaw, hidden: $toolHiddenRaw,
                                      icon: { icon(for: $0) }, title: { title(for: $0) })
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                    }
                    .confirmationDialog(pressed?.name ?? "", isPresented: Binding(get: { pressed != nil }, set: { if !$0 { pressed = nil } }),
                                        titleVisibility: .visible) {
                        if let o = pressed {
                            Button(lz(en: "Duplicate", de: "Duplizieren", fr: "Dupliquer", es: "Duplicar", pt: "Duplicar", it: "Duplica", zh: "复制", tr: "Çoğalt", ru: "Дублировать", pl: "Duplikuj")) {
                                haptic(.light); withAnimation { plate.duplicate(o.id) }
                            }
                            Button(lz(en: "Remove", de: "Entfernen", fr: "Supprimer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"), role: .destructive) {
                                haptic(.light); plate.remove(o.id)
                            }
                        }
                        Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
                    }

                    // One quiet line over the bed: what is selected and how big.
                    // A tap opens the details; warnings show as small signs in
                    // the line. The tower's controls only appear once the tower
                    // itself is tapped — the bed stays as free as possible.
                    VStack(alignment: .leading, spacing: 6) {
                        if plate.showsTower && plate.towerSelected {
                            // The tower tapped: the line is about the tower now.
                            HStack(spacing: 6) {
                                Image(systemName: "square.stack.3d.up.fill").font(.caption).foregroundColor(towerProblem ? .red : .teal)
                                Text(lz(en: "Prime tower", de: "Reinigungsturm", fr: "Tour de purge", es: "Torre de purga", pt: "Torre de purga", it: "Torre di spurgo", zh: "擦料塔", tr: "Temizleme kulesi", ru: "Черновая башня", pl: "Wieża czyszcząca"))
                                    .font(.caption.weight(.semibold)).lineLimit(1)
                                if towerProblem {
                                    Text(plate.towerNearEdge
                                         ? lz(en: "too close to the edge", de: "zu nah am Rand", fr: "trop près du bord", es: "demasiado cerca del borde", pt: "perto demais da borda", it: "troppo vicino al bordo", zh: "离边缘太近", tr: "kenara çok yakın", ru: "слишком близко к краю", pl: "za blisko krawędzi")
                                         : lz(en: "touches a part", de: "berührt ein Teil", fr: "touche une pièce", es: "toca una pieza", pt: "toca uma peça", it: "tocca un pezzo", zh: "碰到零件", tr: "bir parçaya değiyor", ru: "касается детали", pl: "dotyka części"))
                                        .font(.caption).foregroundColor(.red).lineLimit(1)
                                }
                            }
                            towerBar
                        } else {
                        Button { haptic(.light); withAnimation(.snappy(duration: 0.25)) { infoOpen.toggle() } } label: {
                            HStack(spacing: 6) {
                                if let s = sel {
                                    if s.isVolume {
                                        Image(systemName: s.role.icon).font(.caption.weight(.semibold)).foregroundColor(Color(s.role.colour))
                                    }
                                    Text(s.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    let size = s.placedSize
                                    Text(String(format: "%.0f × %.0f × %.0f mm", size.x, size.y, size.z))
                                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                                } else {
                                    Text("\(plate.objects.count) " + lz(en: "objects", de: "Objekte", fr: "objets", es: "objetos", pt: "objetos", it: "oggetti", zh: "个对象", tr: "nesne", ru: "объектов", pl: "obiektów"))
                                        .font(.caption.weight(.semibold)).lineLimit(1)
                                }
                                if !plate.allFit {
                                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.orange)
                                }
                                if towerProblem {
                                    Image(systemName: "square.stack.3d.up.fill").font(.caption).foregroundColor(.red)
                                }
                                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(infoOpen ? 180 : 0))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(lz(en: "Shows details", de: "Zeigt Details", fr: "Affiche les détails", es: "Muestra detalles", pt: "Mostra detalhes", it: "Mostra dettagli", zh: "显示详情", tr: "Ayrıntıları gösterir", ru: "Показывает подробности", pl: "Pokazuje szczegóły"))
                        if infoOpen {
                            Text("\(plate.objects.count) " + lz(en: "objects", de: "Objekte", fr: "objets", es: "objetos", pt: "objetos", it: "oggetti", zh: "个对象", tr: "nesne", ru: "объектов", pl: "obiektów") +
                             " · \(plate.objects.reduce(0) { $0 + $1.mesh.triangleCount }) " +
                             lz(en: "triangles", de: "Dreiecke", fr: "triangles", es: "triángulos", pt: "triângulos", it: "triangoli", zh: "三角形", tr: "üçgen", ru: "треугольников", pl: "trójkątów"))
                                .font(.caption2).foregroundStyle(.secondary)
                            if !plate.allFit {
                                Label(lz(en: "Outside the print volume", de: "Außerhalb des Druckraums", fr: "Hors du volume d'impression", es: "Fuera del volumen de impresión", pt: "Fora do volume de impressão", it: "Fuori dal volume di stampa", zh: "超出打印范围", tr: "Baskı hacminin dışında", ru: "За пределами области печати", pl: "Poza obszarem druku"),
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).foregroundColor(.orange)
                            }
                        }
                        if towerProblem && infoOpen {
                            Label(plate.towerNearEdge ? lz(en: "Prime tower too close to the bed edge — drag it inwards", de: "Reinigungsturm zu nah am Druckbettrand — nach innen ziehen", fr: "Tour de purge trop près du bord du plateau — déplace-la vers l'intérieur", es: "Torre de purga demasiado cerca del borde de la cama — muévela hacia dentro", pt: "Torre de purga demasiado perto da borda da mesa — arraste-a para dentro", it: "Torre di spurgo troppo vicina al bordo del piano — spostala verso l'interno", zh: "擦料塔离热床边缘太近——请向内拖动", tr: "Temizleme kulesi tabla kenarına çok yakın — içeri sürükle", ru: "Черновая башня слишком близко к краю стола — перетащите её внутрь", pl: "Wieża czyszcząca za blisko krawędzi stołu — przeciągnij ją do środka")
                                                      : lz(en: "Prime tower overlaps an object — drag it away", de: "Reinigungsturm überschneidet ein Objekt — wegziehen", fr: "La tour de purge chevauche un objet — déplace-la", es: "La torre de purga solapa un objeto — muévela", pt: "A torre de purga sobrepõe um objeto — arraste-a", it: "La torre di spurgo si sovrappone a un oggetto — spostala", zh: "擦料塔与对象重叠——请拖开", tr: "Temizleme kulesi bir nesneyle çakışıyor — uzağa sürükle", ru: "Черновая башня перекрывает объект — оттащите её", pl: "Wieża czyszcząca nachodzi na obiekt — odciągnij ją"),
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundColor(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if faceMode {
                            Label(lz(en: "Tap the face that should lie on the bed", de: "Tippe auf die Fläche, die auf dem Bett liegen soll", fr: "Touche la face qui doit reposer sur le plateau", es: "Toca la cara que debe apoyarse en la cama", pt: "Toque na face que deve ficar na mesa", it: "Tocca la faccia che deve poggiare sul piano", zh: "点击要放在热床上的面", tr: "Tablaya yatması gereken yüzeye dokun", ru: "Нажмите на грань, которая должна лежать на столе", pl: "Stuknij ścianę, która ma leżeć na stole"),
                                  systemImage: "hand.tap.fill")
                                .font(.caption).foregroundColor(.yellow)
                        }
                        if towerProblem && infoOpen { towerBar }
                        }
                    }
                    // Closed: as wide as the line itself; open: room for the details.
                    .frame(maxWidth: (infoOpen || faceMode) ? (phonePortrait ? 320 : 380) : nil, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.leading, phoneLand ? sideInset(leading: true) + (toolsHidden ? 44 : 84) : 10)
                    .padding(.top, phoneLand ? 12 : 10).padding([.trailing, .bottom], 10)

                    if activeTool == .pause && !phoneLand {
                        PauseSlider(plate: plate)
                            // iPhone on its side: beside the tool column, clear of the
                            // drawer on the right and of the bed's middle.
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: phoneLand ? .leading : .trailing)
                            .padding(.leading, phoneLand ? sideInset(leading: true) + (toolsHidden ? 34 : 70) + 10 : 0)
                            .padding(.trailing, phoneLand ? 0 : 10)
                            .padding(.top, phoneLand ? 86 : 70).padding(.bottom, phoneLand ? 10 : (phonePortrait ? 300 : 12))
                    }
                    if activeTool == .layers && !phoneLand {
                        // Heights on the right, like the layer slider of the preview.
                        LayerBandSlider(plate: plate, color: { colourOf($0) })
                            // iPhone on its side: beside the tool column, clear of the
                            // drawer on the right and of the bed's middle.
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: phoneLand ? .leading : .trailing)
                            .padding(.leading, phoneLand ? sideInset(leading: true) + (toolsHidden ? 34 : 70) + 10 : 0)
                            .padding(.trailing, phoneLand ? 0 : 10)
                            .padding(.top, phoneLand ? 86 : 70).padding(.bottom, phoneLand ? 10 : (phonePortrait ? 300 : 12))
                    }

                    if plate.loading || showBuilding {
                        LoadingBadge(text: plate.loading
                                     ? lz(en: "Loading model…", de: "Modell wird geladen…", fr: "Chargement du modèle…", es: "Cargando modelo…", pt: "Carregando modelo…", it: "Carico il modello…", zh: "正在加载模型…", tr: "Model yükleniyor…", ru: "Загрузка модели…", pl: "Wczytywanie modelu…")
                                     : lz(en: "Building view…", de: "Ansicht wird aufgebaut…", fr: "Construction de la vue…", es: "Generando vista…", pt: "Montando a vista…", it: "Costruisco la vista…", zh: "正在生成视图…", tr: "Görünüm oluşturuluyor…", ru: "Построение вида…", pl: "Tworzenie widoku…"))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                )

                // Side tools: the bar below only when it has something (several
                // objects, an open tool panel).
                if !phoneLand && !phonePortrait && (!sideTools || activeTool != nil || plate.objects.count > 1) {
                    AnyView(controls)
                        // iPhone Duo: below the side column's buttons its
                        // strip is empty — the panel and the tool row run on
                        // into it instead of stopping short of it.
                        .ignoresSafeArea(.container, edges: duo.isFoldable ? DuoCoverInsets.coverSide : [])
                }
            }
            // iPhone on its side: the open tool's panel slides in over the
            // bed from the right and is swiped away again — closed, the bed
            // has the whole width.
            // The bed runs under everything, edge to edge; tools, actions and
            // the drawer float over it on liquid glass.
            .overlay(alignment: .leading) {
                if phoneLand {
                    AnyView(glassTools)
                        .padding(.leading, sideInset(leading: true)).padding(.vertical, 10)
                        .ignoresSafeArea()
                }
            }
            .overlay(alignment: .trailing) {
                if phoneLand {
                    HStack(alignment: .top, spacing: 10) {
                        AnyView(sideDrawer)
                        AnyView(actionRail)
                    }
                    .padding(.trailing, sideInset(leading: false)).padding(.vertical, 10)
                    .ignoresSafeArea()
                }
            }
            .overlay(alignment: .bottom) { if phonePortrait { AnyView(portraitDock) } }
            // While editing the plate a swipe at the bottom edge belongs to the
            // tools — iOS then needs a second swipe to switch apps or go home.
            .defersSystemGestures(on: .bottom)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: activeTool)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: listOpen)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: toolsHidden)
            }
            )
            .ignoresSafeArea(.container, edges: phoneLand ? .all : (phonePortrait ? .bottom : []))
            .animation(.easeInOut(duration: 0.25), value: sideTools)
            .toolbar(phoneLand ? .hidden : .visible, for: .navigationBar)
            .navigationTitle(lz(en: "Plate", de: "Druckplatte", fr: "Plateau", es: "Placa", pt: "Mesa", it: "Piano", zh: "打印板", tr: "Tabla", ru: "Стол", pl: "Płyta"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Upright (iPhone, Duo): no title — the system would draw it
                // dark on the dark 3D view. An empty principal keeps it away.
                if phonePortrait {
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                }
                // Duo on its side: a title over the 3D view. Upright the bar has
                // no room for it next to the buttons (as on the iPhone).
                // iPad: the system title was black on the dark 3D view.
                if !duo.isFoldable && !phonePortrait && !phoneLand {
                    ToolbarItem(placement: .principal) {
                        Text(lz(en: "Plate", de: "Druckplatte", fr: "Plateau", es: "Placa", pt: "Mesa", it: "Piano", zh: "打印板", tr: "Tabla", ru: "Стол", pl: "Płyta"))
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                }
                if duo.isFoldable && !phonePortrait {
                    ToolbarItem(placement: .principal) {
                        CentredBarTitle(targetMidX: sceneMidX) {
                            Text(lz(en: "Plate", de: "Druckplatte", fr: "Plateau", es: "Placa", pt: "Mesa", it: "Piano", zh: "打印板", tr: "Tabla", ru: "Стол", pl: "Płyta"))
                                .font(.headline)
                                .foregroundStyle(.white)          // over the dark 3D view
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij")) { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    saveMenu
                    addMenu
                    nextButton
                }
                // The number pad has no return key — give it one.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "OK", it: "Fine", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { sizeFocus = nil }
                        .font(.body.weight(.semibold))
                }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item]) { result in
                switch result {
                case .success(let url):
                    // Big STLs take a while: read off the main thread, spinner meanwhile.
                    plate.loading = true
                    Task.detached(priority: .userInitiated) {
                        let r = Result { try ModelLoader.load(url: url) }
                        if case .success = r { RecentModels.record(url, source: .files) }
                        await MainActor.run {
                            plate.loading = false
                            switch r {
                            case .success(let m): plate.add(m)
                            case .failure(let e): loadError = e.localizedDescription
                            }
                        }
                    }
                case .failure(let e): loadError = e.localizedDescription
                }
            }
            .alert(lz(en: "Could not open", de: "Konnte nicht geöffnet werden", fr: "Ouverture impossible", es: "No se pudo abrir", pt: "Não foi possível abrir", it: "Impossibile aprire", zh: "无法打开", tr: "Açılamadı", ru: "Не удалось открыть", pl: "Nie można otworzyć"),
                   isPresented: Binding(get: { loadError != nil }, set: { if !$0 { loadError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(loadError ?? "") }
            .fullScreenCover(isPresented: $showScan) {
                ScanFlowView { mesh in plate.add(mesh) }
            }
            .fullScreenCover(isPresented: $showPrintables) {
                SpaceBrowserView(site: .printables) { url in  // STL and 3MF, both as shapes
                    plate.loading = true
                    Task.detached(priority: .userInitiated) {
                        let r = Result { try ModelLoader.load(url: url) }
                        if case .success = r { RecentModels.record(url, source: .printables) }
                        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                        await MainActor.run {
                            plate.loading = false
                            switch r {
                            case .success(let m): plate.add(m)
                            case .failure(let e): loadError = e.localizedDescription
                            }
                        }
                    }
                }
            }
            .fullScreenCover(isPresented: $showLibrary) {
                if LibraryConfig.thingiverseInBrowser {
                    SpaceBrowserView(site: .thingiverse) { url in  // STL and 3MF, both as shapes
                        plate.loading = true
                        Task.detached(priority: .userInitiated) {
                            let r = Result { try ModelLoader.load(url: url) }
                            if case .success = r { RecentModels.record(url, source: .thingiverse) }
                            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                            await MainActor.run {
                                plate.loading = false
                                switch r {
                                case .success(let m): plate.add(m)
                                case .failure(let e): loadError = e.localizedDescription
                                }
                            }
                        }
                    }
                } else {
                LibraryView { url in
                    plate.loading = true
                    Task.detached(priority: .userInitiated) {
                        let r = Result { try ModelLoader.load(url: url) }
                        if case .success = r { RecentModels.record(url, source: .thingiverse) }
                        await MainActor.run {
                            plate.loading = false
                            switch r {
                            case .success(let m): plate.add(m)
                            case .failure(let e): loadError = e.localizedDescription
                            }
                        }
                    }
                }
                }
            }
            .plateNameAlert(lz(en: "Save plate", de: "Druckplatte speichern", fr: "Enregistrer le plateau", es: "Guardar la placa", pt: "Guardar a mesa", it: "Salva il piano", zh: "保存打印板", tr: "Tablayı kaydet", ru: "Сохранить стол", pl: "Zapisz płytę"),
                            isPresented: $askName, text: $nameText) { name in
                // "Save as" starts a project of its own.
                if session.projectName != name { session.projectID = nil }
                saveProject(named: name)
            }
            .overlay(alignment: .top) {
                if savedFlash {
                    Text(lz(en: "Saved", de: "Gespeichert", fr: "Enregistré", es: "Guardado", pt: "Guardado", it: "Salvato", zh: "已保存", tr: "Kaydedildi", ru: "Сохранено", pl: "Zapisano"))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .modifier(MixerSheets(show: $showMixer, full: $mixSlotsFull, heads: mixerHeads, headName: headName,
                                  forPalette: mixerPick == nil, forBrush: mixerForBrush, chose: mixerChose))
            .sheet(isPresented: $showSlice) {
                if let cfg = printerConfig {
                    SliceSettingsSheet(plate: plate, printer: cfg)
                }
            }
            // "Done" after a send closes the plate view as well; the tab bar
            // underneath then switches to the printer that got the file.
            .onReceive(NotificationCenter.default.publisher(for: .paxxShowPrinter)) { _ in dismiss() }
            .onChange(of: plate.selectedID) { _, _ in
                // A half-typed size belongs to the previous object: drop it.
                fieldText = ""; sizeFocus = nil
            }
            .task(id: plate.building > 0) {
                if plate.building > 0 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    if !Task.isCancelled { showBuilding = true }
                } else {
                    showBuilding = false
                }
            }
            .onChange(of: plate.towerPos) { _, p in
                guard let name = printerConfig?.name else { return }
                if let p { UserDefaults.standard.set([Double(p.x), Double(p.y)], forKey: "wipe_tower_\(name)") }
                else { UserDefaults.standard.removeObject(forKey: "wipe_tower_\(name)") }
            }
        }
    }

    /// One object as a chip: tap selects, the x removes, long press offers
    /// duplicate / remove.
    private func objectChip(_ o: ModelPlacement, fill: Bool) -> some View {
        let active = o.id == plate.selectedID
        return HStack(spacing: 4) {
            Text(o.name).font(.caption).lineLimit(1)
            if fill { Spacer(minLength: 0) }
            Button { haptic(.light); plate.remove(o.id) } label: {
                Image(systemName: "xmark.circle.fill").font(.caption)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: fill ? .infinity : nil)
        .background(Capsule().fill(active ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.15)))
        .foregroundColor(active ? .white : .primary)
        .contentShape(Capsule())
        .onTapGesture { plate.selectedID = o.id }
        .contextMenu {
            Button { withAnimation { plate.duplicate(o.id) } } label: {
                Label(lz(en: "Duplicate", de: "Duplizieren", fr: "Dupliquer", es: "Duplicar", pt: "Duplicar", it: "Duplica", zh: "复制", tr: "Çoğalt", ru: "Дублировать", pl: "Duplikuj"), systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) { plate.remove(o.id) } label: {
                Label(lz(en: "Remove", de: "Entfernen", fr: "Supprimer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
            }
        }
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 8) {
            // iPhone on its side, no tool open: the objects as a list.
            if plate.objects.count > 1 && phoneLand && activeTool == nil {
                objectList
            } else
            // Object chips: tap to select, the x removes. Swiped up (iPhone,
            // no tool open): all objects at once; swiped down: hidden.
            if plate.objects.count > 1 && !(chipsHidden && activeTool == nil && phonePortrait) {
                if chipsExpanded && activeTool == nil && phonePortrait {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(plate.objects) { o in objectChip(o, fill: true) }
                        }
                    }
                    .frame(maxHeight: UIScreen.main.bounds.height * 0.5)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(plate.objects) { o in objectChip(o, fill: false) }
                        }
                    }
                }
            }
            if let tool = activeTool {
                if phoneLand { sideHeader(tool) }
                // Type-erased: the panel switch is a very deep type, and together
                // with the rest of the plate view it overflowed the main thread's
                // stack on a real iPhone when SwiftUI resolved the body type.
                AnyView(panel(for: tool))
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.12)))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !sideTools && !phonePortrait { toolRow }
        }
        .padding(12)
        // iPhone: the glass around it is drawn by the drawer / the dock.
        .background(phoneLand || phonePortrait ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.ultraThinMaterial))
        .onTapGesture { sizeFocus = nil }
    }

    // MARK: Title-bar actions (also the right rail on an iPhone on its side)

    @ViewBuilder private var saveMenu: some View {
        Menu {
            Button {
                if session.projectName.isEmpty {
                    nameText = PlateStore.suggestedName(for: plate); askName = true
                } else {
                    saveProject(named: session.projectName)
                }
            } label: {
                Label(session.projectName.isEmpty
                      ? lz(en: "Save", de: "Speichern", fr: "Enregistrer", es: "Guardar", pt: "Guardar", it: "Salva", zh: "保存", tr: "Kaydet", ru: "Сохранить", pl: "Zapisz")
                      : lz(en: "Save \"\(session.projectName)\"", de: "„\(session.projectName)“ speichern", fr: "Enregistrer « \(session.projectName) »", es: "Guardar «\(session.projectName)»", pt: "Guardar \"\(session.projectName)\"", it: "Salva «\(session.projectName)»", zh: "保存“\(session.projectName)”", tr: "\"\(session.projectName)\" kaydet", ru: "Сохранить \"\(session.projectName)\"", pl: "Zapisz \"\(session.projectName)\""),
                      systemImage: "square.and.arrow.down")
            }
            Button {
                nameText = session.projectName.isEmpty ? PlateStore.suggestedName(for: plate) : session.projectName + " 2"
                askName = true
            } label: {
                Label(lz(en: "Save as…", de: "Speichern unter…", fr: "Enregistrer sous…", es: "Guardar como…", pt: "Guardar como…", it: "Salva con nome…", zh: "另存为…", tr: "Farklı kaydet…", ru: "Сохранить как…", pl: "Zapisz jako…"), systemImage: "square.and.arrow.down.on.square")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .disabled(plate.objects.isEmpty)
    }

    private func addRecent(_ e: RecentModel) {
        let url = recent.url(of: e)
        plate.loading = true
        Task.detached(priority: .userInitiated) {
            let r = Result { try ModelLoader.load(url: url) }
            await MainActor.run {
                plate.loading = false
                switch r {
                case .success(let m): plate.add(m); RecentModels.record(url, source: e.source)
                case .failure(let err): loadError = err.localizedDescription
                }
            }
        }
    }

    /// The tower is red: off the bed's edge or in a part.
    private var towerProblem: Bool { plate.showsTower && (plate.towerNearEdge || plate.towerCollides) }

    /// Shown while the tower is tapped: put it on a free spot, or print
    /// without it. Icons first, a short word each.
    private var towerBar: some View {
        HStack(spacing: 8) {
            Button {
                haptic(.light)
                withAnimation(.snappy) { plate.makeRoomForTower() }
                plate.objectWillChange.send()
            } label: {
                Label(lz(en: "Auto", de: "Automatisch", fr: "Auto", es: "Auto", pt: "Auto", it: "Auto", zh: "自动", tr: "Otomatik", ru: "Авто", pl: "Auto"),
                      systemImage: "wand.and.sparkles")
            }
            .buttonStyle(.borderedProminent)
            Button {
                haptic(.light)
                withAnimation(.snappy) { plate.towerEnabled = false; plate.towerSelected = false }
            } label: {
                Label(lz(en: "Remove", de: "Entfernen", fr: "Retirer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Убрать", pl: "Usuń"),
                      systemImage: "square.stack.3d.up.slash")
            }
            .buttonStyle(.bordered).tint(.red)
        }
        .font(.caption.weight(.semibold))
        .controlSize(.small)
    }

    @ViewBuilder private var addMenu: some View {
        Menu {
            Button { showShapes = true } label: {
                Label(lz(en: "Shape or text", de: "Form oder Text", fr: "Forme ou texte", es: "Forma o texto", pt: "Forma ou texto", it: "Forma o testo", zh: "形状或文字", tr: "Şekil veya metin", ru: "Фигура или текст", pl: "Kształt lub tekst"), systemImage: "square.on.circle")
            }
            Button { showPicker = true } label: {
                Label(lz(en: "Open model (STL or 3MF)", de: "Modell öffnen (STL oder 3MF)", fr: "Ouvrir un modèle (STL ou 3MF)", es: "Abrir modelo (STL o 3MF)", pt: "Abrir modelo (STL ou 3MF)", it: "Apri modello (STL o 3MF)", zh: "打开模型（STL 或 3MF）", tr: "Model aç (STL veya 3MF)", ru: "Открыть модель (STL или 3MF)", pl: "Otwórz model (STL lub 3MF)"), systemImage: "doc")
            }
            if LibraryConfig.entryVisible {
                Button { showLibrary = true } label: {
                    Label("Thingiverse", systemImage: "globe")
                }
            }
            Button { showPrintables = true } label: {
                Label("Printables", systemImage: "globe")
            }
            if ScanSupport.available {
                Button { showScan = true } label: {
                    Label("Scan to Duplicate", systemImage: "camera.viewfinder")
                }
            }
            if recent.entries.contains(where: { !$0.isProject }) {
                Menu {
                    ForEach(recent.entries.filter { !$0.isProject }.prefix(10)) { e in
                        Button { addRecent(e) } label: { Label(e.name, systemImage: e.icon) }
                    }
                } label: {
                    Label(lz(en: "Recently loaded", de: "Zuletzt geladen", fr: "Chargés récemment", es: "Cargados recientemente", pt: "Carregados recentemente", it: "Caricati di recente", zh: "最近加载", tr: "Son yüklenenler", ru: "Недавно загруженные", pl: "Ostatnio wczytane"), systemImage: "clock.arrow.circlepath")
                }
            }
        } label: { Image(systemName: "plus") }
    }

    @ViewBuilder private var nextButton: some View {
        Button(lz(en: "Next", de: "Weiter", fr: "Suivant", es: "Siguiente", pt: "Avançar", it: "Avanti", zh: "继续", tr: "İleri", ru: "Далее", pl: "Dalej")) { showSlice = true }
            .disabled(plate.objects.isEmpty)
    }

    private var closeTitle: String { lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij") }

    /// iPhone on its side: the title bar's buttons as a column on the right.
    /// iPhone on its side: Close / … / + as a floating glass pill top right,
    /// "Next" as a filled capsule at the bottom.
    private var actionRail: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel(closeTitle)
                saveMenu.font(.system(size: 19)).frame(width: 44, height: 44)
                addMenu.font(.system(size: 19)).frame(width: 44, height: 44)
            }
            .padding(6)
            .modifier(RailGlass())
            Spacer(minLength: 10)
            Button { haptic(.light); showSlice = true } label: {
                VStack(spacing: 2) {
                    Image(systemName: "arrow.right").font(.system(size: 18, weight: .bold))
                    Text(lz(en: "Next", de: "Weiter", fr: "Suivant", es: "Siguiente", pt: "Avançar", it: "Avanti", zh: "继续", tr: "İleri", ru: "Далее", pl: "Dalej"))
                        .font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(.white)
                .frame(width: 56, height: 64)
                .background(Capsule().fill(Color.accentColor.gradient))
                .shadow(color: Color.accentColor.opacity(0.45), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .disabled(plate.objects.isEmpty)
            .opacity(plate.objects.isEmpty ? 0.5 : 1)
        }
        .frame(width: 56)
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    /// iPhone upright: the open tool's card (and the object chips) over a
    /// floating glass ribbon of tools at the bottom. The card is swiped
    /// down to close the tool.
    private var portraitDock: some View {
        VStack(spacing: 8) {
            if activeTool != nil || plate.objects.count > 1 {
                VStack(spacing: 0) {
                    // The handle: swipe (or tap) to show / hide / enlarge the objects.
                    Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 4)
                        .padding(.vertical, chipsHidden && activeTool == nil ? 10 : 0).padding(.top, chipsHidden && activeTool == nil ? 0 : 8)
                        .frame(maxWidth: .infinity, minHeight: 20)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard activeTool == nil else { return }
                            haptic(.light)
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                                if chipsHidden { chipsHidden = false } else { chipsExpanded.toggle() }
                            }
                        }
                        .accessibilityLabel(lz(en: "Objects", de: "Objekte", fr: "Objets", es: "Objetos", pt: "Objetos", it: "Oggetti", zh: "对象", tr: "Nesneler", ru: "Объекты", pl: "Obiekty"))
                    // Objects swiped away: only the handle stays, slim.
                    if !(chipsHidden && activeTool == nil) {
                        ViewThatFits(in: .vertical) {
                            controls
                            ScrollView(.vertical, showsIndicators: false) { controls }
                        }
                    }
                }
                .modifier(RailGlass())
                .shadow(color: .black.opacity(0.25), radius: 16, y: 4)
                .offset(y: max(0, drawerDrag))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 14)
                        .onChanged { v in
                            if v.translation.height > abs(v.translation.width) { drawerDrag = v.translation.height }
                        }
                        .onEnded { v in
                            let vertical = abs(v.translation.height) > abs(v.translation.width)
                            let close = vertical && (v.translation.height > 70 || v.predictedEndTranslation.height > 180)
                            let open = vertical && (v.translation.height < -40 || v.predictedEndTranslation.height < -120)
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                                if close && activeTool != nil {
                                    haptic(.light); activeTool = nil; paintMode = false; faceMode = false
                                } else if close && plate.objects.count > 1 {
                                    // Objects only: a big list shrinks back, a row goes away.
                                    haptic(.light)
                                    if chipsExpanded { chipsExpanded = false } else { chipsHidden = true }
                                } else if open && activeTool == nil && plate.objects.count > 1 {
                                    haptic(.light)
                                    if chipsHidden { chipsHidden = false } else { chipsExpanded = true }
                                }
                                drawerDrag = 0
                            }
                        }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    groupedGlassTools(vertical: false)
                }
                .padding(6)
            }
            .modifier(RailGlass())
        }
        .padding(.horizontal, 10)
        // Clear of the home bar: a sideways swipe through the tools right at
        // the bottom edge switched apps instead.
        .padding(.bottom, 24)
    }

    /// iPhone on its side: distance from the screen edge — the camera
    /// cut-out's side keeps clear of it.
    private func sideInset(leading: Bool) -> CGFloat {
        (leading == landscape.islandOnLeft) ? 54 : 14
    }

    /// iPhone on its side: the tools as a slim floating glass column; a
    /// swipe to the left tucks it away to a small tab.
    @ViewBuilder private var glassTools: some View {
        if toolsHidden {
            toolHandle
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    groupedGlassTools(vertical: true)
                }
                .padding(6)
            }
            .frame(width: 70)
            .fixedSize(horizontal: true, vertical: false)
            .modifier(RailGlass())
            .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { swipeMoved($0) }.onEnded { v in
                swipeEnded()
                guard abs(v.translation.width) > abs(v.translation.height),
                      v.translation.width < -40 || v.predictedEndTranslation.width < -140 else { return }
                haptic(.light)
                toolsHidden = true
            })
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func glassToolButton(_ tool: Tool) -> some View {
        let active = activeTool == tool || (tool == .face && faceMode) || (tool == .paint && paintMode)
        let disabled = tool == .undo ? !canUndo : (sel == nil && tool != .arrange && tool != .mix)
        return Button { guard !swiping else { return }; haptic(.light); tap(tool) } label: {
            VStack(spacing: 3) {
                ZStack {
                    if tool == .head, let sel {
                        let wm = sel.wholeMix
                        let c = wm.map(colourOf) ?? headColor(sel.extruder - 1) ?? Color.secondary.opacity(0.35)
                        // A gradient shows both heads, bottom to top.
                        let fill: AnyShapeStyle = sel.ramp.map { r in
                            AnyShapeStyle(LinearGradient(colors: [colourOf(r.to), colourOf(r.from)], startPoint: .top, endPoint: .bottom))
                        } ?? sel.mix.map { g in
                            AnyShapeStyle(LinearGradient(colors: [headColor(g.head - 1) ?? .gray, c], startPoint: .top, endPoint: .bottom))
                        } ?? AnyShapeStyle(c)
                        Circle().fill(fill).frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(Color.white.opacity(active ? 0.9 : 0.35), lineWidth: active ? 1.5 : 0.5))
                            .overlay(Text(sel.ramp != nil ? "" : (wm.map(badge) ?? "\(sel.extruder)")).font(.system(size: wm == nil ? 12 : 9, weight: .bold))
                                .foregroundColor(UIColor(c).isLight ? .black : .white))
                    } else {
                        Image(systemName: icon(for: tool)).font(.system(size: 19, weight: .medium))
                    }
                }
                .frame(height: 26)
                Text(title(for: tool)).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 58, height: 54)
            .background {
                if active { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.accentColor.gradient) }
            }
            .foregroundStyle(active ? Color.white : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(title(for: tool))
    }

    /// iPhone (glass bars): the tools in the order of the work — undo; size
    /// and position; colour; the print itself — with small gaps between.
    private var toolGroups: [[Tool]] {
        let colour: [Tool] = printerType == .snapmakerU1 ? [.head, .paint, .layers] + (canPaintMix ? [.mix] : []) : [.paint]
        return [[.undo], [.scale, .rotate, .face, .sink, .arrange, .role], colour, [.pause, .reset]]
    }

    /// Every tool this printer has, in the delivered order.
    private var allTools: [Tool] { toolGroups.flatMap { $0 } }
    private var toolsCustomised: Bool { !toolOrderRaw.isEmpty || !toolHiddenRaw.isEmpty }
    private var hiddenTools: Set<Tool> { Set(toolHiddenRaw.split(separator: ",").compactMap { Tool(rawValue: String($0)) }) }
    /// The tools to show, in the user's order (new tools join at the end).
    private var shownTools: [Tool] {
        let all = allTools
        let saved = toolOrderRaw.split(separator: ",").compactMap { Tool(rawValue: String($0)) }.filter(all.contains)
        let ordered = saved + all.filter { !saved.contains($0) }
        return ordered.filter { !hiddenTools.contains($0) }
    }

    /// The last button of the bar: arrange and hide the tools.
    private func editToolsButton(vertical: Bool) -> some View {
        Button { haptic(.light); editingTools = true } label: {
            VStack(spacing: 3) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 19, weight: .medium)).frame(height: 26)
                Text(lz(en: "Edit", de: "Bearbeiten", fr: "Modifier", es: "Editar", pt: "Editar", it: "Modifica", zh: "编辑", tr: "Düzenle", ru: "Изменить", pl: "Edytuj"))
                    .font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 58, height: 54)
            .foregroundStyle(Color.accentColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lz(en: "Edit tools", de: "Werkzeuge bearbeiten", fr: "Modifier les outils", es: "Editar herramientas", pt: "Editar ferramentas", it: "Modifica strumenti", zh: "编辑工具", tr: "Araçları düzenle", ru: "Изменить инструменты", pl: "Edytuj narzędzia"))
    }

    @ViewBuilder private func groupedGlassTools(vertical: Bool) -> some View {
        if toolsCustomised {
            ForEach(shownTools, id: \.self) { tool in glassToolButton(tool) }
        } else {
            deliveredGlassTools(vertical: vertical)
        }
        Capsule().fill(Color.secondary.opacity(0.35))
            .frame(width: vertical ? 30 : 2, height: vertical ? 2 : 30)
            .padding(vertical ? .vertical : .horizontal, 3)
        editToolsButton(vertical: vertical)
    }

    @ViewBuilder private func deliveredGlassTools(vertical: Bool) -> some View {
        ForEach(Array(toolGroups.enumerated()), id: \.offset) { i, group in
            if i > 0 {
                Capsule().fill(Color.secondary.opacity(0.35))
                    .frame(width: vertical ? 30 : 2, height: vertical ? 2 : 30)
                    .padding(vertical ? .vertical : .horizontal, 3)
            }
            ForEach(group, id: \.self) { tool in glassToolButton(tool) }
        }
    }

    private var tools: [Tool] { toolsCustomised ? shownTools : deliveredTools }
    private var deliveredTools: [Tool] {
        printerType == .snapmakerU1 ? [.undo, .head, .rotate, .face, .sink, .scale, .paint, .layers] + (canPaintMix ? [.mix] : []) + [.pause, .arrange, .role, .reset] : [.undo, .rotate, .face, .sink, .scale, .paint, .pause, .arrange, .role, .reset]
    }

    /// One big icon per tool; a tap opens its panel (or acts at once).
    /// With this many tools a row of equal shares got small on a phone, so
    /// they keep a comfortable size and the row scrolls sideways like a
    /// ribbon; where they all fit (iPad) they share the width as before.
    private var toolRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { toolButtons(width: nil) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { toolButtons(width: 74) }
                    .padding(.horizontal, 2)
            }
            .scrollClipDisabled()
        }
    }

    @ViewBuilder private func toolButtons(width: CGFloat?) -> some View {
        ForEach(tools, id: \.self) { tool in
            let active = activeTool == tool || (tool == .face && faceMode) || (tool == .paint && paintMode)
            Button { guard !swiping else { return }; haptic(.light); tap(tool) } label: {
                VStack(spacing: 5) {
                    ZStack {
                        if tool == .head, let sel, let wm = sel.wholeMix {
                            Circle().fill(colourOf(wm))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5))
                                .frame(width: 28, height: 28)
                            Text(badge(wm)).font(.system(size: 11, weight: .bold))
                                .foregroundColor(UIColor(colourOf(wm)).isLight ? .black : .white)
                        } else if tool == .head, let sel, let r = sel.ramp {
                            Circle().fill(LinearGradient(colors: [colourOf(r.to), colourOf(r.from)], startPoint: .top, endPoint: .bottom))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5))
                                .frame(width: 28, height: 28)
                        } else if tool == .head, let sel {
                            Circle().fill(sel.mix.map { m in
                                    AnyShapeStyle(LinearGradient(colors: [headColor(sel.extruder - 1) ?? .gray, headColor(m.head - 1) ?? .gray],
                                                                 startPoint: .leading, endPoint: .trailing))
                                } ?? AnyShapeStyle(headColor(sel.extruder - 1) ?? Color.secondary.opacity(0.35)))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5))
                                .frame(width: 28, height: 28)
                            Text("\(sel.extruder)").font(.system(size: 14, weight: .bold))
                                .foregroundColor((headColor(sel.extruder - 1).map { UIColor($0).isLight } ?? true) ? .black : .white)
                        } else {
                            Image(systemName: icon(for: tool)).font(.system(size: 26, weight: .medium))
                        }
                    }
                    .frame(height: 30)
                    Text(title(for: tool)).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(minWidth: 74, maxWidth: width ?? .infinity)
                .frame(width: width)
                .frame(height: 66)
                .background(RoundedRectangle(cornerRadius: 16).fill(active ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.15)))
                .foregroundColor(active ? .white : .primary)
            }
            .buttonStyle(.plain)
            .disabled(tool == .undo ? !canUndo : (sel == nil && tool != .arrange && tool != .mix))
            .opacity(tool == .undo && !canUndo ? 0.4 : 1)
        }
        Button { haptic(.light); editingTools = true } label: {
            VStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 26, weight: .medium)).frame(height: 30)
                Text(lz(en: "Edit", de: "Bearbeiten", fr: "Modifier", es: "Editar", pt: "Editar", it: "Modifica", zh: "编辑", tr: "Düzenle", ru: "Изменить", pl: "Edytuj"))
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(minWidth: 74, maxWidth: width ?? .infinity)
            .frame(width: width)
            .frame(height: 66)
            .background(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .foregroundColor(.accentColor)
        }
        .buttonStyle(.plain)
    }

    /// While painting the band's undo takes back strokes, otherwise plate steps.
    private var canUndo: Bool {
        paintMode ? (sel?.undoCount(paintLayer) ?? 0) > 0 : plate.undoSteps > 0
    }

    private func icon(for tool: Tool) -> String {
        switch tool {
        case .undo: return "arrow.uturn.backward"
        case .head: return "circle.fill"
        case .rotate: return "rotate.3d"
        case .sink: return "arrow.down.to.line"
        case .face: return "square.3.layers.3d.down.left"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        case .paint: return printerType == .snapmakerU1 ? "paintbrush.pointed.fill" : "aqi.medium"
        case .layers: return "slider.vertical.3"
        case .mix: return "paintpalette.fill"
        case .pause: return "pause.circle"
        case .arrange: return "rectangle.3.group"
        case .role: return "square.on.square.dashed"
        case .reset: return "arrow.counterclockwise"
        }
    }

    /// One support brush button: green enforcer, red blocker or eraser.
    private func supportChoice(_ state: Int, _ title: String, _ icon: String, _ colour: Color) -> some View {
        let on = supportState == state
        return Button { haptic(.light); supportState = state } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? Color.white : colour)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? (state == 0 ? Color.gray : colour) : Color.secondary.opacity(0.15)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func title(for tool: Tool) -> String {
        switch tool {
        case .undo: return lz(en: "Undo", de: "Rückgängig", fr: "Annuler", es: "Deshacer", pt: "Desfazer", it: "Annulla", zh: "撤销", tr: "Geri al", ru: "Отменить", pl: "Cofnij")
        case .head: return lz(en: "Head", de: "Kopf", fr: "Tête", es: "Cabezal", pt: "Cabeça", it: "Testa", zh: "喷头", tr: "Kafa", ru: "Головка", pl: "Głowica")
        case .rotate: return lz(en: "Rotate", de: "Drehen", fr: "Tourner", es: "Girar", pt: "Girar", it: "Ruota", zh: "旋转", tr: "Döndür", ru: "Повернуть", pl: "Obróć")
        case .face: return lz(en: "Lay flat", de: "Auflegen", fr: "À plat", es: "Apoyar", pt: "Apoiar", it: "Appoggia", zh: "放平", tr: "Düz yatır", ru: "Положить", pl: "Połóż płasko")
        case .sink: return lz(en: "Sink", de: "Absenken", fr: "Enfoncer", es: "Hundir", pt: "Afundar", it: "Abbassa", zh: "下沉", tr: "Göm", ru: "Опустить", pl: "Zatop")
        case .scale: return lz(en: "Scale", de: "Größe", fr: "Échelle", es: "Escala", pt: "Escala", it: "Scala", zh: "缩放", tr: "Ölçekle", ru: "Масштаб", pl: "Skaluj")
        case .paint: return lz(en: "Paint", de: "Bemalen", fr: "Peindre", es: "Pintar", pt: "Pintar", it: "Colora", zh: "上色", tr: "Boya", ru: "Раскрасить", pl: "Maluj")
        case .layers: return lz(en: "Layers", de: "Schichten", fr: "Couches", es: "Capas", pt: "Camadas", it: "Strati", zh: "分层", tr: "Katmanlar", ru: "Слои", pl: "Warstwy")
        case .mix: return lz(en: "Mix", de: "Mischen", fr: "Mélanger", es: "Mezclar", pt: "Misturar", it: "Mescola", zh: "混色", tr: "Karıştır", ru: "Смешать", pl: "Mieszaj")
        case .pause: return lz(en: "Pause", de: "Pause", fr: "Pause", es: "Pausa", pt: "Pausa", it: "Pausa", zh: "暂停", tr: "Duraklat", ru: "Пауза", pl: "Pauza")
        case .arrange: return lz(en: "Arrange", de: "Anordnen", fr: "Ranger", es: "Ordenar", pt: "Organizar", it: "Disponi", zh: "排列", tr: "Düzenle", ru: "Расставить", pl: "Rozmieść")
        case .role: return lz(en: "Type", de: "Art", fr: "Type", es: "Tipo", pt: "Tipo", it: "Tipo", zh: "类型", tr: "Tür", ru: "Тип", pl: "Typ")
        case .reset: return lz(en: "Reset", de: "Reset", fr: "Réinit.", es: "Restabl.", pt: "Repor", it: "Ripristina", zh: "重置", tr: "Sıfırla", ru: "Сброс", pl: "Resetuj")
        }
    }

    private func tap(_ tool: Tool) {
        sizeFocus = nil
        switch tool {
        case .undo:
            if paintMode { sel?.undoPaint(paintLayer) } else { withAnimation { plate.undo() } }
        case .reset:
            withAnimation { sel?.reset() }
            sel?.clearAllPaint()
        case .face:
            faceMode.toggle()
            if faceMode { paintMode = false; withAnimation { activeTool = nil } }
        default:
            // Another tool ends "lay flat" — only one tool is active at a time.
            faceMode = false
            withAnimation { activeTool = activeTool == tool ? nil : tool }
            paintMode = activeTool == .paint
            if paintMode {
                faceMode = false; paintHead = sel?.extruder ?? 1
            }
        }
    }

    /// Orca's arrange options: may objects be turned to need less room, and
    /// how far apart they stay. Arranging happens on the button.
    /// What the selected object is to the slicer — a printed part or a
    /// volume acting on the part it overlaps (Connect 1.8.1).
    @ViewBuilder private var rolePanel: some View {
        if let o = sel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(PartRole.allCases) { r in
                        let on = o.role == r
                        Button {
                            guard !swiping else { return }
                            haptic(.light)
                            withAnimation(.snappy) {
                                o.role = r
                                // A modifier that changes nothing helps nobody: solid infill to start with.
                                if r == .modifier && o.modifier.isEmpty { o.modifier = ["sparse_infill_density": "100%"] }
                            }
                            plate.objectWillChange.send()
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: r.icon).font(.system(size: 17, weight: .medium)).frame(height: 22)
                                Text(r.title).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(on ? Color(r.colour) : Color.secondary.opacity(0.13)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                if o.isVolume {
                    if let h = plate.host(of: o), o.role == .positive {
                        Label(lz(en: "Part of „\(h.name)“", de: "Gehört zu „\(h.name)“", fr: "Fait partie de « \(h.name) »", es: "Forma parte de «\(h.name)»", pt: "Faz parte de “\(h.name)”", it: "Fa parte di «\(h.name)»", zh: "属于“\(h.name)”", tr: "„\(h.name)“ parçasının bir parçası", ru: "Часть «\(h.name)»", pl: "Należy do „\(h.name)”"),
                              systemImage: "link")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else if let h = plate.host(of: o) {
                        Label(lz(en: "Acts on „\(h.name)“", de: "Wirkt auf „\(h.name)“", fr: "Agit sur « \(h.name) »", es: "Actúa sobre «\(h.name)»", pt: "Atua em “\(h.name)”", it: "Agisce su «\(h.name)»", zh: "作用于“\(h.name)”", tr: "„\(h.name)“ üzerinde etkili", ru: "Действует на «\(h.name)»", pl: "Działa na „\(h.name)”"),
                              systemImage: "link")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Label(lz(en: "Touches no part — move it into one", de: "Berührt kein Teil — schieb es hinein", fr: "Ne touche aucune pièce — place-le dedans", es: "No toca ninguna pieza: muévelo dentro", pt: "Não toca em nenhuma peça — mova-o para dentro", it: "Non tocca nessuna parte — spostalo dentro", zh: "未接触任何零件——请移入零件内", tr: "Hiçbir parçaya değmiyor — içine taşı", ru: "Не касается детали — переместите внутрь", pl: "Nie dotyka żadnej części — przesuń do środka"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundColor(.orange)
                    }
                    volumeHeightRow(o)
                    if o.role == .modifier { modifierRows(o) }
                }
            }
        }
    }

    /// A volume's height above the bed — it may float (a hole halfway up).
    @ViewBuilder private func volumeHeightRow(_ o: ModelPlacement) -> some View {
        let top = max(10, plate.parts.map { $0.placedSize.z - $0.sink }.max() ?? 10)
        let lift = Binding<Double>(get: { Double(-o.sink) }, set: { o.sink = Float(-$0); plate.objectWillChange.send() })
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.and.down").font(.caption).foregroundStyle(.secondary)
            Slider(value: lift, in: -Double(o.placedSize.z)...Double(top), step: 0.5)
            Text(String(format: "%.1f mm", -o.sink)).font(.caption.monospacedDigit()).frame(width: 56, alignment: .trailing)
        }
        .accessibilityLabel(lz(en: "Height above the bed", de: "Höhe über dem Bett", fr: "Hauteur au-dessus du plateau", es: "Altura sobre la cama", pt: "Altura sobre a mesa", it: "Altezza sopra il piano", zh: "离床高度", tr: "Tabla üstü yükseklik", ru: "Высота над столом", pl: "Wysokość nad stołem"))
    }

    /// What a modifier changes inside: infill, walls and (U1) the head.
    private var sameAsPart: String { lz(en: "as part", de: "wie Teil", fr: "comme pièce", es: "como pieza", pt: "como peça", it: "come parte", zh: "同零件", tr: "parça gibi", ru: "как деталь", pl: "jak część") }

    /// One modifier setting: "as part" or a value, one tap each.
    private func modifierChips(_ o: ModelPlacement, _ key: String, _ values: [String], label: @escaping (String) -> String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach([""] + values, id: \.self) { v in
                    let on = (o.modifier[key] ?? "") == v
                    Button {
                        haptic(.light)
                        o.modifier[key] = v.isEmpty ? nil : v
                        plate.objectWillChange.send()
                    } label: {
                        Text(v.isEmpty ? sameAsPart : label(v)).font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).frame(height: 30)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(Capsule().fill(on ? Color.accentColor : Color.secondary.opacity(0.13)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// What a modifier changes inside: infill, walls and (U1) the head.
    @ViewBuilder private func modifierRows(_ o: ModelPlacement) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(lz(en: "Infill", de: "Füllung", fr: "Remplissage", es: "Relleno", pt: "Preenchimento", it: "Riempimento", zh: "填充", tr: "Dolgu", ru: "Заполнение", pl: "Wypełnienie"), systemImage: "square.grid.3x3.fill")
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            modifierChips(o, "sparse_infill_density", ["0%", "15%", "30%", "50%", "100%"]) { $0 }
            Label(lz(en: "Walls", de: "Wände", fr: "Parois", es: "Paredes", pt: "Paredes", it: "Pareti", zh: "墙层", tr: "Duvarlar", ru: "Стенки", pl: "Ściany"), systemImage: "square.dashed")
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            modifierChips(o, "wall_loops", ["1", "2", "3", "4", "6"]) { $0 }
            if printerType == .snapmakerU1 {
                Label(lz(en: "Head inside", de: "Kopf innen", fr: "Tête à l'intérieur", es: "Cabezal dentro", pt: "Cabeça dentro", it: "Testa all'interno", zh: "内部喷头", tr: "İçerideki kafa", ru: "Головка внутри", pl: "Głowica wewnątrz"), systemImage: "paintpalette")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                modifierChips(o, "extruder", ["1", "2", "3", "4"]) { headName(Int($0) ?? 1) }
            }
        }
    }

    @ViewBuilder private var arrangePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Decided up front: with or without a prime tower (several heads).
            if printerType == .snapmakerU1 {
                Toggle(isOn: Binding(get: { plate.towerEnabled }, set: { v in
                    haptic(.light)
                    withAnimation(.snappy) { plate.towerEnabled = v; if v { plate.towerPos = nil } }
                })) {
                    Label(lz(en: "Prime tower", de: "Reinigungsturm", fr: "Tour de purge", es: "Torre de purga", pt: "Torre de purga", it: "Torre di spurgo", zh: "擦料塔", tr: "Temizleme kulesi", ru: "Черновая башня", pl: "Wieża czyszcząca"),
                          systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.semibold))
                }
            }
            Toggle(isOn: $arrangeRotate) {
                Text(lz(en: "Rotate to save space", de: "Zum Platzsparen drehen", fr: "Tourner pour gagner de la place", es: "Girar para ahorrar espacio", pt: "Girar para poupar espaço", it: "Ruota per risparmiare spazio", zh: "旋转以节省空间", tr: "Yer kazanmak için döndür", ru: "Поворачивать для экономии места", pl: "Obracaj, by oszczędzić miejsce"))
                    .font(.caption.weight(.semibold))
            }
            if phoneLand {
                VStack(spacing: 2) {
                    HStack {
                        Text(lz(en: "Min. distance", de: "Mindestabstand", fr: "Distance min.", es: "Distancia mín.", pt: "Distância mín.", it: "Distanza min.", zh: "最小间距", tr: "Min. mesafe", ru: "Мин. расстояние", pl: "Min. odstęp"))
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.0f mm", arrangeGap)).font(.caption.monospacedDigit())
                    }
                    Slider(value: $arrangeGap, in: 0...30, step: 1).sliderTicks(arrangeGap, every: 1, in: 0...30)
                }
            } else {
            HStack(spacing: 10) {
                Text(lz(en: "Min. distance", de: "Mindestabstand", fr: "Distance min.", es: "Distancia mín.", pt: "Distância mín.", it: "Distanza min.", zh: "最小间距", tr: "Min. mesafe", ru: "Мин. расстояние", pl: "Min. odstęp"))
                    .font(.caption.weight(.semibold))
                Slider(value: $arrangeGap, in: 0...30, step: 1).sliderTicks(arrangeGap, every: 1, in: 0...30)
                Text(String(format: "%.0f mm", arrangeGap)).font(.caption.monospacedDigit()).frame(width: 46, alignment: .trailing)
            }
            }
            Button {
                haptic(.light)
                withAnimation { plate.arrange(gap: Float(arrangeGap), minimizeFootprint: arrangeRotate) }
            } label: {
                Label(lz(en: "Arrange", de: "Anordnen", fr: "Ranger", es: "Ordenar", pt: "Organizar", it: "Disponi", zh: "排列", tr: "Düzenle", ru: "Расставить", pl: "Rozmieść"), systemImage: "rectangle.3.group")
                    .fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(plate.objects.isEmpty)
        }
    }

    /// Lowering the object into the bed: what ends up below is cut off when
    /// slicing, which gives it a flat face to stand on.
    @ViewBuilder private var sinkPanel: some View {
        if let o = sel {
            let depth = Binding<Double>(get: { Double(o.sink) },
                                        set: { o.sink = min(max(0, Float($0)), o.maxSink) })
            if phoneLand {
                narrowSink(o, depth: depth)
            } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(lz(en: "Lower into the bed", de: "In die Platte absenken", fr: "Enfoncer dans le plateau", es: "Hundir en la placa", pt: "Afundar na mesa", it: "Abbassa nel piano", zh: "沉入打印板", tr: "Tablaya göm", ru: "Опустить в стол", pl: "Zatop w stole"))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f mm", o.sink)).font(.caption.monospacedDigit())
                }
                HStack(spacing: 10) {
                    // Plus raises the model, minus takes it deeper — the
                    // symbols follow the height, not the depth value.
                    Button { haptic(.light); depth.wrappedValue -= 0.1 } label: { Image(systemName: "plus.circle.fill").imageScale(.large) }
                        .buttonStyle(.plain).disabled(o.sink <= 0)
                    // A soft tick every full millimetre (SliderTicker).
                    Slider(value: depth, in: 0...Double(max(o.maxSink, 0.1)), step: 0.1) { o.sinkLive = $0 }
                        .sliderTicks(depth.wrappedValue, every: 1, in: 0...Double(max(o.maxSink, 0.1)))
                    Button { haptic(.light); depth.wrappedValue += 0.1 } label: { Image(systemName: "minus.circle.fill").imageScale(.large) }
                        .buttonStyle(.plain).disabled(o.sink >= o.maxSink)
                }
                // As it always was (upright, iPad): one line. (Landscape uses
                // narrowSink.) A Spacer inside an AnyLayout stretched both
                // ways and made the card fill the whole height.
                HStack {
                    Text(lz(en: "Contact area", de: "Auflagefläche", fr: "Surface d'appui", es: "Superficie de apoyo", pt: "Área de apoio", it: "Superficie d'appoggio", zh: "接触面积", tr: "Temas alanı", ru: "Площадь контакта", pl: "Powierzchnia styku")
                         + ": " + (o.sink > 0.001 ? String(format: "%.0f mm²", o.contactAreaCached()) : "–"))
                    Spacer()
                    Text(lz(en: "Print height", de: "Druckhöhe", fr: "Hauteur", es: "Altura", pt: "Altura", it: "Altezza", zh: "打印高度", tr: "Baskı yüksekliği", ru: "Высота печати", pl: "Wysokość druku")
                         + String(format: ": %.1f mm", o.placedSize.z - o.sink))
                }
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            }
        }
    }

    /// Lowering on an iPhone on its side: an upright slider — dragged down,
    /// the model sinks deeper; the depth and what it leaves beside it.
    private func narrowSink(_ o: ModelPlacement, depth: Binding<Double>) -> some View {
        let maxDepth = Double(max(o.maxSink, 0.1))
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(lz(en: "Lower into the bed", de: "In die Platte absenken", fr: "Enfoncer dans le plateau", es: "Hundir en la placa", pt: "Afundar na mesa", it: "Abbassa nel piano", zh: "沉入打印板", tr: "Tablaya göm", ru: "Опустить в стол", pl: "Zatop w stole"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                // Tap the number to type the depth directly.
                Button {
                    sinkEntry = String(format: "%.1f", o.sink).replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
                    sinkEntryOpen = true
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(String(format: "%.1f mm", o.sink))
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                        Image(systemName: "pencil").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .alert(lz(en: "Depth in the bed", de: "Tiefe in der Platte", fr: "Profondeur", es: "Profundidad", pt: "Profundidade", it: "Profondità", zh: "沉入深度", tr: "Tabladaki derinlik", ru: "Глубина в столе", pl: "Głębokość w stole"), isPresented: $sinkEntryOpen) {
                    TextField("mm", text: $sinkEntry).keyboardType(.decimalPad)
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
                    Button("OK") {
                        if let v = Double(sinkEntry.replacingOccurrences(of: ",", with: ".")) {
                            withAnimation { depth.wrappedValue = (v * 10).rounded() / 10 }
                        }
                    }
                } message: {
                    Text(String(format: lz(en: "0 – %.1f mm", de: "0 – %.1f mm", fr: "0 – %.1f mm", es: "0 – %.1f mm", pt: "0 – %.1f mm", it: "0 – %.1f mm", zh: "0 – %.1f mm", tr: "0 – %.1f mm", ru: "0 – %.1f мм", pl: "0 – %.1f mm"), o.maxSink))
                }
                HStack(spacing: 10) {
                    Button { haptic(.light); depth.wrappedValue -= 0.1 } label: {
                        Image(systemName: "chevron.up").font(.system(size: 15, weight: .bold))
                            .frame(width: 40, height: 34)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
                    }
                    .buttonStyle(.plain).disabled(o.sink <= 0).opacity(o.sink <= 0 ? 0.35 : 1)
                    .accessibilityLabel(lz(en: "Raise", de: "Anheben", fr: "Remonter", es: "Subir", pt: "Subir", it: "Alza", zh: "升高", tr: "Yükselt", ru: "Поднять", pl: "Podnieś"))
                    Button { haptic(.light); depth.wrappedValue += 0.1 } label: {
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                            .frame(width: 40, height: 34)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
                    }
                    .buttonStyle(.plain).disabled(o.sink >= o.maxSink).opacity(o.sink >= o.maxSink ? 0.35 : 1)
                    .accessibilityLabel(lz(en: "Lower", de: "Absenken", fr: "Enfoncer", es: "Hundir", pt: "Afundar", it: "Abbassa", zh: "下沉", tr: "Alçalt", ru: "Опустить", pl: "Opuść"))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(lz(en: "Contact area", de: "Auflagefläche", fr: "Surface d'appui", es: "Superficie de apoyo", pt: "Área de apoio", it: "Superficie d'appoggio", zh: "接触面积", tr: "Temas alanı", ru: "Площадь контакта", pl: "Powierzchnia styku")
                         + ": " + (o.sink > 0.001 ? String(format: "%.0f mm²", o.contactAreaCached()) : "–"))
                    Text(lz(en: "Print height", de: "Druckhöhe", fr: "Hauteur", es: "Altura", pt: "Altura", it: "Altezza", zh: "打印高度", tr: "Baskı yüksekliği", ru: "Высота печати", pl: "Wysokość druku")
                         + String(format: ": %.1f mm", o.placedSize.z - o.sink))
                }
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            VerticalDepthSlider(value: depth, maxValue: maxDepth, onEditing: { o.sinkLive = $0 })
                .frame(width: 44)
                .frame(minHeight: 178, maxHeight: .infinity)
        }
    }

    /// Writes the plate away and says so, briefly.
    private func saveProject(named name: String) {
        guard let cfg = printerConfig, session.save(as: name, printer: cfg) else { return }
        haptic(.light)
        withAnimation { savedFlash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation { savedFlash = false } }
    }

    @ViewBuilder private func panel(for tool: Tool) -> some View {
        switch tool {
        case .head:
            VStack(alignment: .leading, spacing: 6) {
                Text(lz(en: "Head that prints this object", de: "Kopf, der dieses Objekt druckt", fr: "Tête qui imprime cet objet", es: "Cabezal que imprime este objeto", pt: "Cabeça que imprime este objeto", it: "Testa che stampa questo oggetto", zh: "打印此对象的喷头", tr: "Bu nesneyi basan kafa", ru: "Головка, печатающая этот объект", pl: "Głowica drukująca ten obiekt"))
                    .font(.caption2).foregroundStyle(.secondary)
                let whole = sel?.wholeMix
                let ramp = sel?.ramp
                // With a gradient these choose its start (bottom).
                headRow(selected: ramp?.from ?? (whole == nil && sel?.mix == nil ? (sel?.extruder ?? 1) : -1)) { h in pickColour(h) }
                // A positive, negative part or modifier takes a plain head only:
                // mixed colours and ramps belong to the part itself.
                if sel?.isVolume != true {
                    mixChips(selected: ramp?.from ?? whole ?? -1) { v in pickColour(v) }
                    if let o = sel { rampRow(o) }
                }
            }
        case .sink:
            sinkPanel
        case .arrange:
            arrangePanel
        case .role:
            rolePanel
        case .mix:
            mixPanel
        case .layers:
            if phoneLand && !plate.layerBands.isEmpty {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) { layerRows }
                        LayerBandSlider(plate: plate, color: { colourOf($0) }, embedded: true)
                            .frame(height: 170)
                    }
                }
            } else { layersPanel }
        case .pause:
            if phoneLand && !plate.pauseHeights.isEmpty {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) { pauseRows }
                        PauseSlider(plate: plate, embedded: true)
                            .frame(height: 170)
                    }
                }
            } else { pausePanel }
        case .rotate:
            VStack(spacing: 8) {
                if phoneLand {
                    axisButtons("X", axis: SIMD3(1, 0, 0), color: .red)
                    axisButtons("Y", axis: SIMD3(0, 1, 0), color: .green)
                    axisButtons("Z", axis: SIMD3(0, 0, 1), color: .blue)
                } else {
                HStack(spacing: 8) {
                    axisButtons("X", axis: SIMD3(1, 0, 0), color: .red)
                    axisButtons("Y", axis: SIMD3(0, 1, 0), color: .green)
                    axisButtons("Z", axis: SIMD3(0, 0, 1), color: .blue)
                }
                }
                // Quarter turns are the common case, but not the only one.
                AnyLayout(phoneLand ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))) {
                    Text(lz(en: "Step", de: "Schritt", fr: "Pas", es: "Paso", pt: "Passo", it: "Passo", zh: "步进", tr: "Adım", ru: "Шаг", pl: "Krok"))
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $rotateStep) {
                        ForEach([90.0, 45.0, 15.0, 5.0, 1.0], id: \.self) { Text("\(Int($0))°").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        case .scale:
            if phoneLand { narrowScale } else {
            VStack(spacing: 8) {
                // Size in mm as placed on the bed (rotation counts). Lock
                // closed: one axis typed, the whole model follows. Lock open:
                // only that axis changes.
                HStack(spacing: 6) {
                    Button { haptic(.light); sizeFocus = nil; uniformScale.toggle() } label: {
                        Image(systemName: uniformScale ? "lock.fill" : "lock.open")
                            .font(.system(size: 14, weight: .semibold)).frame(width: 22, height: 22)
                    }
                    .buttonStyle(.bordered).controlSize(.small).tint(uniformScale ? .accentColor : .orange)
                    sizeField(.mm(0), label: "X", color: .red)
                    sizeField(.mm(1), label: "Y", color: .green)
                    sizeField(.mm(2), label: "Z", color: .blue)
                    Text("mm").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    if uniformScale {
                        sizeField(.pctAll, label: nil, color: .clear, width: 56)
                        Text("%").foregroundStyle(.secondary)
                        Spacer()
                        ForEach([50, 100, 200], id: \.self) { pct in
                            Button("\(pct) %") { haptic(.light); fieldText = ""; sizeFocus = nil; sel?.scale = SIMD3(repeating: Float(pct) / 100) }
                                .font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                        }
                    } else {
                        sizeField(.pct(0), label: "X", color: .red)
                        sizeField(.pct(1), label: "Y", color: .green)
                        sizeField(.pct(2), label: "Z", color: .blue)
                        Text("%").foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    if sizeFocus != nil {
                        Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "OK", it: "Fine", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { sizeFocus = nil }
                            .font(.caption.weight(.semibold))
                    }
                }
            }
            .onChange(of: sizeFocus) { old, new in
                if let old { apply(old) }
                if let new { fieldText = fieldValue(new) }
            }
            }
        case .paint:
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: Binding(get: { paintLayer }, set: { chosenPaintLayer = $0 })) {
                    if printerType == .snapmakerU1 {
                        Text(lz(en: "Colour", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor")).tag(PaintLayer.color)
                    }
                    Text("Fuzzy Skin").tag(PaintLayer.fuzzy)
                    Text("Support").tag(PaintLayer.support)
                }
                .pickerStyle(.segmented)
                if paintLayer == .support {
                    // Orca's support painting: green = support here, red = never here.
                    HStack(spacing: 6) {
                        supportChoice(Int(SupportPaint.enforcer), lz(en: "Enforce", de: "Erzwingen", fr: "Forcer", es: "Forzar", pt: "Forçar", it: "Forza", zh: "强制", tr: "Zorla", ru: "Добавить", pl: "Wymuś"),
                                      "plus.circle.fill", Color(red: 0.16, green: 0.78, blue: 0.33))
                        supportChoice(Int(SupportPaint.blocker), lz(en: "Block", de: "Blockieren", fr: "Bloquer", es: "Bloquear", pt: "Bloquear", it: "Blocca", zh: "阻止", tr: "Engelle", ru: "Запретить", pl: "Blokuj"),
                                      "nosign", Color(red: 0.45, green: 0.36, blue: 0.96))
                        supportChoice(0, lz(en: "Erase", de: "Radieren", fr: "Effacer", es: "Borrar", pt: "Apagar", it: "Cancella", zh: "擦除", tr: "Sil", ru: "Стереть", pl: "Wymaż"),
                                      "eraser", .secondary)
                    }
                } else if paintLayer == .fuzzy {
                    Picker("", selection: $fuzzyErase) {
                        Label(lz(en: "Paint", de: "Auftragen", fr: "Appliquer", es: "Aplicar", pt: "Aplicar", it: "Applica", zh: "涂抹", tr: "Boya", ru: "Раскрасить", pl: "Maluj"), systemImage: "paintbrush.pointed").tag(false)
                        Label(lz(en: "Erase", de: "Entfernen", fr: "Effacer", es: "Borrar", pt: "Apagar", it: "Cancella", zh: "擦除", tr: "Sil", ru: "Стереть", pl: "Wymaż"), systemImage: "eraser").tag(true)
                    }
                    .pickerStyle(.segmented)
                } else if phoneLand {
                    headDots(selected: paintHead) { h in paintHead = h }
                } else {
                    headRow(selected: paintHead) { h in paintHead = h }
                }
                if paintLayer == .color { mixPalette }
                if phoneLand {
                    Picker("", selection: $paintBrush) {
                        Text(lz(en: "Fill", de: "Füllen", fr: "Remplir", es: "Rellenar", pt: "Preencher", it: "Riempi", zh: "填充", tr: "Doldur", ru: "Заливка", pl: "Wypełnij")).tag(false)
                        Text(lz(en: "Brush", de: "Pinsel", fr: "Pinceau", es: "Pincel", pt: "Pincel", it: "Pennello", zh: "画笔", tr: "Fırça", ru: "Кисть", pl: "Pędzel")).tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                HStack(spacing: 10) {
                    // Undo on the far left, Clear (with a confirmation) on the far
                    // right — they must not sit next to each other.
                    Button { haptic(.light); sel?.undoPaint(paintLayer) } label: {
                        Image(systemName: "arrow.uturn.backward").imageScale(.large)
                            .frame(width: 36, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .disabled((sel?.undoCount(paintLayer) ?? 0) == 0)
                    .opacity((sel?.undoCount(paintLayer) ?? 0) == 0 ? 0.35 : 1)
                    .accessibilityLabel(lz(en: "Undo", de: "Rückgängig", fr: "Annuler", es: "Deshacer", pt: "Desfazer", it: "Annulla", zh: "撤销", tr: "Geri al", ru: "Отменить", pl: "Cofnij"))
                    if !phoneLand {
                    Picker("", selection: $paintBrush) {
                        Text(lz(en: "Fill", de: "Füllen", fr: "Remplir", es: "Rellenar", pt: "Preencher", it: "Riempi", zh: "填充", tr: "Doldur", ru: "Заливка", pl: "Wypełnij")).tag(false)
                        Text(lz(en: "Brush", de: "Pinsel", fr: "Pinceau", es: "Pincel", pt: "Pincel", it: "Pennello", zh: "画笔", tr: "Fırça", ru: "Кисть", pl: "Pędzel")).tag(true)
                    }
                    .pickerStyle(.segmented).frame(width: 140)
                    }
                    if paintBrush {
                        Slider(value: $brushSize, in: 1...25, step: 0.5).sliderTicks(brushSize, every: 1, in: 1...25)
                        Text(String(format: "%.0f", brushSize)).font(.caption).monospacedDigit().frame(width: 22, alignment: .trailing)
                    } else {
                        // Moving it repeats the last fill, so the effect is
                        // visible straight away instead of undo-and-tap-again.
                        Slider(value: $fillAngle, in: 1...60, step: 1)
                            .sliderTicks(fillAngle, every: 5, in: 1...60)
                        .onChange(of: fillAngle) { _, new in sel?.refill(angle: Float(new)) }
                        Text("\(Int(fillAngle))°").font(.caption).monospacedDigit().frame(width: 28, alignment: .trailing)
                    }
                    Button(role: .destructive) { confirmClear = true } label: {
                        Image(systemName: "trash").imageScale(.medium).frame(width: 36, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!(sel?.hasPaint(paintLayer) ?? false))
                    .opacity((sel?.hasPaint(paintLayer) ?? false) ? 1 : 0.35)
                    .accessibilityLabel(lz(en: "Clear painting", de: "Bemalung leeren", fr: "Effacer la peinture", es: "Borrar pintura", pt: "Limpar pintura", it: "Cancella colorazione", zh: "清除上色", tr: "Boyamayı temizle", ru: "Очистить раскраску", pl: "Wyczyść malowanie"))
                    .confirmationDialog(paintLayer == .fuzzy
                                        ? lz(en: "Remove all painted fuzzy skin on this object?", de: "Gesamtes gemaltes Fuzzy Skin dieses Objekts entfernen?", fr: "Supprimer tout le fuzzy skin peint de cet objet ?", es: "¿Quitar todo el fuzzy skin pintado de este objeto?", pt: "Remover todo o fuzzy skin pintado deste objeto?", it: "Rimuovere tutto il fuzzy skin dipinto di questo oggetto?", zh: "移除此对象上所有绘制的绒毛表面？", tr: "Bu nesnedeki tüm boyanmış Fuzzy Skin kaldırılsın mı?", ru: "Удалить всю нарисованную нечёткую оболочку на этом объекте?", pl: "Usunąć cały malowany Fuzzy Skin z tego obiektu?")
                                        : paintLayer == .support
                                        ? lz(en: "Remove all painted supports on this object?", de: "Gesamten gemalten Support dieses Objekts entfernen?", fr: "Supprimer tous les supports peints de cet objet ?", es: "¿Quitar todos los soportes pintados de este objeto?", pt: "Remover todos os suportes pintados deste objeto?", it: "Rimuovere tutti i supporti dipinti di questo oggetto?", zh: "移除此对象上所有绘制的支撑？", tr: "Bu nesnedeki tüm boyanmış destekler kaldırılsın mı?", ru: "Удалить всю нарисованную поддержку на этом объекте?", pl: "Usunąć wszystkie malowane podpory z tego obiektu?")
                                        : lz(en: "Remove all painting on this object?", de: "Gesamte Bemalung dieses Objekts entfernen?", fr: "Supprimer toute la peinture de cet objet ?", es: "¿Quitar toda la pintura de este objeto?", pt: "Remover toda a pintura deste objeto?", it: "Rimuovere tutta la colorazione di questo oggetto?", zh: "移除此对象的全部上色？", tr: "Bu nesnedeki tüm boyama kaldırılsın mı?", ru: "Удалить всю раскраску на этом объекте?", pl: "Usunąć całe malowanie z tego obiektu?"),
                                        isPresented: $confirmClear, titleVisibility: .visible) {
                        Button(lz(en: "Clear painting", de: "Bemalung leeren", fr: "Effacer", es: "Borrar", pt: "Limpar", it: "Cancella", zh: "清除", tr: "Boyamayı temizle", ru: "Очистить раскраску", pl: "Wyczyść malowanie"), role: .destructive) { sel?.clearPaint(paintLayer) }
                        Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private static func mm(_ v: Float) -> String { String(format: v >= 100 ? "%.0f" : "%.1f", v) }
    private static func pct(_ v: Float) -> String { String(format: abs(v - v.rounded()) < 0.05 ? "%.0f" : "%.1f", v) }

    /// What a size field shows while nobody types into it.
    private func fieldValue(_ f: SizeField) -> String {
        guard let s = sel else { return "" }
        switch f {
        case .mm(let a): return Self.mm(s.placedSize[a])
        case .pct(let a): return Self.pct(s.placedSize[a] / s.unitSize[a] * 100)
        case .pctAll: return Self.pct((s.scale.x + s.scale.y + s.scale.z) / 3 * 100)
        }
    }

    /// Size on an iPhone on its side: one row per axis (mm, and % when the
    /// axes are free), the lock and the quick percentages below.
    @ViewBuilder private var narrowScale: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<3, id: \.self) { a in
                HStack(spacing: 6) {
                    sizeField(.mm(a), label: ["X", "Y", "Z"][a], color: [Color.red, .green, .blue][a], width: 50)
                    Text("mm").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if !uniformScale {
                        sizeField(.pct(a), label: nil, color: .clear, width: 40)
                        Text("%").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button { haptic(.light); sizeFocus = nil; uniformScale.toggle() } label: {
                Label(uniformScale ? lz(en: "Proportional", de: "Proportional", fr: "Proportionnel", es: "Proporcional", pt: "Proporcional", it: "Proporzionale", zh: "等比", tr: "Orantılı", ru: "Пропорционально", pl: "Proporcjonalnie")
                                   : lz(en: "Axes free", de: "Achsen frei", fr: "Axes libres", es: "Ejes libres", pt: "Eixos livres", it: "Assi liberi", zh: "各轴独立", tr: "Eksenler serbest", ru: "Оси независимо", pl: "Osie niezależnie"),
                      systemImage: uniformScale ? "lock.fill" : "lock.open")
                    .font(.caption.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.small).tint(uniformScale ? .accentColor : .orange)
            if uniformScale {
                HStack(spacing: 6) {
                    sizeField(.pctAll, label: nil, color: .clear, width: 50)
                    Text("%").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    ForEach([50, 100, 200], id: \.self) { pct in
                        Button { haptic(.light); fieldText = ""; sizeFocus = nil; sel?.scale = SIMD3(repeating: Float(pct) / 100) } label: {
                            Text("\(pct) %").font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        .onChange(of: sizeFocus) { old, new in
            if let old { apply(old) }
            if let new { fieldText = fieldValue(new) }
        }
    }

    /// One size field: shows the current value until tapped, then what is
    /// typed; applying happens when the field is left.
    @ViewBuilder private func sizeField(_ f: SizeField, label: String?, color: Color, width: CGFloat = 52) -> some View {
        HStack(spacing: 3) {
            if let label { Text(label).font(.system(size: 11, weight: .bold)).foregroundColor(color) }
            TextField("0", text: Binding(get: { sizeFocus == f ? fieldText : fieldValue(f) }, set: { fieldText = $0 }))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: width)
                .focused($sizeFocus, equals: f)
                .monospacedDigit()
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
    }

    /// Put the typed value of a field onto the selected object.
    private func apply(_ f: SizeField) {
        guard let s = sel, let v = Float(fieldText.replacingOccurrences(of: ",", with: ".")), v > 0 else { return }
        switch f {
        case .mm(let a): s.setPlacedSize(axis: a, mm: v, uniform: uniformScale)
        case .pct(let a): s.setPlacedSize(axis: a, mm: v / 100 * s.unitSize[a], uniform: uniformScale)
        case .pctAll: s.scale = SIMD3(repeating: max(0.001, v / 100))
        }
    }

    /// The folded tool column: a slim strip with the active tool and a
    /// chevron; a tap or a swipe to the right brings the column back.
    private var toolHandle: some View {
        Button { haptic(.light); toolsHidden = false } label: {
            VStack(spacing: 8) {
                if let t = activeTool {
                    Image(systemName: icon(for: t)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accentColor)
                } else {
                    Image(systemName: "wrench.and.screwdriver").font(.system(size: 14, weight: .semibold))
                }
                Image(systemName: "chevron.compact.right").font(.system(size: 16, weight: .bold)).foregroundStyle(.secondary)
            }
            .frame(width: 34, height: 78)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(RailGlass())
        .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { v in
            if v.translation.width > 25 { haptic(.light); toolsHidden = false }
        })
        .accessibilityLabel(lz(en: "Show tools", de: "Werkzeuge zeigen", fr: "Afficher les outils", es: "Mostrar herramientas", pt: "Mostrar ferramentas", it: "Mostra strumenti", zh: "显示工具", tr: "Araçları göster", ru: "Показать инструменты", pl: "Pokaż narzędzia"))
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

    /// iPhone on its side: the drawer over the bed's right edge — the open
    /// tool's panel, or (no tool) the object list. Swipe right to close it;
    /// closed, a small handle with the object count stays at the edge and
    /// opens it with a tap or a swipe to the left.
    @ViewBuilder private var sideDrawer: some View {
        let toolOpen = activeTool != nil
        let many = plate.objects.count > 1
        if toolOpen || (many && listOpen) {
            HStack(spacing: 0) {
                Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 4, height: 36)
                    .padding(.leading, 6)
                // As tall as its content; scrolls only when that is taller
                // than the screen.
                // Lowering: the card takes the full height, so the slider gets
                // a long, fine travel.
                if activeTool == .sink {
                    controls.frame(width: 238).frame(maxHeight: .infinity, alignment: .top)
                } else {
                // Layers and pauses carry their height slider inside: wider.
                let w: CGFloat = activeTool == .layers && !plate.layerBands.isEmpty ? 250
                    : (activeTool == .pause && !plate.pauseHeights.isEmpty ? 290 : 238)
                ViewThatFits(in: .vertical) {
                    controls.frame(width: w)
                    ScrollView(.vertical, showsIndicators: false) { controls }.frame(width: w)
                }
                }
            }
            .modifier(RailGlass())
            .shadow(color: .black.opacity(0.25), radius: 18, y: 4)
            .offset(x: max(0, drawerDrag))
            .simultaneousGesture(
                DragGesture(minimumDistance: 14)
                    .onChanged { v in
                        swipeMoved(v)
                        if abs(v.translation.width) > abs(v.translation.height) { drawerDrag = v.translation.width }
                    }
                    .onEnded { v in
                        swipeEnded()
                        let close = abs(v.translation.width) > abs(v.translation.height)
                            && (v.translation.width > 70 || v.predictedEndTranslation.width > 180)
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                            if close {
                                haptic(.light)
                                if toolOpen { activeTool = nil; paintMode = false; faceMode = false } else { listOpen = false }
                            }
                            drawerDrag = 0
                        }
                    }
            )
            .transition(.move(edge: .trailing))
        } else if many {
            Button { haptic(.light); listOpen = true } label: {
                VStack(spacing: 5) {
                    Image(systemName: "chevron.compact.left").font(.system(size: 16, weight: .bold)).foregroundStyle(.secondary)
                    Image(systemName: "square.stack.3d.up").font(.system(size: 17, weight: .semibold))
                    Text("\(plate.objects.count)").font(.caption.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(Color.accentColor)
                .frame(width: 40).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(RailGlass())
            .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { v in
                if v.translation.width < -25 { haptic(.light); listOpen = true }
            })
            .accessibilityLabel(lz(en: "Objects", de: "Objekte", fr: "Objets", es: "Objetos", pt: "Objetos", it: "Oggetti", zh: "对象", tr: "Nesneler", ru: "Объекты", pl: "Obiekty"))
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    /// iPhone on its side with no tool open: every object on the plate, with
    /// the head it prints with; tap selects, the bin removes.
    private var objectList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accentColor)
                Text(lz(en: "Objects", de: "Objekte", fr: "Objets", es: "Objetos", pt: "Objetos", it: "Oggetti", zh: "对象", tr: "Nesneler", ru: "Объекты", pl: "Obiekty")).font(.headline)
                Spacer(minLength: 0)
                Text("\(plate.objects.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Button { haptic(.light); listOpen = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 22)).symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4).padding(.bottom, 2)
            ForEach(plate.objects) { o in
                let active = o.id == plate.selectedID
                HStack(spacing: 10) {
                    if printerType == .snapmakerU1 {
                        let c = headColor(o.extruder - 1) ?? Color.secondary.opacity(0.35)
                        Circle().fill(c).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                            .overlay(Text("\(o.extruder)").font(.system(size: 11, weight: .bold))
                                .foregroundColor(UIColor(c).isLight ? .black : .white))
                    } else {
                        Image(systemName: "cube").font(.system(size: 15))
                    }
                    Text(o.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { haptic(.light); plate.remove(o.id) } label: {
                        Image(systemName: "trash").font(.system(size: 13)).frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lz(en: "Remove", de: "Entfernen", fr: "Supprimer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"))
                }
                .padding(.leading, 12).padding(.trailing, 4).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(active ? Color.accentColor.opacity(0.9) : Color.secondary.opacity(0.13)))
                .foregroundColor(active ? .white : .primary)
                .contentShape(Rectangle())
                .onTapGesture { haptic(.light); plate.selectedID = o.id }
                .contextMenu {
                    Button { withAnimation { plate.duplicate(o.id) } } label: {
                        Label(lz(en: "Duplicate", de: "Duplizieren", fr: "Dupliquer", es: "Duplicar", pt: "Duplicar", it: "Duplica", zh: "复制", tr: "Çoğalt", ru: "Дублировать", pl: "Duplikuj"), systemImage: "plus.square.on.square")
                    }
                }
            }
        }
    }

    private func headerAdd(disabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button { haptic(.light); withAnimation { action() } } label: {
            Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.accentColor.gradient))
        }
        .buttonStyle(.plain)
        .disabled(disabled).opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(label)
    }

    /// iPhone on its side: the open tool's name over its panel, with a
    /// button that closes it again.
    private func sideHeader(_ tool: Tool) -> some View {
        HStack(spacing: 8) {
            if tool == .head, let o = sel {
                let c = headColor(o.extruder - 1) ?? Color.secondary.opacity(0.35)
                Circle().fill(c).frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                    .overlay(Text("\(o.extruder)").font(.system(size: 12, weight: .bold))
                        .foregroundColor(UIColor(c).isLight ? .black : .white))
            } else {
                Image(systemName: icon(for: tool)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
            Text(title(for: tool)).font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            // Layers / pauses with entries: "add" moves up here as a small +,
            // the card below keeps only the list and the slider.
            if tool == .layers && !plate.layerBands.isEmpty {
                headerAdd(disabled: plate.layerBands.count >= 4 || plate.printHeight <= 0.4,
                          label: lz(en: "Add colour", de: "Farbe hinzufügen", fr: "Ajouter une couleur", es: "Añadir color", pt: "Adicionar cor", it: "Aggiungi colore", zh: "添加颜色", tr: "Renk ekle", ru: "Добавить цвет", pl: "Dodaj kolor")) {
                    plate.addBand(heads: [1, 2, 3, 4])
                }
            } else if tool == .pause && !plate.pauseHeights.isEmpty {
                headerAdd(disabled: plate.printHeight <= 0.6,
                          label: lz(en: "Add pause", de: "Pause hinzufügen", fr: "Ajouter une pause", es: "Añadir pausa", pt: "Adicionar pausa", it: "Aggiungi pausa", zh: "添加暂停", tr: "Duraklatma ekle", ru: "Добавить паузу", pl: "Dodaj pauzę")) {
                    plate.addPause()
                }
            }
            Button { haptic(.light); withAnimation { activeTool = nil; paintMode = false } } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 22)).symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij"))
        }
        .padding(.horizontal, 4).padding(.top, 2)
    }

    /// Painting on an iPhone on its side: the heads as four colour dots in
    /// one row — switched often while painting, so they stay small.
    private func headDots(selected: Int, choose: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                let active = selected == i + 1
                let c = headColor(i) ?? Color.secondary.opacity(0.35)
                Button { guard !swiping else { return }; haptic(.light); choose(i + 1) } label: {
                    VStack(spacing: 3) {
                        Circle().fill(c).frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                            .overlay(Text("\(i + 1)").font(.system(size: 13, weight: .bold))
                                .foregroundColor(UIColor(c).isLight ? .black : .white))
                            .padding(3)
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: active ? 2.5 : 0))
                        Text(headLabel(i)).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(headName(i + 1))
            }
        }
    }

    /// The four heads with what is loaded in the printer: colour dot and material.
    /// iPhone on its side: one under the other, a full row each.
    @ViewBuilder private func headRow(selected: Int, choose: @escaping (Int) -> Void) -> some View {
        if phoneLand {
            VStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { i in
                    let active = selected == i + 1
                    Button { guard !swiping else { return }; haptic(.light); choose(i + 1) } label: {
                        HStack(spacing: 10) {
                            Circle().fill(headColor(i) ?? Color.secondary.opacity(0.3))
                                .overlay(Circle().strokeBorder(active ? Color.white.opacity(0.9) : Color.primary.opacity(0.3), lineWidth: active ? 1.5 : 0.5))
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(headName(i + 1)).font(.system(size: 14, weight: .semibold))
                                if !headLabel(i).isEmpty {
                                    Text(headLabel(i)).font(.system(size: 11)).opacity(0.75).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if active { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
                        }
                        .padding(.horizontal, 12).frame(height: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(active ? Color.accentColor.opacity(0.9) : Color.secondary.opacity(0.13)))
                        .foregroundColor(active ? .white : .primary)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        } else {
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in
                let active = selected == i + 1
                Button { haptic(.light); choose(i + 1) } label: {
                    HStack(spacing: 5) {
                        Circle().fill(headColor(i) ?? Color.secondary.opacity(0.3))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                            .frame(width: 12, height: 12)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(i + 1)").font(.system(size: 12, weight: .bold))
                            if !headLabel(i).isEmpty {
                                Text(headLabel(i)).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6).padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 10).fill(active ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.15)))
                    .foregroundColor(active ? .white : .primary)
                }.buttonStyle(.plain)
            }
        }
        }
    }

    // MARK: painted mixed colours (U1, PaxxMaker-Connect 1.7)

    /// The computer's slicer can print painted mixed colours (OrcaSlicer 2.5
    /// or Snapmaker Orca behind Connect 1.7) — as last seen.
    private var canPaintMix: Bool {
        printerType == .snapmakerU1
            && ConnectClient.Info.rememberedFeatures(printerName: printerConfig?.name ?? "").contains("paint_mix")
    }

    /// The heads the mixer may use: loaded ones, with colour and material.
    private var mixerHeads: [MixerHead] {
        let cols = headUIColors
        return (1...4).compactMap { h in
            guard headColor(h - 1) != nil else { return nil }
            return MixerHead(head: h, colour: cols[h - 1], material: headLabel(h - 1), label: headLabel(h - 1))
        }
    }

    /// The mixed colour the brush paints now, if any.
    private var paintingMix: PaintMix? {
        paintHead >= PaintMix.firstState ? plate.paintMixes[safe: paintHead - PaintMix.firstState] : nil
    }

    @State private var mixSlotsFull = false
    @State private var showMixer = false
    /// What the mixer's result is for: the brush, the object, a band — or
    /// (nil) just the plate's palette (the Mix tool).
    @State private var mixerPick: ((Int) -> Void)?
    @State private var mixerForBrush = false

    /// A head (1…4) or a mixed colour (5 + slot) as it looks with the
    /// spools loaded now.
    private func colourOf(_ v: Int) -> Color {
        if v >= PaintMix.firstState {
            if let m = plate.paintMixes[safe: v - PaintMix.firstState], m.isValid { return Color(m.colour(headUIColors)) }
            return Color.secondary
        }
        return headColor(v - 1) ?? Color.secondary
    }

    /// Short text on a colour dot: "2", or "1+3" for a mix.
    private func badge(_ v: Int) -> String {
        guard v >= PaintMix.firstState, let m = plate.paintMixes[safe: v - PaintMix.firstState], m.isValid else { return "\(v)" }
        return m.heads.map(String.init).joined(separator: "+")
    }

    /// The plate's mixed colours, in slot order (removed ones left out).
    private var paletteSlots: [Int] { plate.paintMixes.indices.filter { plate.paintMixes[$0].isValid } }

    /// Opens the mixer; a mixed colour it makes joins the palette and, with
    /// `pick`, is used at once.
    private func openMixer(_ pick: ((Int) -> Void)?, brush: Bool = false) {
        mixerPick = pick
        mixerForBrush = brush
        showMixer = true
    }

    private func mixerChose(_ c: PaintChoice) {
        let pick = mixerPick
        mixerPick = nil
        switch c {
        case .head(let h): pick?(h)
        case .mix(let m):
            if let k = plate.slot(for: m.canonical) { pick?(PaintMix.firstState + k) } else { mixSlotsFull = true }
        }
    }

    /// A head or a blend from the mixer becomes the brush.
    private func choose(_ c: PaintChoice) {
        mixerPick = { paintHead = $0 }
        mixerChose(c)
    }

    /// The plate's mixed colours as chips, plus "+" for a new one. Used by
    /// Head (whole object), Paint (brush) and Layers.
    @ViewBuilder private func mixChips(selected: Int, brush: Bool = false, choose pick: @escaping (Int) -> Void) -> some View {
        if canPaintMix, mixerHeads.count >= 2 {
            let cols = headUIColors
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(paletteSlots, id: \.self) { k in
                        let m = plate.paintMixes[k]
                        let v = PaintMix.firstState + k
                        let active = selected == v
                        Button {
                            guard !swiping else { return }
                            haptic(.light); pick(v)
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(Color(m.colour(cols))).frame(width: 22, height: 22)
                                    .overlay(Circle().strokeBorder(active ? Color.white.opacity(0.9) : Color.primary.opacity(0.3), lineWidth: active ? 1.5 : 0.5))
                                Text(m.heads.map(String.init).joined(separator: "+") + " · " + m.ratioText)
                                    .font(.caption2.weight(.semibold)).monospacedDigit()
                            }
                            .padding(.leading, 4).padding(.trailing, 9).padding(.vertical, 5)
                            .background(Capsule().fill(active ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.15)))
                            .foregroundColor(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(m.recipeText(headName))
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                    Button {
                        guard !swiping else { return }
                        haptic(.light); openMixer(pick, brush: brush)
                    } label: {
                        Label(paletteSlots.isEmpty
                              ? lz(en: "Mix a colour…", de: "Farbe mischen …", fr: "Mélanger…", es: "Mezclar color…", pt: "Misturar cor…", it: "Mescola colore…", zh: "混合颜色…", tr: "Renk karıştır…", ru: "Смешать цвет…", pl: "Zmieszaj kolor…")
                              : lz(en: "Mix", de: "Mischen", fr: "Mélanger", es: "Mezclar", pt: "Misturar", it: "Mescola", zh: "混色", tr: "Karıştır", ru: "Смешать", pl: "Mieszaj"),
                              systemImage: "paintpalette.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 1)
            }
        }
    }

    /// Paint: the mixed colours for the brush, and what the chosen one is.
    @ViewBuilder private var mixPalette: some View {
        mixChips(selected: paintHead, brush: true) { paintHead = $0 }
        if let m = paintingMix, m.isValid {
            Text(m.recipeText(headName)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// The Mix tool: the plate's mixed colours — made here, used in Head,
    /// Paint and Layers.
    @ViewBuilder private var mixPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mixerHeads.count < 2 {
                Label(lz(en: "Mixing needs at least two loaded heads.", de: "Zum Mischen müssen mindestens zwei Köpfe geladen sein.", fr: "Le mélange nécessite au moins deux têtes chargées.", es: "Para mezclar hacen falta al menos dos cabezales cargados.", pt: "Para misturar são precisas pelo menos duas cabeças carregadas.", it: "Per mescolare servono almeno due teste caricate.", zh: "混色至少需要两个已装料的喷头。", tr: "Karıştırma için en az iki yüklü kafa gerekir.", ru: "Для смешивания нужны минимум две заправленные головки.", pl: "Mieszanie wymaga co najmniej dwóch załadowanych głowic."),
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                let cols = headUIColors
                if paletteSlots.isEmpty {
                    Text(lz(en: "Mix colours from your loaded spools. They can then be used for a whole object (Head), for painting and for layers.",
                            de: "Mische Farben aus deinen geladenen Spulen. Du kannst sie dann für ein ganzes Objekt (Kopf), zum Bemalen und für Schichten verwenden.",
                            fr: "Mélange des couleurs à partir de tes bobines chargées. Utilise-les ensuite pour un objet entier (Tête), pour peindre et pour les couches.",
                            es: "Mezcla colores con tus bobinas cargadas. Luego puedes usarlos para un objeto entero (Cabezal), para pintar y para capas.",
                            pt: "Misture cores com os carretéis carregados. Depois use-as num objeto inteiro (Cabeça), para pintar e em camadas.",
                            it: "Mescola colori dalle bobine caricate. Poi usali per un intero oggetto (Testa), per colorare e per gli strati.",
                            zh: "用已装的料卷混合颜色，然后可用于整个对象（喷头）、上色和分层。", tr: "Yüklü makaralarından renk karıştır. Sonra bütün bir nesne (Kafa), boyama ve katmanlar için kullanılabilirler.", ru: "Смешивайте цвета из установленных катушек. Их затем можно использовать для целого объекта (Головка), для раскраски и для слоёв.", pl: "Mieszaj kolory z załadowanych szpul. Potem można ich użyć dla całego obiektu (Głowica), do malowania i dla warstw."))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(paletteSlots, id: \.self) { k in
                    let m = plate.paintMixes[k]
                    let used = plate.mixInUse(k)
                    HStack(spacing: 10) {
                        Circle().fill(Color(m.colour(cols))).frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.heads.map { headName($0) }.joined(separator: " + ") + " · " + m.ratioText)
                                .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            Text(used ? lz(en: "In use on this plate", de: "Auf dieser Platte verwendet", fr: "Utilisée sur ce plateau", es: "En uso en esta placa", pt: "Em uso nesta mesa", it: "In uso su questo piatto", zh: "此打印板正在使用", tr: "Bu tablada kullanılıyor", ru: "Используется на этом столе", pl: "Używane na tej płycie")
                                      : lz(en: "Not used yet", de: "Noch nicht verwendet", fr: "Pas encore utilisée", es: "Aún sin usar", pt: "Ainda não usada", it: "Non ancora usato", zh: "尚未使用", tr: "Henüz kullanılmadı", ru: "Пока не используется", pl: "Jeszcze nieużywane"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        // In use: painted faces name it — it stays until they are repainted.
                        Button(role: .destructive) {
                            haptic(.light)
                            withAnimation { plate.removeMix(k) }
                        } label: {
                            Image(systemName: "trash").frame(width: 34, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
                        }
                        .buttonStyle(.plain)
                        .disabled(used)
                        .opacity(used ? 0.3 : 1)
                        .accessibilityLabel(lz(en: "Remove", de: "Entfernen", fr: "Supprimer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"))
                    }
                }
                Button {
                    guard !swiping else { return }
                    haptic(.light); openMixer(nil)
                } label: {
                    Label(lz(en: "Mix a new colour…", de: "Neue Farbe mischen …", fr: "Mélanger une nouvelle couleur…", es: "Mezclar un color nuevo…", pt: "Misturar nova cor…", it: "Mescola un nuovo colore…", zh: "混合新颜色…", tr: "Yeni renk karıştır…", ru: "Смешать новый цвет…", pl: "Zmieszaj nowy kolor…"),
                          systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .disabled(paletteSlots.count >= PaintMix.maxSlots)
                if !paletteSlots.isEmpty {
                    Text(lz(en: "Use them under Head (whole object), Paint and Layers.",
                            de: "Verwende sie unter Kopf (ganzes Objekt), Bemalen und Schichten.",
                            fr: "Utilise-les sous Tête (objet entier), Peindre et Couches.",
                            es: "Úsalos en Cabezal (objeto entero), Pintar y Capas.",
                            pt: "Use-as em Cabeça (objeto inteiro), Pintar e Camadas.",
                            it: "Usali in Testa (oggetto intero), Colora e Strati.",
                            zh: "可在喷头（整个对象）、上色和分层中使用。", tr: "Kafa (bütün nesne), Boya ve Katmanlar altında kullan.", ru: "Используйте их в разделах Головка (весь объект), Раскрасить и Слои.", pl: "Używaj ich w Głowica (cały obiekt), Maluj i Warstwy."))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The colours a height band can print with: the heads and the mixes —
    /// each with its colour dot in front (a tick inside marks the chosen one).
    @ViewBuilder private func bandColourItems(_ b: Binding<LayerBand>) -> some View {
        let cols = headUIColors
        ForEach(0..<4, id: \.self) { i in
            Button { b.wrappedValue.head = i + 1 } label: {
                Label {
                    Text("\(i + 1)" + (headLabel(i).isEmpty ? "" : "  " + headLabel(i)))
                } icon: {
                    Self.menuDot(headColor(i).map { UIColor($0) } ?? .systemGray, selected: b.wrappedValue.head == i + 1)
                }
            }
        }
        if canPaintMix, mixerHeads.count >= 2 {
            Divider()
            ForEach(paletteSlots, id: \.self) { k in
                let m = plate.paintMixes[k]
                let v = PaintMix.firstState + k
                Button { b.wrappedValue.head = v } label: {
                    Label {
                        Text(m.heads.map(String.init).joined(separator: "+") + " · " + m.ratioText)
                    } icon: {
                        Self.menuDot(m.colour(cols), selected: b.wrappedValue.head == v)
                    }
                }
            }
            Button { openMixer { b.wrappedValue.head = $0 } } label: {
                Label(lz(en: "Mix a colour…", de: "Farbe mischen …", fr: "Mélanger…", es: "Mezclar color…", pt: "Misturar cor…", it: "Mescola colore…", zh: "混合颜色…", tr: "Renk karıştır…", ru: "Смешать цвет…", pl: "Zmieszaj kolor…"),
                      systemImage: "paintpalette.fill")
            }
        }
    }

    /// A coloured dot for menu rows (menus drop SwiftUI colours, so it is
    /// drawn as an image kept in its original colours).
    static func menuDot(_ c: UIColor, selected: Bool) -> Image {
        let size = CGSize(width: 22, height: 22)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            c.setFill(); ctx.cgContext.fillEllipse(in: r)
            UIColor.gray.withAlphaComponent(0.6).setStroke()
            ctx.cgContext.setLineWidth(1); ctx.cgContext.strokeEllipse(in: r)
            if selected {
                let tick = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
                    .withTintColor(c.isLight ? .black : .white, renderingMode: .alwaysOriginal)
                if let t = tick { t.draw(in: CGRect(x: (size.width - t.size.width) / 2, y: (size.height - t.size.height) / 2, width: t.size.width, height: t.size.height)) }
            }
        }
        return Image(uiImage: img).renderingMode(.original)
    }

    /// The mixer sheet and its "all slots taken" note, once for the view.
    private struct MixerSheets: ViewModifier {
        @Binding var show: Bool
        @Binding var full: Bool
        let heads: [MixerHead]
        let headName: (Int) -> String
        let forPalette: Bool
        let forBrush: Bool
        let chose: (PaintChoice) -> Void
        func body(content: Content) -> some View {
            content
                .sheet(isPresented: $show) {
                    PaintMixerSheet(heads: heads, headName: headName, onChoose: chose,
                                    actionTitle: forPalette ? lz(en: "Add to the plate's colours", de: "Zu den Farben der Platte", fr: "Ajouter aux couleurs du plateau", es: "Añadir a los colores de la placa", pt: "Adicionar às cores da mesa", it: "Aggiungi ai colori del piatto", zh: "加入打印板颜色", tr: "Tablanın renklerine ekle", ru: "Добавить к цветам стола", pl: "Dodaj do kolorów płyty")
                                        : forBrush ? nil : lz(en: "Use this colour", de: "Diese Farbe verwenden", fr: "Utiliser cette couleur", es: "Usar este color", pt: "Usar esta cor", it: "Usa questo colore", zh: "使用此颜色", tr: "Bu rengi kullan", ru: "Использовать этот цвет", pl: "Użyj tego koloru"),
                                    allowHead: !forPalette)
                        .presentationDetents([.large])
                }
                .alert(lz(en: "At most 14 mixed colours per plate", de: "Höchstens 14 Mischfarben pro Platte", fr: "14 couleurs mélangées au plus par plateau", es: "Como máximo 14 colores mezclados por placa", pt: "No máximo 14 cores misturadas por mesa", it: "Al massimo 14 colori misti per piatto", zh: "每个打印板最多 14 种混合色", tr: "Tabla başına en fazla 14 karışık renk", ru: "Не более 14 смешанных цветов на стол", pl: "Maksymalnie 14 mieszanych kolorów na płytę"),
                       isPresented: $full) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(lz(en: "Remove a mixed colour you no longer use in the Mix tool.",
                            de: "Entferne im Werkzeug „Mischen“ eine Mischfarbe, die du nicht mehr verwendest.",
                            fr: "Supprime dans l'outil Mélanger une couleur que tu n'utilises plus.",
                            es: "Quita en la herramienta Mezclar un color que ya no uses.",
                            pt: "Remova na ferramenta Misturar uma cor que já não usa.",
                            it: "Rimuovi nello strumento Mescola un colore che non usi più.",
                            zh: "在“混色”工具中移除不再使用的混合色。", tr: "Artık kullanmadığın karışık bir rengi Karıştır aracında kaldır.", ru: "Удалите неиспользуемый смешанный цвет в инструменте «Смешать».", pl: "Usuń nieużywany mieszany kolor w narzędziu Mieszaj."))
                }
        }
    }

    // MARK: colour mixing (U1, OrcaSlicer 2.5 via PaxxMaker-Connect 1.5)

    private func headName(_ h: Int) -> String {
        lz(en: "Head \(h)", de: "Kopf \(h)", fr: "Tête \(h)", es: "Cabezal \(h)", pt: "Cabeça \(h)", it: "Testa \(h)", zh: "喷头 \(h)", tr: "Kafa \(h)", ru: "Головка \(h)", pl: "Głowica \(h)")
    }

    /// Head tool: a colour for the selected object — a head, or a mixed
    /// colour over the whole object. With a gradient it is the start colour.
    private func pickColour(_ v: Int) {
        guard let o = sel else { return }
        o.mix = nil
        if var r = o.ramp {
            r.from = v
            o.ramp = r
            o.extruder = r.heads(mixes: plate.paintMixes).min() ?? o.extruder
            return
        }
        if v < PaintMix.firstState {
            if o.wholeMix != nil { o.paintWhole(state: 0) }
            o.extruder = v
        } else {
            o.paintWhole(state: v)
        }
    }

    /// The colours on offer, small: the loaded heads, the plate's mixed
    /// colours and "Mix" for a new one.
    @ViewBuilder private func colourDots(selected: Int, choose: @escaping (Int) -> Void) -> some View {
        let options = (1...4).filter { headColor($0 - 1) != nil } + paletteSlots.map { PaintMix.firstState + $0 }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { v in
                    let on = selected == v
                    let c = colourOf(v)
                    Button { guard !swiping else { return }; haptic(.light); choose(v) } label: {
                        Circle().fill(c).frame(width: 34, height: 34)
                            .overlay(Text(badge(v)).font(.system(size: v < PaintMix.firstState ? 13 : 9, weight: .bold))
                                .foregroundColor(UIColor(c).isLight ? .black : .white))
                            .overlay(Circle().strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.3), lineWidth: on ? 3 : 0.5))
                            .padding(2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Button { guard !swiping else { return }; haptic(.light); openMixer(choose) } label: {
                    Image(systemName: "paintpalette.fill").font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.secondary.opacity(0.15)))
                        .padding(2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lz(en: "Mix a colour…", de: "Farbe mischen …", fr: "Mélanger…", es: "Mezclar color…", pt: "Misturar cor…", it: "Mescola colore…", zh: "混合颜色…", tr: "Renk karıştır…", ru: "Смешать цвет…", pl: "Zmieszaj kolor…"))
            }
            .padding(.vertical, 1)
        }
    }

    /// Head tool, below the colours: the recipe of a mixed colour and one
    /// switch, "Gradient" — from the colour chosen above (bottom) to any
    /// other (top): a head or a mixed colour.
    @ViewBuilder private func rampRow(_ o: ModelPlacement) -> some View {
        let wholeMix = o.wholeMix.flatMap { plate.paintMixes[safe: $0 - PaintMix.firstState] }
        if let m = wholeMix, o.ramp == nil {
            Text(m.recipeText(headName)).font(.caption2).foregroundStyle(.secondary)
        }
        if canPaintMix, mixerHeads.count >= 2 {
            Toggle(isOn: Binding(get: { o.ramp != nil }, set: { on in
                haptic(.light)
                if on {
                    let start = o.wholeMix ?? o.extruder
                    // End: another colour of the plate, else another head.
                    let end = paletteSlots.map { PaintMix.firstState + $0 }.first { $0 != start }
                        ?? (1...4).first { $0 != start && headColor($0 - 1) != nil } ?? start
                    if o.wholeMix != nil { o.paintWhole(state: 0) }
                    o.mix = nil
                    o.ramp = ColourRamp(from: start, to: end)
                    o.extruder = o.ramp?.heads(mixes: plate.paintMixes).min() ?? o.extruder
                } else if let r = o.ramp {
                    o.ramp = nil
                    if r.from >= PaintMix.firstState { o.paintWhole(state: r.from) } else { o.extruder = r.from }
                }
            })) {
                Label(lz(en: "Gradient", de: "Farbverlauf", fr: "Dégradé", es: "Degradado", pt: "Gradiente", it: "Sfumatura", zh: "渐变", tr: "Renk geçişi", ru: "Градиент", pl: "Gradient"),
                      systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                    .font(.caption.weight(.semibold))
            }
            .tint(.accentColor)
            if let r = o.ramp {
                Text(lz(en: "Top colour", de: "Farbe oben", fr: "Couleur en haut", es: "Color arriba", pt: "Cor no topo", it: "Colore in alto", zh: "顶部颜色", tr: "Üst renk", ru: "Верхний цвет", pl: "Kolor górny"))
                    .font(.caption2).foregroundStyle(.secondary)
                colourDots(selected: r.to) { v in o.ramp?.to = v; o.extruder = o.ramp?.heads(mixes: plate.paintMixes).min() ?? o.extruder }
                HStack(spacing: 8) {
                    // Bottom → top, as it prints.
                    LinearGradient(colors: [colourOf(r.from), colourOf(r.to)], startPoint: .leading, endPoint: .trailing)
                        .frame(height: 22).clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                        .overlay(HStack {
                            Text(lz(en: "Bottom", de: "Unten", fr: "Bas", es: "Abajo", pt: "Base", it: "Basso", zh: "底部", tr: "Alt", ru: "Низ", pl: "Dół"))
                                .foregroundColor(UIColor(colourOf(r.from)).isLight ? .black : .white)
                            Spacer()
                            Text(lz(en: "Top", de: "Oben", fr: "Haut", es: "Arriba", pt: "Topo", it: "Alto", zh: "顶部", tr: "Üst", ru: "Верх", pl: "Góra"))
                                .foregroundColor(UIColor(colourOf(r.to)).isLight ? .black : .white)
                        }.font(.caption2.weight(.semibold)).padding(.horizontal, 8))
                    Button {
                        haptic(.light)
                        o.ramp = ColourRamp(from: r.to, to: r.from)
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").frame(width: 34, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lz(en: "Swap top and bottom", de: "Oben und unten tauschen", fr: "Inverser haut et bas", es: "Invertir arriba y abajo", pt: "Inverter topo e base", it: "Inverti alto e basso", zh: "上下互换", tr: "Üst ve altı değiştir", ru: "Поменять верх и низ", pl: "Zamień górę i dół"))
                }
                if r.from == r.to {
                    Text(lz(en: "Choose a different colour for the top.", de: "Wähle oben eine andere Farbe.", fr: "Choisis une autre couleur pour le haut.", es: "Elige otro color para arriba.", pt: "Escolha outra cor para o topo.", it: "Scegli un altro colore per l'alto.", zh: "请为顶部选择不同的颜色。", tr: "Üst için farklı bir renk seç.", ru: "Выберите другой цвет для верха.", pl: "Wybierz inny kolor dla góry."))
                        .font(.caption2).foregroundColor(.orange)
                }
            }
        }
    }

    /// The object's own head plus a second one, with the share and the look.
    @ViewBuilder private func mixControls(_ o: ModelPlacement) -> some View {
        Toggle(isOn: Binding(get: { o.mix != nil }, set: { on in
            haptic(.light)
            o.mix = on ? ObjectMix(head: (1...4).first { $0 != o.extruder } ?? 2) : nil
        })) {
            Label(lz(en: "Mix with a second head", de: "Mit zweitem Kopf mischen", fr: "Mélanger avec une 2e tête", es: "Mezclar con un 2.º cabezal", pt: "Misturar com 2.ª cabeça", it: "Mescola con una 2ª testa", zh: "与第二个喷头混色", tr: "İkinci bir kafayla karıştır", ru: "Смешать со второй головкой", pl: "Mieszaj z drugą głowicą"),
                  systemImage: "drop.halffull")
                .font(.caption.weight(.semibold))
        }
        .tint(.accentColor)
        if let m = o.mix {
            // Gradient and sub-layers: OrcaSlicer 2.5 only (Snapmaker Orca mixes
            // at a fixed rhythm). Shown while set, so they can be switched back.
            let known = ConnectClient.Info.rememberedFeatures(printerName: printerConfig?.name ?? "")
            let gradientOK = known.isEmpty || known.contains("mix_gradient")
            headRow(selected: m.head) { h in if h != o.extruder { o.mix?.head = h } }
            if gradientOK || m.gradient {
            Picker("", selection: Binding(get: { m.gradient }, set: { o.mix?.gradient = $0 })) {
                Text(lz(en: "Even", de: "Gleichmäßig", fr: "Uniforme", es: "Uniforme", pt: "Uniforme", it: "Uniforme", zh: "均匀", tr: "Eşit", ru: "Равномерно", pl: "Równo")).tag(false)
                Text(lz(en: "Gradient ↑", de: "Verlauf ↑", fr: "Dégradé ↑", es: "Degradado ↑", pt: "Gradiente ↑", it: "Sfumatura ↑", zh: "渐变 ↑", tr: "Renk geçişi ↑", ru: "Градиент ↑", pl: "Gradient ↑")).tag(true)
            }
            .pickerStyle(.segmented)
            }
            shareRow(m.gradient ? lz(en: "Bottom", de: "Unten", fr: "Bas", es: "Abajo", pt: "Base", it: "Basso", zh: "底部", tr: "Alt", ru: "Низ", pl: "Dół") : nil,
                     own: o.extruder, other: m.head, value: Binding(get: { m.share }, set: { o.mix?.share = $0 }))
            if m.gradient {
                shareRow(lz(en: "Top", de: "Oben", fr: "Haut", es: "Arriba", pt: "Topo", it: "Alto", zh: "顶部", tr: "Üst", ru: "Верх", pl: "Góra"),
                         own: o.extruder, other: m.head, value: Binding(get: { m.shareTop }, set: { o.mix?.shareTop = $0 }))
            }
            // OrcaSlicer only grades the blend within sub-layers — with whole
            // layers taking turns a gradient comes out 50/50. So a gradient
            // always uses them.
            if gradientOK || m.sublayer || m.gradient {
            Toggle(lz(en: "Fine sub-layers", de: "Feine Teilschichten", fr: "Sous-couches fines", es: "Subcapas finas", pt: "Subcamadas finas", it: "Sotto-strati fini", zh: "细分子层", tr: "İnce alt katmanlar", ru: "Тонкие подслои", pl: "Cienkie podwarstwy"),
                   isOn: Binding(get: { m.sublayer || m.gradient }, set: { o.mix?.sublayer = $0 }))
                .font(.caption).tint(.accentColor)
                .disabled(m.gradient)
            }
            if m.gradient {
                Text(lz(en: "A gradient needs fine sub-layers — each layer is split between both heads.",
                        de: "Ein Verlauf braucht feine Teilschichten — jede Schicht wird auf beide Köpfe aufgeteilt.",
                        fr: "Un dégradé nécessite des sous-couches fines — chaque couche est partagée entre les deux têtes.",
                        es: "Un degradado necesita subcapas finas: cada capa se reparte entre ambos cabezales.",
                        pt: "Um gradiente precisa de subcamadas finas — cada camada é dividida entre as duas cabeças.",
                        it: "Una sfumatura richiede sotto-strati fini — ogni strato è diviso tra le due teste.",
                        zh: "渐变需要细分子层——每层由两个喷头分担。", tr: "Renk geçişi ince alt katmanlar gerektirir — her katman iki kafa arasında bölünür.", ru: "Для градиента нужны тонкие подслои — каждый слой делится между двумя головками.", pl: "Gradient wymaga cienkich podwarstw — każda warstwa jest dzielona między obie głowice."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            let ma = headLabel(o.extruder - 1).uppercased(), mb = headLabel(m.head - 1).uppercased()
            if !ma.isEmpty, !mb.isEmpty, ma.trimmingCharacters(in: CharacterSet(charactersIn: "+ ")) != mb.trimmingCharacters(in: CharacterSet(charactersIn: "+ ")) {
                Label(lz(en: "Both heads need the same material (\(ma) / \(mb)).", de: "Beide Köpfe brauchen dasselbe Material (\(ma) / \(mb)).", fr: "Les deux têtes doivent avoir le même matériau (\(ma) / \(mb)).", es: "Ambos cabezales necesitan el mismo material (\(ma) / \(mb)).", pt: "As duas cabeças precisam do mesmo material (\(ma) / \(mb)).", it: "Entrambe le teste richiedono lo stesso materiale (\(ma) / \(mb)).", zh: "两个喷头需要相同材料（\(ma) / \(mb)）。", tr: "İki kafa da aynı malzemeye ihtiyaç duyar (\(ma) / \(mb)).", ru: "Обеим головкам нужен одинаковый материал (\(ma) / \(mb)).", pl: "Obie głowice potrzebują tego samego materiału (\(ma) / \(mb))."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2).foregroundColor(.orange)
            }
        }
    }

    /// Share of the own head: its colour, the blend, the other colour.
    private func shareRow(_ title: String?, own: Int, other: Int, value: Binding<Double>) -> some View {
        let a = UIColor(headColor(own - 1) ?? .gray), b = UIColor(headColor(other - 1) ?? .gray)
        return Group {
        if phoneLand {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    if let title { Text(title).font(.caption) }
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 5).fill(Color(ObjectMix.blend(a, b, share: value.wrappedValue)))
                        .frame(width: 26, height: 18)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                    Text("\(Int(value.wrappedValue))/\(100 - Int(value.wrappedValue))")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Circle().fill(Color(a)).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                    Slider(value: Binding(get: { 100 - value.wrappedValue }, set: { value.wrappedValue = 100 - $0 }),
                           in: 10...90, step: 5)
                        .sliderTicks(value.wrappedValue, every: 5, in: 10...90)
                    Circle().fill(Color(b)).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                }
            }
        } else {
        HStack(spacing: 8) {
            if let title { Text(title).font(.caption).frame(width: 44, alignment: .leading) }
            Circle().fill(Color(a)).frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
            // The thumb pulls towards a colour: near the left dot = mostly
            // that head. `value` stays the left head's share (what is sliced),
            // only the slider runs the other way.
            Slider(value: Binding(get: { 100 - value.wrappedValue }, set: { value.wrappedValue = 100 - $0 }),
                   in: 10...90, step: 5)
                .sliderTicks(value.wrappedValue, every: 5, in: 10...90)
            Circle().fill(Color(b)).frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
            RoundedRectangle(cornerRadius: 5).fill(Color(ObjectMix.blend(a, b, share: value.wrappedValue)))
                .frame(width: 30, height: 22)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
            Text("\(Int(value.wrappedValue))/\(100 - Int(value.wrappedValue))")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
        }
        }
    }

    /// Pauses: one row per height (finer with − / +, remove) and "+ Pause".
    /// The heights can also be dragged on the slider on the right.
    @ViewBuilder private var pausePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            pauseRows
            pauseAddButton
        }
    }

    @ViewBuilder private var pauseRows: some View {
        if phoneLand { compactPauseRows } else {
            ForEach(Array(plate.pauseHeights.enumerated()), id: \.offset) { i, z in
                HStack(spacing: 10) {
                    Image(systemName: "pause.circle.fill").foregroundColor(.yellow)
                    Text((phoneLand ? "" : lz(en: "Pause at", de: "Pause bei", fr: "Pause à", es: "Pausa a", pt: "Pausa a", it: "Pausa a", zh: "暂停于", tr: "Şurada duraklat", ru: "Пауза на", pl: "Pauza na") + " ") + String(format: "%.1f mm", z))
                        .font(.caption.monospacedDigit()).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { nudgePause(i, -0.2) } label: { Image(systemName: "minus.circle.fill").imageScale(.large) }.buttonStyle(.plain)
                    Button { nudgePause(i, 0.2) } label: { Image(systemName: "plus.circle.fill").imageScale(.large) }.buttonStyle(.plain)
                    Button(role: .destructive) {
                        haptic(.light)
                        withAnimation { if plate.pauseHeights.indices.contains(i) { plate.pauseHeights.remove(at: i) } }
                    } label: {
                        Image(systemName: "trash").frame(width: 34, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// iPhone on its side: one slim line per pause — height, − / +, remove.
    @ViewBuilder private var compactPauseRows: some View {
        ForEach(Array(plate.pauseHeights.enumerated()), id: \.offset) { i, z in
            HStack(spacing: 6) {
                Text(String(format: "%.1f mm", z)).font(.caption.monospacedDigit()).lineLimit(1)
                Spacer(minLength: 0)
                Button { nudgePause(i, -0.2) } label: { Image(systemName: "chevron.down.circle.fill").font(.system(size: 20)).symbolRenderingMode(.hierarchical) }.buttonStyle(.plain)
                Button { nudgePause(i, 0.2) } label: { Image(systemName: "chevron.up.circle.fill").font(.system(size: 20)).symbolRenderingMode(.hierarchical) }.buttonStyle(.plain)
                Button(role: .destructive) {
                    haptic(.light)
                    withAnimation { if plate.pauseHeights.indices.contains(i) { plate.pauseHeights.remove(at: i) } }
                } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 20)).symbolRenderingMode(.hierarchical).foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
            .frame(height: 30)
        }
    }

    private var pauseAddButton: some View {
            Button {
                haptic(.light)
                withAnimation { plate.addPause() }
            } label: {
                Label(lz(en: "Add pause", de: "Pause hinzufügen", fr: "Ajouter une pause", es: "Añadir pausa", pt: "Adicionar pausa", it: "Aggiungi pausa", zh: "添加暂停", tr: "Duraklatma ekle", ru: "Добавить паузу", pl: "Dodaj pauzę"), systemImage: "plus")
                    .fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(plate.printHeight <= 0.6)
    }

    private func nudgePause(_ i: Int, _ d: Float) {
        guard plate.pauseHeights.indices.contains(i) else { return }
        haptic(.light)
        let z = ((plate.pauseHeights[i] + d) * 10).rounded() / 10
        plate.pauseHeights[i] = min(max(z, 0.2), max(0.2, plate.printHeight - 0.1))
        plate.pauseHeights.sort()
    }

    /// Layer colours: one row per band (head, heights, remove) and "+ colour".
    /// The heights are set with the slider on the right of the plate.
    @ViewBuilder private var layersPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            layerRows
            layersAddButton
        }
    }

    @ViewBuilder private var layerRows: some View {
        if phoneLand { compactLayerRows } else {
            ForEach($plate.layerBands) { $b in
                HStack(spacing: 10) {
                    Menu {
                        bandColourItems($b)
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(colourOf(b.head))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5))
                                .frame(width: 16, height: 16)
                            Text(badge(b.head)).font(.system(size: 13, weight: .bold))
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    Text(String(format: phoneLand ? "%.1f–%.1f" : "%.1f – %.1f mm", b.from, min(b.to, plate.printHeight)))
                        .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        haptic(.light)
                        withAnimation { plate.layerBands.removeAll { $0.id == b.id } }
                    } label: {
                        Image(systemName: "trash").frame(width: 34, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// iPhone on its side: one slim line per band — the head as a colour
    /// dot with its number (tap to change), the heights, a small remove.
    @ViewBuilder private var compactLayerRows: some View {
        ForEach($plate.layerBands) { $b in
            HStack(spacing: 8) {
                Menu {
                    bandColourItems($b)
                    // Removing lives in the same menu — no extra button in the row.
                    Divider()
                    Button(role: .destructive) {
                        haptic(.light)
                        withAnimation { plate.layerBands.removeAll { $0.id == b.id } }
                    } label: {
                        Label(lz(en: "Remove", de: "Entfernen", fr: "Supprimer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
                    }
                } label: {
                    let c = colourOf(b.head)
                    Circle().fill(c).frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5))
                        .overlay(Text(badge(b.head)).font(.system(size: b.head < PaintMix.firstState ? 12 : 8, weight: .bold))
                            .foregroundColor(UIColor(c).isLight ? .black : .white))
                }
                .buttonStyle(.plain)
                Text(String(format: "%.1f–%.1f", b.from, min(b.to, plate.printHeight)))
                    .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private var layersAddButton: some View {
            Button {
                haptic(.light)
                withAnimation { plate.addBand(heads: [1, 2, 3, 4]) }
            } label: {
                Label(lz(en: "Add colour", de: "Farbe hinzufügen", fr: "Ajouter une couleur", es: "Añadir color", pt: "Adicionar cor", it: "Aggiungi colore", zh: "添加颜色", tr: "Renk ekle", ru: "Добавить цвет", pl: "Dodaj kolor"), systemImage: "plus")
                    .fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(plate.layerBands.count >= 4 || plate.printHeight <= 0.4)
    }

    @ViewBuilder private func axisButtons(_ label: String, axis: SIMD3<Float>, color: Color) -> some View {
        HStack(spacing: 0) {
            Button { haptic(.light); withAnimation { sel?.rotate(axis: axis, degrees: -Float(rotateStep)) } } label: {
                Image(systemName: "rotate.left").frame(maxWidth: .infinity).padding(.vertical, 9)
            }.buttonStyle(.plain)
            Text(label).font(.system(size: 13, weight: .bold)).foregroundColor(color).frame(width: 18)
            Button { haptic(.light); withAnimation { sel?.rotate(axis: axis, degrees: Float(rotateStep)) } } label: {
                Image(systemName: "rotate.right").frame(maxWidth: .infinity).padding(.vertical, 9)
            }.buttonStyle(.plain)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.15)))
    }
}

// MARK: Slicer tab

/// Own tab at the bottom: pick the printer (its bed), open a model, orient it.
/// Stage 2 adds the PaxxMaker-Connect connection and the slicing itself here.
/// A 3MF project picked in the slicer tab, with the printer it is for.
struct PickedProject: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
    let printer: PrinterConfig
}

extension SlicerView {
    /// A file downloaded in the Space browser: a project is sliced as it is,
    /// a model goes onto the plate.
    func openDownloaded(_ url: URL, source: RecentModel.Source = .other) {
        guard let p = printer else { return }
        // A real slicer project goes to the computer as a project (U1 only);
        // a 3MF that only holds the shape goes onto the plate like an STL.
        if url.pathExtension.lowercased() == "3mf", p.type == .snapmakerU1,
           let data = try? Data(contentsOf: url), ThreeMF.isProject(data) {
            projectFile = PickedProject(data: data, name: url.lastPathComponent, printer: p)
            if source != .other { RecentModels.record(url, source: source, project: true) }
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            return
        }
        loading = true
        Task.detached(priority: .userInitiated) {
            let r = Result { try ModelLoader.load(url: url) }
            if case .success = r { RecentModels.record(url, source: source) }
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            await MainActor.run {
                loading = false
                switch r {
                case .success(let m):
                    if let plate = session.plate {
                        session.adopt(printer: p)
                        plate.add(m)
                    } else {
                        session.start(mesh: m, printer: p)
                    }
                    showPlate = true
                case .failure(let e): loadError = e.localizedDescription
                }
            }
        }
    }
}

/// A way into the slicer: what it is, and in one line what it does.
struct SlicerEntryLabel: View {
    let title: String
    let subtitle: String
    let icon: String
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                // Grey, not the button's tint: it explains, it is not the tap target.
                Text(subtitle).font(.caption).foregroundColor(Color(.secondaryLabel)).lineLimit(2)
            }
        } icon: {
            Image(systemName: icon)
        }
    }
}

struct SlicerView: View {
    @EnvironmentObject var printerServices: PrinterServicesManager
    @State private var showShapes = false
    /// A shape made on the start page — opened once the sheet is gone.
    @State private var shapeMade: ShapeResult? = nil
    @EnvironmentObject var settings: SettingsStore
    @AppStorage("app_language") private var appLanguage: String = "en"
    @AppStorage("slicer_printer_id") private var printerIDString: String = ""
    @State private var showPicker = false
    @State private var loadError: String? = nil
    @State private var bedRefresh = 0
    @State private var showBedPicker = false
    @State private var loading = false
    /// The plate outlives this screen, so switching printers in between does
    /// not cost the model.
    @ObservedObject private var session = SlicerSession.shared
    @State private var showPlate = false
    /// A finished slicer project (3MF) that was picked: sliced as it is.
    @State private var projectFile: PickedProject? = nil
    /// Snapmaker Space in the app, and the file a download there brought.
    @State private var showSpace = false
    @State private var spaceFile: URL? = nil
    /// Printables in the app: single STL files, straight onto the plate.
    @State private var showPrintables = false
    @State private var printablesFile: URL? = nil
    @State private var confirmDiscard = false
    /// Saved plates, newest first.
    @State private var projects: [PlateProject] = []
    @State private var editing: PlateProject? = nil
    /// Object scan (Beta): the cover, and a scan waiting for the plate view
    /// to open once the cover is gone.
    @State private var showScan = false
    @State private var showScanHelp = false
    /// Model library: the cover, and the file picked there, opened once the
    /// cover is gone.
    @State private var showLibrary = false
    @State private var libraryPick: URL? = nil
    @State private var scannedMesh: TriMesh? = nil
    /// "" = OrcaSlicer's settings in the app's language, "en" = in English.
    @AppStorage("orca_language") private var orcaLanguage: String = ""


    /// Plates that were put away earlier — each opens on the printer it
    /// belongs to.
    @ViewBuilder private var projectsSection: some View {
        if !projects.isEmpty {
            Section {
                CollapsibleRow(icon: "square.stack.3d.up.fill", tint: .blue, title: lz(en: "Saved plates", de: "Gespeicherte Druckplatten", fr: "Plateaux enregistrés", es: "Placas guardadas", pt: "Mesas guardadas", it: "Piani salvati", zh: "已保存的打印板", tr: "Kayıtlı tablalar", ru: "Сохранённые столы", pl: "Zapisane płyty"),
                               subtitle: projects.count == 1 ? lz(en: "1 plate", de: "1 Druckplatte", fr: "1 plateau", es: "1 placa", pt: "1 mesa", it: "1 piano", zh: "1 个打印板", tr: "1 tabla", ru: "1 стол", pl: "1 płyta") : lz(en: "\(projects.count) plates", de: "\(projects.count) Druckplatten", fr: "\(projects.count) plateaux", es: "\(projects.count) placas", pt: "\(projects.count) mesas", it: "\(projects.count) piani", zh: "\(projects.count) 个打印板", tr: "\(projects.count) tabla", ru: "Столов: \(projects.count)", pl: "Płyty: \(projects.count)"), open: $projectsOpen)
                if projectsOpen { ForEach(projects) { p in
                    Button {
                        // A plate opens on the printer it belongs to.
                        let target = settings.printers.first { $0.id.uuidString == p.printerID } ?? printer
                        guard let target else { return }
                        printerIDString = target.id.uuidString
                        if session.open(p, printer: target) { showPlate = true }
                    } label: {
                        PlateProjectRow(project: p, printerName: settings.printers.first { $0.id.uuidString == p.printerID }?.name)
                    }
                    .foregroundStyle(Color.primary)
                    .contextMenu {
                        Button {
                            editing = p
                        } label: {
                            Label(lz(en: "Rename / printer", de: "Name / Drucker", fr: "Nom / imprimante", es: "Nombre / impresora", pt: "Nome / impressora", it: "Nome / stampante", zh: "名称 / 打印机", tr: "Yeniden adlandır / yazıcı", ru: "Переименовать / принтер", pl: "Zmień nazwę / drukarka"), systemImage: "pencil")
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            PlateStore.delete(p.id)
                            if session.projectID == p.id { session.projectID = nil; session.projectName = "" }
                            projects = PlateStore.list()
                        } label: {
                            Label(lz(en: "Delete", de: "Löschen", fr: "Supprimer", es: "Eliminar", pt: "Excluir", it: "Elimina", zh: "删除", tr: "Sil", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
                        }
                        Button {
                            editing = p
                        } label: {
                            Label(lz(en: "Edit", de: "Bearbeiten", fr: "Modifier", es: "Editar", pt: "Editar", it: "Modifica", zh: "编辑", tr: "Düzenle", ru: "Изменить", pl: "Edytuj"), systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                }
                }
            } footer: {
                if projectsOpen {
                Text(lz(en: "Tap to carry on where you left off. Swipe a plate to rename or delete it.",
                        de: "Antippen und dort weitermachen, wo du aufgehört hast. Wischen zum Umbenennen oder Löschen.",
                        fr: "Touche pour reprendre où tu t'es arrêté. Balaie pour renommer ou supprimer.",
                        es: "Toca para seguir donde lo dejaste. Desliza para renombrar o eliminar.",
                        pt: "Toque para continuar de onde parou. Deslize para renomear ou excluir.",
                        it: "Tocca per riprendere da dove hai lasciato. Scorri per rinominare o eliminare.",
                        zh: "点击即可从上次的进度继续。滑动可重命名或删除。", tr: "Kaldığın yerden devam etmek için dokun. Yeniden adlandırmak veya silmek için bir tablayı kaydır.", ru: "Нажмите, чтобы продолжить с того места, где остановились. Смахните стол, чтобы переименовать или удалить его.", pl: "Stuknij, aby kontynuować od miejsca, w którym skończyłeś. Przesuń płytę, aby zmienić jej nazwę lub ją usunąć."))
                }
            }
        }
    }

    /// A file from the model library onto the plate — read off the main
    /// thread like any opened STL, then shown.

    @ObservedObject private var recent = RecentModels.shared
    /// Both lists fold away (remembered), so the start page stays short.
    @AppStorage("slicer_recent_open") private var recentOpen = true
    @AppStorage("slicer_projects_open") private var projectsOpen = true

    private struct SourceTile: Identifiable {
        let id: String; let title: String; let subtitle: String; let icon: String; let action: () -> Void
    }

    /// The U1's loaded colours for the text colour choice (empty = one head).
    private var shapeHeadColors: [Color] {
        guard let p = printer, p.type == .snapmakerU1 else { return [] }
        let svc = printerServices.services.first { $0.name == p.name }
        return (0..<4).map { i in
            if let hex = svc?.slotColorHexes[safe: i], !hex.isEmpty, let c = Color(hex: hex) { return c }
            return .gray
        }
    }

    private var tiles: [SourceTile] {
        var out: [SourceTile] = []
        let u1 = printer?.type == .snapmakerU1
        if u1 {
            out.append(.init(id: "space", title: "Snapmaker Space",
                             subtitle: lz(en: "Finished projects", de: "Fertige Projekte", fr: "Projets prêts", es: "Proyectos listos", pt: "Projetos prontos", it: "Progetti pronti", zh: "现成项目", tr: "Hazır projeler", ru: "Готовые проекты", pl: "Gotowe projekty"),
                             icon: "storefront") { showSpace = true })
        }
        if LibraryConfig.entryVisible {
            out.append(.init(id: "thingiverse", title: "Thingiverse",
                             subtitle: LibraryConfig.thingiverseInBrowser ? (u1 ? lz(en: "STL · 3MF projects", de: "STL · 3MF-Projekte", fr: "STL · projets 3MF", es: "STL · proyectos 3MF", pt: "STL · projetos 3MF", it: "STL · progetti 3MF", zh: "STL · 3MF 项目", tr: "STL · 3MF projeleri", ru: "STL · проекты 3MF", pl: "STL · projekty 3MF")
                                      : lz(en: "Models as STL or 3MF", de: "Modelle als STL oder 3MF", fr: "Modèles en STL ou 3MF", es: "Modelos en STL o 3MF", pt: "Modelos em STL ou 3MF", it: "Modelli in STL o 3MF", zh: "STL 或 3MF 模型", tr: "STL veya 3MF modeller", ru: "Модели STL или 3MF", pl: "Modele STL lub 3MF")) : (lz(en: "Models as STL", de: "Modelle als STL", fr: "Modèles en STL", es: "Modelos en STL", pt: "Modelos em STL", it: "Modelli in STL", zh: "STL 模型", tr: "STL modeller", ru: "Модели STL", pl: "Modele STL")),
                             icon: "globe") { showLibrary = true })
        }
        out.append(.init(id: "printables", title: "Printables",
                         subtitle: u1 ? lz(en: "STL · 3MF projects", de: "STL · 3MF-Projekte", fr: "STL · projets 3MF", es: "STL · proyectos 3MF", pt: "STL · projetos 3MF", it: "STL · progetti 3MF", zh: "STL · 3MF 项目", tr: "STL · 3MF projeleri", ru: "STL · проекты 3MF", pl: "STL · projekty 3MF")
                                      : lz(en: "Models as STL or 3MF", de: "Modelle als STL oder 3MF", fr: "Modèles en STL ou 3MF", es: "Modelos en STL o 3MF", pt: "Modelos em STL ou 3MF", it: "Modelli in STL o 3MF", zh: "STL 或 3MF 模型", tr: "STL veya 3MF modeller", ru: "Модели STL или 3MF", pl: "Modele STL lub 3MF"),
                         icon: "globe") { showPrintables = true })
        out.append(.init(id: "files", title: lz(en: "Files", de: "Dateien", fr: "Fichiers", es: "Archivos", pt: "Arquivos", it: "File", zh: "文件", tr: "Dosyalar", ru: "Файлы", pl: "Pliki"),
                         subtitle: u1 ? "STL · 3MF" : lz(en: "STL or 3MF model", de: "STL- oder 3MF-Modell", fr: "Modèle STL ou 3MF", es: "Modelo STL o 3MF", pt: "Modelo STL ou 3MF", it: "Modello STL o 3MF", zh: "STL 或 3MF 模型", tr: "STL veya 3MF model", ru: "Модель STL или 3MF", pl: "Model STL lub 3MF"),
                         icon: "folder") { showPicker = true })
        out.append(.init(id: "shapes", title: lz(en: "Shape or text", de: "Form oder Text", fr: "Forme ou texte", es: "Forma o texto", pt: "Forma ou texto", it: "Forma o testo", zh: "形状或文字", tr: "Şekil veya metin", ru: "Фигура или текст", pl: "Kształt lub tekst"),
                         subtitle: lz(en: "Cube, cylinder, lettering", de: "Würfel, Zylinder, Schrift", fr: "Cube, cylindre, lettrage", es: "Cubo, cilindro, rótulo", pt: "Cubo, cilindro, letreiro", it: "Cubo, cilindro, scritta", zh: "立方体、圆柱、文字", tr: "Küp, silindir, yazı", ru: "Куб, цилиндр, надпись", pl: "Sześcian, walec, napis"),
                         icon: "square.on.circle") { showShapes = true })
        if ScanSupport.available {
            out.append(.init(id: "scan", title: "Scan to Duplicate",
                             subtitle: lz(en: "With the camera", de: "Mit der Kamera", fr: "Avec la caméra", es: "Con la cámara", pt: "Com a câmera", it: "Con la fotocamera", zh: "使用相机", tr: "Kamerayla", ru: "Камерой", pl: "Aparatem"),
                             icon: "camera.viewfinder") { showScan = true })
        }
        return out
    }

    @ViewBuilder private var sourceTiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(lz(en: "Get a model", de: "Modell holen", fr: "Ajouter un modèle", es: "Obtener un modelo", pt: "Obter um modelo", it: "Prendi un modello", zh: "获取模型", tr: "Model al", ru: "Добавить модель", pl: "Dodaj model"))
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                .padding(.leading, 6)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(tiles) { tile in
                    Button(action: tile.action) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: tile.icon).font(.title3).foregroundStyle(Color.accentColor)
                                    .frame(height: 26)        // every icon as tall: the titles line up
                                Spacer()
                                if tile.id == "scan" {
                                    Button { showScanHelp = true } label: {
                                        Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                                            .frame(width: 30, height: 22).contentShape(Rectangle().inset(by: -6))
                                    }
                                    .buttonStyle(.borderless)
                                    .popover(isPresented: $showScanHelp) {
                                        ScanHelpText().presentationCompactAdaptation(.popover)
                                    }
                                }
                            }
                            Text(tile.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Text(tile.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // As tall as the text — the tallest tile sets the row, the other fills it.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .disabled(printer == nil)
                    .opacity(printer == nil ? 0.5 : 1)
                }
            }
        }
    }

    @ViewBuilder private var recentSection: some View {
        if !recent.entries.isEmpty {   // also with a plate in hand: a tap adds the model to it
            Section {
                CollapsibleRow(icon: "clock.arrow.circlepath", tint: .blue, title: lz(en: "Recently loaded", de: "Zuletzt geladen", fr: "Chargés récemment", es: "Cargados recientemente", pt: "Carregados recentemente", it: "Caricati di recente", zh: "最近加载", tr: "Son yüklenenler", ru: "Недавно загруженные", pl: "Ostatnio wczytane"),
                               subtitle: recent.entries.count == 1 ? lz(en: "1 model", de: "1 Modell", fr: "1 modèle", es: "1 modelo", pt: "1 modelo", it: "1 modello", zh: "1 个模型", tr: "1 model", ru: "1 модель", pl: "1 model") : lz(en: "\(recent.entries.count) models", de: "\(recent.entries.count) Modelle", fr: "\(recent.entries.count) modèles", es: "\(recent.entries.count) modelos", pt: "\(recent.entries.count) modelos", it: "\(recent.entries.count) modelli", zh: "\(recent.entries.count) 个模型", tr: "\(recent.entries.count) model", ru: "Моделей: \(recent.entries.count)", pl: "Modele: \(recent.entries.count)"), open: $recentOpen)
                if recentOpen { ForEach(recent.entries.prefix(8)) { e in
                    Button { openRecent(e) } label: {
                        HStack {
                            // Grey like the saved plates below: one look for both lists.
                            Image(systemName: e.icon).foregroundColor(Color(.secondaryLabel)).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                // Label colours, not the button's tint: the row reads like a list entry.
                                Text(e.name).lineLimit(1).foregroundColor(Color(.label))
                                Text((e.isProject ? lz(en: "3MF project", de: "3MF-Projekt", fr: "Projet 3MF", es: "Proyecto 3MF", pt: "Projeto 3MF", it: "Progetto 3MF", zh: "3MF 项目", tr: "3MF projesi", ru: "Проект 3MF", pl: "Projekt 3MF") + " · " : "")
                                     + e.sourceName + " · " + e.date.formatted(.relative(presentation: .named)))
                                    .font(.caption2).foregroundColor(Color(.secondaryLabel))
                            }
                            Spacer(minLength: 8)
                            FileSizeText(bytes: e.bytes)
                        }
                    }
                    .disabled(printer == nil)
                    .swipeActions {
                        Button(role: .destructive) { recent.remove(e) } label: {
                            Label(lz(en: "Remove", de: "Entfernen", fr: "Retirer", es: "Quitar", pt: "Remover", it: "Rimuovi", zh: "移除", tr: "Kaldır", ru: "Удалить", pl: "Usuń"), systemImage: "trash")
                        }
                    }
                }
                }
            } footer: {
                if recentOpen {
                Text(lz(en: "Kept on the phone for 30 days — opens again without downloading. Swipe to remove.", de: "30 Tage auf dem iPhone gespeichert — öffnet ohne erneuten Download. Zum Entfernen wischen.", fr: "Conservés 30 jours sur le téléphone — se rouvrent sans téléchargement. Balaye pour retirer.", es: "Se guardan 30 días en el teléfono: se abren sin volver a descargar. Desliza para quitar.", pt: "Guardados 30 dias no telefone — abrem sem baixar de novo. Deslize para remover.", it: "Conservati 30 giorni sul telefono — si riaprono senza scaricare. Scorri per rimuovere.", zh: "在手机上保留 30 天——无需重新下载即可再次打开。滑动可移除。", tr: "Telefonda 30 gün saklanır — yeniden indirmeden açılır. Kaldırmak için kaydır.", ru: "Хранятся на телефоне 30 дней — открываются без повторной загрузки. Смахните, чтобы удалить.", pl: "Przechowywane na telefonie 30 dni — otwierają się bez ponownego pobierania. Przesuń, aby usunąć."))
                }
            }
        }
    }

    /// A recent entry: a project opens as a project again (all its plates),
    /// anything else goes onto the plate.
    private func openRecent(_ e: RecentModel) {
        let url = recent.url(of: e)
        RecentModels.record(url, source: e.source, project: e.isProject)
        guard e.isProject else { openLibraryModel(url, source: .other); return }
        guard let p = printer else { return }
        guard p.type == .snapmakerU1 else {
            loadError = lz(en: "3MF projects are for the Snapmaker U1. Pick an STL for this printer.", de: "3MF-Projekte gibt es nur für den Snapmaker U1. Wähle für diesen Drucker ein STL.", fr: "Les projets 3MF sont réservés à la Snapmaker U1. Choisis un STL pour cette imprimante.", es: "Los proyectos 3MF son solo para la Snapmaker U1. Elige un STL para esta impresora.", pt: "Projetos 3MF são só para a Snapmaker U1. Escolha um STL para esta impressora.", it: "I progetti 3MF sono solo per la Snapmaker U1. Scegli un STL per questa stampante.", zh: "3MF 项目仅适用于 Snapmaker U1。请为这台打印机选择 STL。", tr: "3MF projeleri Snapmaker U1 içindir. Bu yazıcı için bir STL seç.", ru: "Проекты 3MF предназначены для Snapmaker U1. Для этого принтера выберите STL.", pl: "Projekty 3MF są dla Snapmaker U1. Dla tej drukarki wybierz STL.")
            return
        }
        do { projectFile = PickedProject(data: try Data(contentsOf: url), name: e.name, printer: p) }
        catch { loadError = error.localizedDescription }
    }

    private func openLibraryModel(_ url: URL, source: RecentModel.Source = .thingiverse) {
        guard let p = printer else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let r = Result { try ModelLoader.load(url: url) }
            if case .success = r, source != .other { RecentModels.record(url, source: source) }
            await MainActor.run {
                loading = false
                switch r {
                case .success(let m):
                    if let plate = session.plate { session.adopt(printer: p); plate.add(m) } else { session.start(mesh: m, printer: p) }
                    showPlate = true
                case .failure(let e): loadError = e.localizedDescription
                }
            }
        }
    }

    /// What the "carry on" row says on its right: the model, or how many.
    private func plateSummary(_ plate: PlateModel) -> String {
        if plate.objects.isEmpty { return lz(en: "Loading…", de: "Wird geladen…", fr: "Chargement…", es: "Cargando…", pt: "Carregando…", it: "Caricamento…", zh: "正在加载…", tr: "Yükleniyor…", ru: "Загрузка…", pl: "Wczytywanie…") }
        if plate.objects.count == 1 { return plate.objects[0].name }
        let word = lz(en: "objects", de: "Objekte", fr: "objets", es: "objetos", pt: "objetos", it: "oggetti", zh: "个对象", tr: "nesne", ru: "объектов", pl: "obiektów")
        return "\(plate.objects.count) " + word
    }

    private var printer: PrinterConfig? {
        settings.printers.first { $0.id.uuidString == printerIDString } ?? settings.printers.first
    }

    var body: some View {
        slicerBody
            // The plate that was open when iOS ended the app comes back.
            .onAppear { session.restoreAutosave(printers: settings.printers) }
    }

    private var slicerBody: some View {
        NavigationStack {
            Form {
                Section {
                    // One quiet row: which printer, and its build volume in
                    // small type. Set once — still changeable per printer
                    // with a tap on the size (the U1's is fixed).
                    HStack(spacing: 10) {
                        Menu {
                            Picker(selection: Binding(get: { printer?.id.uuidString ?? "" }, set: { printerIDString = $0 })) {
                                ForEach(settings.printers) { p in
                                    Label(p.name, systemImage: p.type.icon).tag(p.id.uuidString)
                                }
                            } label: { EmptyView() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: printer?.type.icon ?? "printer").foregroundStyle(Color.accentColor)
                                Text(printer?.name ?? lz(en: "Printer", de: "Drucker", fr: "Imprimante", es: "Impresora", pt: "Impressora", it: "Stampante", zh: "打印机", tr: "Yazıcı", ru: "Принтер", pl: "Drukarka"))
                                    .foregroundColor(Color(.label)).lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(settings.printers.count < 2)
                        .layoutPriority(1)                  // the name first, the size gives way
                        Spacer(minLength: 8)
                        if let p = printer {
                            let bed = BedSize.for(p)
                            let _ = bedRefresh
                            let size = Text(String(format: "%.0f × %.0f × %.0f mm", bed.x, bed.y, bed.z)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.8)
                            if p.type == .snapmakerU1 {
                                size.font(.caption).foregroundStyle(.secondary)
                            } else {
                                Button { showBedPicker = true } label: {
                                    VStack(alignment: .trailing, spacing: 1) {
                                        HStack(spacing: 4) {
                                            size
                                            Image(systemName: "pencil").font(.caption2)
                                        }
                                        .font(.caption).foregroundStyle(.secondary)
                                        if let label = PrinterVolumes.modelLabel(for: p) {
                                            Text(label).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                        } else if !PrinterVolumes.hasStoredBed(for: p) {
                                            Text(lz(en: "default — tap to choose", de: "Standard — antippen zum Wählen", fr: "par défaut — touche pour choisir", es: "predeterminado — toca para elegir", pt: "padrão — toque para escolher", it: "predefinito — tocca per scegliere", zh: "默认——点击选择", tr: "varsayılan — seçmek için dokun", ru: "по умолчанию — нажмите, чтобы выбрать", pl: "domyślne — stuknij, aby wybrać")).font(.caption2).foregroundStyle(.orange).lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.borderless)
                                .task(id: p.id) {
                                    // Nothing chosen yet: ask Klipper what it runs on.
                                    guard !PrinterVolumes.hasStoredBed(for: p), PrinterVolumes.modelLabel(for: p) == nil else { return }
                                    if let k = await PrinterVolumes.detect(config: p) {
                                        BedSize.save(k.bed, for: p)
                                        PrinterVolumes.setModelLabel(k.label, for: p)
                                        bedRefresh += 1
                                    }
                                }
                            }
                        }
                    }
                    .navigationDestination(isPresented: $showBedPicker) {
                        if let p = printer {
                            BedSizePicker(printer: p) { size, label in
                                BedSize.save(size, for: p)
                                PrinterVolumes.setModelLabel(label, for: p)
                                bedRefresh += 1
                            }
                        }
                    }
                } footer: {
                    // Only until a size is chosen — afterwards the row says it all.
                    if let p = printer, p.type != .snapmakerU1, bedRefresh >= 0,
                       !PrinterVolumes.hasStoredBed(for: p), PrinterVolumes.modelLabel(for: p) == nil {
                        Text(lz(en: "Please check your build volume.", de: "Bitte überprüfe dein Druckvolumen.", fr: "Vérifie ton volume d'impression.", es: "Comprueba tu volumen de impresión.", pt: "Verifique o seu volume de impressão.", it: "Controlla il tuo volume di stampa.", zh: "请核对你的打印空间。", tr: "Lütfen baskı hacmini kontrol et.", ru: "Проверьте объём печати.", pl: "Sprawdź przestrzeń roboczą."))
                    }
                }

                Section {
                    if let plate = session.plate, !plate.objects.isEmpty || plate.loading {
                        Button {
                            if let p = printer { session.adopt(printer: p) }
                            showPlate = true
                        } label: {
                            HStack {
                                Label(lz(en: "Continue editing", de: "Weiter bearbeiten", fr: "Continuer l'édition", es: "Seguir editando", pt: "Continuar editando", it: "Continua a modificare", zh: "继续编辑", tr: "Düzenlemeye devam et", ru: "Продолжить редактирование", pl: "Kontynuuj edycję"),
                                      systemImage: "square.3.layers.3d.top.filled")
                                Spacer()
                                if plate.objects.isEmpty { ProgressView() }
                                Text(plateSummary(plate))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .disabled(printer == nil)
                    }
                    // With a plate in hand, further models are added inside the
                    // plate view (the "+" up there) — no second door here.
                    if (session.plate?.objects.isEmpty ?? true) && !(session.plate?.loading ?? false) {
                        // One row of tiles for every way in (sources at a glance),
                        // then what was loaded lately — from any of them.
                        sourceTiles
                            .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                            .listRowBackground(Color.clear)
                    }
                    if session.plate != nil {
                        Button(role: .destructive) { confirmDiscard = true } label: {
                            Label(lz(en: "Clear plate", de: "Druckplatte leeren", fr: "Vider le plateau", es: "Vaciar la placa", pt: "Esvaziar a mesa", it: "Svuota il piano", zh: "清空打印板", tr: "Tablayı temizle", ru: "Очистить стол", pl: "Wyczyść płytę"),
                                  systemImage: "trash")
                        }
                        .confirmationDialog(lz(en: "Remove the model and everything set on it?", de: "Modell und alles daran Eingestellte entfernen?", fr: "Supprimer le modèle et tous ses réglages ?", es: "¿Quitar el modelo y todo lo ajustado en él?", pt: "Remover o modelo e tudo o que foi ajustado nele?", it: "Rimuovere il modello e tutte le sue impostazioni?", zh: "移除模型及其所有设置？", tr: "Model ve üzerine ayarlanan her şey kaldırılsın mı?", ru: "Удалить модель и всё, что на ней задано?", pl: "Usunąć model i wszystko, co na nim ustawiono?"),
                                            isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button(lz(en: "Clear plate", de: "Druckplatte leeren", fr: "Vider", es: "Vaciar", pt: "Esvaziar", it: "Svuota", zh: "清空", tr: "Tablayı temizle", ru: "Очистить стол", pl: "Wyczyść płytę"), role: .destructive) { session.clear() }
                            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
                        }
                    }
                }

                recentSection

                projectsSection

                ConnectSection()

                // The OrcaSlicer language is set in the Connect details (tap the computer).
            }
            .iPadReadableColumn()
            .navigationTitle(lz(en: "PaxxMaker Slicer", de: "PaxxMaker-Slicer", fr: "PaxxMaker Slicer", es: "PaxxMaker Slicer", pt: "PaxxMaker Slicer", it: "PaxxMaker Slicer", zh: "PaxxMaker 切片", tr: "PaxxMaker Dilimleyici", ru: "PaxxMaker Slicer", pl: "PaxxMaker Slicer"))
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item]) { result in
                switch result {
                case .success(let url) where url.pathExtension.lowercased() == "3mf" && printer?.type == .snapmakerU1 && {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return (try? Data(contentsOf: url)).map(ThreeMF.isProject) ?? false
                    }():
                    // A slicer project is not put on the plate: it goes to the
                    // computer as it is (see ProjectPrintView). A 3MF holding
                    // only the shape falls through to the plate below.
                    guard let p = printer else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        projectFile = PickedProject(data: try Data(contentsOf: url), name: url.lastPathComponent, printer: p)
                        RecentModels.record(url, source: .files, project: true)
                    } catch { loadError = error.localizedDescription }
                case .success(let url):
                    // Big STLs take a while: read off the main thread, spinner meanwhile.
                    loading = true
                    Task.detached(priority: .userInitiated) {
                        let r = Result { try ModelLoader.load(url: url) }
                        if case .success = r { RecentModels.record(url, source: .files) }
                        await MainActor.run {
                            loading = false
                            switch r {
                            case .success(let m):
                                guard let p = printer else { return }
                                if let plate = session.plate {
                                    session.adopt(printer: p)
                                    plate.add(m)
                                } else {
                                    session.start(mesh: m, printer: p)
                                }
                                showPlate = true
                            case .failure(let e): loadError = e.localizedDescription
                            }
                        }
                    }
                case .failure(let e): loadError = e.localizedDescription
                }
            }
            .overlay {
                if loading {
                    LoadingBadge(text: lz(en: "Loading model…", de: "Modell wird geladen…", fr: "Chargement du modèle…", es: "Cargando modelo…", pt: "Carregando modelo…", it: "Carico il modello…", zh: "正在加载模型…", tr: "Model yükleniyor…", ru: "Загрузка модели…", pl: "Wczytywanie modelu…"))
                }
            }
            // Closing the plate view leaves the plate itself untouched — the
            // row above brings it back exactly as it was.
            .task { projects = PlateStore.list() }
            .sheet(item: $editing) { p in
                PlateProjectEditor(project: p) { name, printerID in
                    PlateStore.rename(p.id, to: name)
                    PlateStore.setPrinter(p.id, to: printerID)
                    if session.projectID == p.id { session.projectName = name }
                    projects = PlateStore.list()
                }
                .environmentObject(settings)
            }
            .fullScreenCover(isPresented: $showLibrary, onDismiss: {
                guard let url = libraryPick else { return }
                libraryPick = nil
                // From the website: a 3MF can be a project (Connect) — as on Printables.
                if LibraryConfig.thingiverseInBrowser { openDownloaded(url, source: .thingiverse) } else { openLibraryModel(url) }
            }) {
                if LibraryConfig.thingiverseInBrowser {
                    SpaceBrowserView(site: .thingiverse) { libraryPick = $0 }
                } else {
                    LibraryView { url in libraryPick = url }
                }
            }
            .sheet(isPresented: $showShapes, onDismiss: {
                guard let r = shapeMade, let p = printer else { return }
                shapeMade = nil
                if let plate = session.plate {
                    session.adopt(printer: p)
                    plate.addShape(r)
                } else {
                    session.start(mesh: r.mesh, printer: p)
                    if !r.paint.isEmpty, let o = session.plate?.objects.first {
                        o.restorePaint(Dictionary(uniqueKeysWithValues: r.paint.map { ($0.key, PaintSelector.Snap(state: $0.value, splits: 0, special: 0, children: [])) }))
                    }
                }
                showPlate = true
            }) {
                ShapeSheet(headColors: shapeHeadColors) { shapeMade = $0 }
                    .presentationDetents([.large])
            }
            .fullScreenCover(isPresented: $showScan, onDismiss: {
                // Only one cover at a time: the plate opens once the scan is gone.
                guard let m = scannedMesh, let p = printer else { return }
                scannedMesh = nil
                if let plate = session.plate {
                    session.adopt(printer: p)
                    plate.add(m)
                } else {
                    session.start(mesh: m, printer: p)
                }
                showPlate = true
            }) {
                ScanFlowView { mesh in scannedMesh = mesh }
            }
            .sheet(item: $projectFile) { f in
                ProjectPrintView(data: f.data, fileName: f.name, printer: f.printer)
                    // On the iPad a page, not the small form sheet: the plate
                    // pictures, four heads and the result fit side by side.
                    .presentationSizing(.page)
            }
            .fullScreenCover(isPresented: $showPrintables, onDismiss: {
                if let url = printablesFile { printablesFile = nil; openDownloaded(url, source: .printables) }
            }) {
                // 3MF: projects are sliced via Connect (U1), plain shapes go onto the plate.
                SpaceBrowserView(site: .printables) { printablesFile = $0 }
            }
            // The file is opened once the browser is gone — two covers at once do not work.
            .fullScreenCover(isPresented: $showSpace, onDismiss: {
                if let url = spaceFile { spaceFile = nil; openDownloaded(url, source: .space) }
            }) {
                SpaceBrowserView { spaceFile = $0 }
            }
            .fullScreenCover(isPresented: $showPlate, onDismiss: { projects = PlateStore.list() }) {
                if let plate = session.plate, let p = printer {
                    ModelOrientView(plate: plate, printerType: p.type,
                                    accentHex: PrinterServicesManager.resolveThemeHex(p.themeColor) ?? "3B82F6",
                                    printerConfig: p)
                }
            }
            .alert(lz(en: "Could not open", de: "Konnte nicht geöffnet werden", fr: "Ouverture impossible", es: "No se pudo abrir", pt: "Não foi possível abrir", it: "Impossibile aprire", zh: "无法打开", tr: "Açılamadı", ru: "Не удалось открыть", pl: "Nie można otworzyć"),
                   isPresented: Binding(get: { loadError != nil }, set: { if !$0 { loadError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(loadError ?? "") }
        }
    }
}

extension UIColor {
    /// Rough perceived brightness, to pick black or white text on a colour.
    var isLight: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6
    }
}

/// A spinner with a word, centred over whatever is loading.
struct LoadingBadge: View {
    let text: String
    /// Big models report how far reading got — a bar instead of a bare spinner.
    @ObservedObject private var progress = LoadProgress.shared
    var body: some View {
        VStack(spacing: 12) {
            if let f = progress.fraction, f > 0.01 {
                ProgressView(value: f).frame(width: 180)
                Text(text + " \(Int(f * 100)) %").font(.subheadline).monospacedDigit()
            } else {
                ProgressView().scaleEffect(1.3)
                Text(text).font(.subheadline)
            }
        }
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 8)
    }
}


// MARK: Layer colour slider

/// The plate's height from 0 to the top, with every colour band as a coloured
/// stretch and two handles (bottom and top end). The whole slider is one big
/// grip: a touch takes the nearest handle and drags it. Bands can not overlap,
/// stay at least 0.2 mm thick and snap to 0.1 mm.
/// An upright slider for how deep a model sits in the bed: the line at the
/// top is the bed, dragging the knob down sinks the model, the filled part
/// is what disappears below.
private struct VerticalDepthSlider: View {
    @Binding var value: Double
    let maxValue: Double
    var onEditing: (Bool) -> Void = { _ in }
    @State private var lastStep = -1
    var body: some View {
        GeometryReader { g in
            let knob: CGFloat = 34
            let travel = max(1, g.size.height - knob)
            let f = maxValue > 0 ? CGFloat(min(max(value / maxValue, 0), 1)) : 0
            ZStack(alignment: .top) {
                Capsule().fill(Color.secondary.opacity(0.22)).frame(width: 10)
                Capsule().fill(Color.accentColor.gradient)
                    .frame(width: 10, height: f * travel + knob / 2)
                Circle().fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .overlay(Image(systemName: "arrow.up.and.down").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.accentColor))
                    .offset(y: f * travel)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if lastStep < 0 { onEditing(true) }
                let y = min(max(v.location.y - knob / 2, 0), travel)
                let new = (Double(y / travel) * maxValue * 10).rounded() / 10
                value = new
                // A light tick every millimetre.
                let step = Int(new)
                // Soft detent per millimetre, a gentle tap at either end (SliderTicker).
                if step != lastStep {
                    if lastStep >= 0 {
                        if new <= 0 || new >= maxValue - 0.05 { SliderTicker.shared.edgeHit() } else { SliderTicker.shared.tick() }
                    } else { SliderTicker.shared.prepare() }
                    lastStep = step
                }
            }.onEnded { _ in lastStep = -1; onEditing(false) })
        }
        .accessibilityElement()
        .accessibilityLabel(lz(en: "Depth", de: "Tiefe", fr: "Profondeur", es: "Profundidad", pt: "Profundidade", it: "Profondità", zh: "深度", tr: "Derinlik", ru: "Глубина", pl: "Głębokość"))
        .accessibilityValue(String(format: "%.1f mm", value))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(maxValue, value + 0.1)
            case .decrement: value = max(0, value - 0.1)
            @unknown default: break
            }
        }
    }
}

/// The height sliders' backing: liquid glass on an iPhone on its side (it
/// floats over the bed with the other glass bars), frosted elsewhere.
private struct SliderGlass: ViewModifier {
    var off = false
    @ObservedObject private var side = LandscapeSide.shared
    func body(content: Content) -> some View {
        if off {
            content
        } else if side.phoneLandscape || (UIDevice.current.userInterfaceIdiom == .phone && !(DuoState.shared.isFoldable && DuoState.shared.isLandscape)) {
            content.modifier(RailGlass())
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct LayerBandSlider: View {
    @ObservedObject var plate: PlateModel
    var color: (Int) -> Color
    /// Inside the tool card (iPhone on its side): no backing of its own.
    var embedded = false
    /// The handle being dragged: band and which end.
    @State private var grabbed: (id: UUID, top: Bool)? = nil

    var body: some View {
        let top = max(plate.printHeight, 0.1)
        VStack(spacing: 6) {
            Text(String(format: "%.1f", top)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            GeometryReader { geo in
                let h = geo.size.height
                ZStack(alignment: .top) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(width: 8)
                    ForEach(plate.layerBands) { b in
                        let y1 = y(min(b.to, top), top, h), y0 = y(b.from, top, h)
                        RoundedRectangle(cornerRadius: 3).fill(color(b.head))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.5), lineWidth: 0.5))
                            .frame(width: 12, height: max(2, y0 - y1))
                            .offset(y: y1)
                        knob(b, top: true, y: y1, maxZ: top)
                        knob(b, top: false, y: y0, maxZ: top)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if grabbed == nil { grabbed = nearest(to: g.startLocation.y, height: h, maxZ: top) }
                        if let k = grabbed { move(k.id, top: k.top, toY: g.location.y, height: h, maxZ: top) }
                    }
                    .onEnded { _ in grabbed = nil })
            }
            Text("0").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(width: embedded ? 84 : 92)
        .frame(maxHeight: embedded ? 230 : 440)
        .padding(.vertical, embedded ? 0 : 10)
        .modifier(SliderGlass(off: embedded))
    }

    private func y(_ z: Float, _ top: Float, _ h: CGFloat) -> CGFloat { h * CGFloat(1 - min(max(z, 0), top) / top) }

    @ViewBuilder private func knob(_ b: LayerBand, top isTop: Bool, y: CGFloat, maxZ: Float) -> some View {
        let active = grabbed?.id == b.id && grabbed?.top == isTop
        HStack(spacing: 4) {
            Text(String(format: "%.1f", isTop ? min(b.to, maxZ) : b.from)).font(.system(size: 9, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 3).padding(.vertical, 1)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .foregroundColor(.white)
            Circle().fill(color(b.head))
                .overlay(Circle().strokeBorder(Color.white, lineWidth: active ? 3 : 2))
                .overlay(Image(systemName: isTop ? "chevron.up" : "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.white).shadow(radius: 1))
                .frame(width: active ? 26 : 22, height: active ? 26 : 22)
                .shadow(radius: 2)
        }
        .offset(x: -14, y: y - (active ? 13 : 11))
        .allowsHitTesting(false)
    }

    /// The handle closest to where the finger went down (within 44 pt). Two
    /// handles on the same spot: above it the upper band's bottom end is
    /// meant, below it the lower band's top end.
    private func nearest(to touch: CGFloat, height h: CGFloat, maxZ: Float) -> (id: UUID, top: Bool)? {
        var best: (id: UUID, top: Bool, d: CGFloat)? = nil
        for b in plate.layerBands {
            for isTop in [true, false] {
                let hy = y(isTop ? min(b.to, maxZ) : b.from, maxZ, h)
                var d = abs(touch - hy)
                // Shared spot: prefer the band on the side of the finger.
                if (touch < hy && isTop) || (touch > hy && !isTop) { d += 3 }
                if d <= 44, best == nil || d < best!.d { best = (b.id, isTop, d) }
            }
        }
        return best.map { ($0.id, $0.top) }
    }

    /// Drags one end, kept between its neighbours and at least 0.2 mm thick.
    private func move(_ id: UUID, top isTop: Bool, toY y: CGFloat, height: CGFloat, maxZ: Float) {
        guard height > 0, let i = plate.layerBands.firstIndex(where: { $0.id == id }) else { return }
        var z = Float(1 - min(max(y / height, 0), 1)) * maxZ
        z = (z * 10).rounded() / 10
        let sorted = plate.layerBands.sorted { $0.from < $1.from }
        let k = sorted.firstIndex { $0.id == id } ?? 0
        let below = k > 0 ? sorted[k - 1].to : 0
        let above = k + 1 < sorted.count ? sorted[k + 1].from : maxZ
        var b = plate.layerBands[i]
        if isTop { b.to = min(max(z, b.from + 0.2), above) } else { b.from = max(min(z, min(b.to, maxZ) - 0.2), below) }
        let was = plate.layerBands[i]
        if b != was {
            // A soft detent each full millimetre the handle passes.
            let old = isTop ? was.to : was.from, new = isTop ? b.to : b.from
            if Int(old) != Int(new) { SliderTicker.shared.tick() }
            plate.layerBands[i] = b
        }
    }
}

// MARK: Pause slider

/// The plate's height with a knob per pause. The whole slider is the grip:
/// a touch takes the nearest knob (within 44 pt) and drags it, 0.1 mm steps.
struct PauseSlider: View {
    @ObservedObject var plate: PlateModel
    /// Inside the tool card (iPhone on its side): no backing of its own.
    var embedded = false
    @State private var grabbed: Int? = nil

    var body: some View {
        let top = max(plate.printHeight, 0.1)
        VStack(spacing: 6) {
            Text(String(format: "%.1f", top)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            GeometryReader { geo in
                let h = geo.size.height
                ZStack(alignment: .top) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(width: 8)
                    ForEach(Array(plate.pauseHeights.enumerated()), id: \.offset) { i, z in
                        let yy = y(z, top, h), active = grabbed == i
                        HStack(spacing: 4) {
                            Text(String(format: "%.1f", z)).font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .padding(.horizontal, 3).padding(.vertical, 1)
                                .background(Capsule().fill(Color.black.opacity(0.55)))
                                .foregroundColor(.white)
                            Circle().fill(Color.yellow)
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: active ? 3 : 2))
                                .overlay(Image(systemName: "pause.fill").font(.system(size: 8, weight: .bold)).foregroundColor(.black))
                                .frame(width: active ? 26 : 22, height: active ? 26 : 22)
                                .shadow(radius: 2)
                        }
                        .offset(x: -14, y: yy - (active ? 13 : 11))
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if grabbed == nil { grabbed = nearest(g.startLocation.y, h, top) }
                        guard let i = grabbed, plate.pauseHeights.indices.contains(i), h > 0 else { return }
                        var z = Float(1 - min(max(g.location.y / h, 0), 1)) * top
                        z = min(max((z * 10).rounded() / 10, 0.2), max(0.2, top - 0.1))
                        if plate.pauseHeights[i] != z {
                            if Int(plate.pauseHeights[i]) != Int(z) { SliderTicker.shared.tick() }
                            plate.pauseHeights[i] = z
                        }
                    }
                    .onEnded { _ in grabbed = nil; plate.pauseHeights.sort() })
            }
            Text("0").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(width: embedded ? 84 : 92)
        .frame(maxHeight: embedded ? 230 : 440)
        .padding(.vertical, embedded ? 0 : 10)
        .modifier(SliderGlass(off: embedded))
    }

    private func y(_ z: Float, _ top: Float, _ h: CGFloat) -> CGFloat { h * CGFloat(1 - min(max(z, 0), top) / top) }

    private func nearest(_ touch: CGFloat, _ h: CGFloat, _ top: Float) -> Int? {
        var best: (Int, CGFloat)? = nil
        for (i, z) in plate.pauseHeights.enumerated() {
            let d = abs(touch - y(z, top, h))
            if d <= 44, best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }
}

/// The first row of a folding list — the same card look as the Connect row:
/// icon, title, a line below, chevron that turns when open.
struct CollapsibleRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    @Binding var open: Bool
    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { open.toggle() }
        } label: {
            HStack {
                Image(systemName: icon).foregroundColor(tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? lz(en: "expanded", de: "aufgeklappt", fr: "développé", es: "desplegado", pt: "expandido", it: "espanso", zh: "已展开", tr: "açık", ru: "развёрнуто", pl: "rozwinięte")
                                 : lz(en: "collapsed", de: "zugeklappt", fr: "réduit", es: "plegado", pt: "recolhido", it: "compresso", zh: "已收起", tr: "kapalı", ru: "свёрнуто", pl: "zwinięte"))
    }
}

// MARK: - Arranging the plate's tool bar

/// Drag to reorder, the red minus puts a tool away, the green plus brings
/// it back. Stored per device (the bar's order and the put-away tools).
struct ToolBarEditor: View {
    let all: [ModelOrientView.Tool]
    @Binding var order: String
    @Binding var hidden: String
    let icon: (ModelOrientView.Tool) -> String
    let title: (ModelOrientView.Tool) -> String
    @Environment(\.dismiss) private var dismiss
    @AppStorage("app_language") private var appLanguage: String = "en"
    @State private var shown: [ModelOrientView.Tool] = []
    @State private var away: [ModelOrientView.Tool] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(shown, id: \.self) { tool in
                        HStack(spacing: 12) {
                            // One tap puts it away (nothing is deleted). Undo
                            // always stays — without it a slip cannot be taken back.
                            Button {
                                withAnimation { shown.removeAll { $0 == tool }; away.append(tool) }
                                save()
                            } label: {
                                Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.white, .red)
                            }
                            .buttonStyle(.plain)
                            .opacity(tool == .undo ? 0 : 1)
                            .disabled(tool == .undo)
                            row(tool)
                        }
                    }
                    .onMove { shown.move(fromOffsets: $0, toOffset: $1); save() }
                } header: {
                    Text(lz(en: "In the bar", de: "In der Leiste", fr: "Dans la barre", es: "En la barra", pt: "Na barra", it: "Nella barra", zh: "在工具栏中", tr: "Çubukta", ru: "На панели", pl: "Na pasku"))
                }
                if !away.isEmpty {
                    Section {
                        ForEach(away, id: \.self) { tool in
                            Button {
                                withAnimation { away.removeAll { $0 == tool }; shown.append(tool) }
                                save()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.white, .green)
                                    row(tool)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(lz(en: "Put away", de: "Ausgeblendet", fr: "Masqués", es: "Ocultas", pt: "Ocultas", it: "Nascosti", zh: "已隐藏", tr: "Gizli", ru: "Скрытые", pl: "Ukryte"))
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(lz(en: "Tools", de: "Werkzeuge", fr: "Outils", es: "Herramientas", pt: "Ferramentas", it: "Strumenti", zh: "工具", tr: "Araçlar", ru: "Инструменты", pl: "Narzędzia"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        withAnimation { shown = all; away = [] }
                        order = ""; hidden = ""
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .disabled(order.isEmpty && hidden.isEmpty)
                    .accessibilityLabel(lz(en: "Reset", de: "Zurücksetzen", fr: "Réinitialiser", es: "Restablecer", pt: "Repor", it: "Ripristina", zh: "重置", tr: "Sıfırla", ru: "Сбросить", pl: "Resetuj"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "OK", it: "Fine", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
        }
        .onAppear(perform: load)
    }

    private func row(_ tool: ModelOrientView.Tool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(tool)).font(.body.weight(.medium)).foregroundStyle(Color.accentColor).frame(width: 28)
            Text(title(tool))
        }
    }

    private func load() {
        let off = Set(hidden.split(separator: ",").compactMap { ModelOrientView.Tool(rawValue: String($0)) })
        let saved = order.split(separator: ",").compactMap { ModelOrientView.Tool(rawValue: String($0)) }.filter(all.contains)
        let ordered = saved + all.filter { !saved.contains($0) }
        shown = ordered.filter { !off.contains($0) }
        away = all.filter { off.contains($0) }
    }

    private func save() {
        order = shown.map(\.rawValue).joined(separator: ",")
        hidden = away.map(\.rawValue).joined(separator: ",")
    }
}
