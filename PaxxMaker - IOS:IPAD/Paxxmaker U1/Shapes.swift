import SwiftUI
import SceneKit
import UIKit
import Metal

// MARK: - Simple shapes and text, made on the phone
//
// Like Orca's "Add primitive": a cube, cylinder, sphere, cone, ring or a
// line of text, sized in millimetres, put onto the plate as an ordinary
// object (it slices as an STL like any model). Text can stand on a base
// plate — then the letters are painted in another head, one object.

enum ShapeKind: String, CaseIterable, Identifiable, Codable {
    case box, cylinder, sphere, cone, ring, text
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .box: return "cube"
        case .cylinder: return "cylinder"
        case .sphere: return "circle.circle"
        case .cone: return "cone"
        case .ring: return "circle.dotted.circle"
        case .text: return "textformat"
        }
    }

    var title: String {
        switch self {
        case .box: return lz(en: "Cube", de: "Würfel", fr: "Cube", es: "Cubo", pt: "Cubo", it: "Cubo", zh: "立方体", tr: "Küp", ru: "Куб", pl: "Sześcian")
        case .cylinder: return lz(en: "Cylinder", de: "Zylinder", fr: "Cylindre", es: "Cilindro", pt: "Cilindro", it: "Cilindro", zh: "圆柱", tr: "Silindir", ru: "Цилиндр", pl: "Walec")
        case .sphere: return lz(en: "Sphere", de: "Kugel", fr: "Sphère", es: "Esfera", pt: "Esfera", it: "Sfera", zh: "球体", tr: "Küre", ru: "Шар", pl: "Kula")
        case .cone: return lz(en: "Cone", de: "Kegel", fr: "Cône", es: "Cono", pt: "Cone", it: "Cono", zh: "圆锥", tr: "Koni", ru: "Конус", pl: "Stożek")
        case .ring: return lz(en: "Ring", de: "Ring", fr: "Anneau", es: "Anillo", pt: "Anel", it: "Anello", zh: "圆环", tr: "Halka", ru: "Кольцо", pl: "Pierścień")
        case .text: return lz(en: "Text", de: "Text", fr: "Texte", es: "Texto", pt: "Texto", it: "Testo", zh: "文字", tr: "Metin", ru: "Текст", pl: "Tekst")
        }
    }
}

/// Everything the sheet can set; kept between uses (per device).
struct ShapeParams: Codable, Equatable {
    var kind: ShapeKind = .box
    // Cube
    var cubeEqual = true
    var width: Double = 20, depth: Double = 20, height: Double = 20
    // Round shapes
    var diameter: Double = 20, topDiameter: Double = 0, roundHeight: Double = 20
    // Ring
    var ringOuter: Double = 40, ringTube: Double = 8
    // Text
    var text = "PaxxMaker"
    var font = TextFont.rounded
    var letterHeight: Double = 10, letterDepth: Double = 2
    var base = true, baseMargin: Double = 4, baseThickness: Double = 2
    var textHead = 2
    /// On a part (from the plate with a part selected): what the shape is to it.
    var role: PartRole? = nil

    enum TextFont: String, Codable, CaseIterable, Identifiable {
        case rounded, bold, serif, mono, condensed, script
        var id: String { rawValue }
        /// A real font name (postscript) — iOS ships all of them.
        var postscript: String {
            switch self {
            case .rounded: return "AvenirNext-Heavy"
            case .bold: return "HelveticaNeue-Bold"
            case .serif: return "Georgia-Bold"
            case .mono: return "Menlo-Bold"
            case .condensed: return "AvenirNextCondensed-Heavy"
            case .script: return "SnellRoundhand-Black"
            }
        }
        var sample: Font { .custom(postscript, size: 17) }
    }

    static let storeKey = "shape_params_v1"
    static func load() -> ShapeParams {
        (UserDefaults.standard.data(forKey: storeKey)).flatMap { try? JSONDecoder().decode(ShapeParams.self, from: $0) } ?? ShapeParams()
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.storeKey) } }
}

/// The finished shape: its mesh and, for text on a base, the letters'
/// triangles painted in another head (state = head number).
struct ShapeResult {
    var mesh: TriMesh
    var paint: [Int32: UInt8] = [:]
    /// .part = an object of its own; else a volume on the selected part.
    var role: PartRole = .part
    var kind: ShapeKind = .box
}

// MARK: Geometry

enum ShapeMaker {
    /// One triangle soup in millimetres, standing on Z = 0, outward normals.
    @MainActor static func make(_ p: ShapeParams, multiHead: Bool) -> ShapeResult? {
        var m = TriMesh()
        func f(_ v: Double) -> Float { Float(v) }
        switch p.kind {
        case .box:
            let w = f(p.width), d = f(p.cubeEqual ? p.width : p.depth), h = f(p.cubeEqual ? p.width : p.height)
            box(&m, min: SIMD3(-w / 2, -d / 2, 0), max: SIMD3(w / 2, d / 2, h))
            m.name = p.cubeEqual ? "\(ShapeKind.box.title) \(fmt(p.width))" : "\(ShapeKind.box.title) \(fmt(p.width))×\(fmt(p.depth))×\(fmt(p.height))"
        case .cylinder:
            let r = f(p.diameter) / 2, h = f(p.roundHeight)
            revolve(&m, profile: [SIMD2(r, 0), SIMD2(r, h)], segments: segments(r))
            m.name = "\(ShapeKind.cylinder.title) Ø\(fmt(p.diameter))×\(fmt(p.roundHeight))"
        case .sphere:
            let r = f(p.diameter) / 2
            let n = max(16, segments(r) / 2)
            let prof = (0...n).map { i -> SIMD2<Float> in
                let a = Float.pi * Float(i) / Float(n)
                // The poles exactly on the axis (sin π is not quite 0 in floats).
                return SIMD2(i == 0 || i == n ? 0 : r * sin(a), i == n ? 2 * r : r * (1 - cos(a)))
            }
            revolve(&m, profile: prof, segments: segments(r))
            m.name = "\(ShapeKind.sphere.title) Ø\(fmt(p.diameter))"
        case .cone:
            let r1 = f(p.diameter) / 2, r2 = f(p.topDiameter) / 2, h = f(p.roundHeight)
            revolve(&m, profile: [SIMD2(r1, 0), SIMD2(r2, h)], segments: segments(max(r1, r2)))
            m.name = "\(ShapeKind.cone.title) Ø\(fmt(p.diameter))×\(fmt(p.roundHeight))"
        case .ring:
            let tube = f(min(p.ringTube, p.ringOuter / 2 - 0.5)) / 2
            let big = f(p.ringOuter) / 2 - tube
            guard tube > 0.2, big > 0 else { return nil }
            let n = max(16, segments(tube))
            let prof = (0...n).map { i -> SIMD2<Float> in
                let a = 2 * Float.pi * Float(i) / Float(n) - .pi / 2      // start at the bottom
                return SIMD2(big + tube * cos(a), tube + tube * sin(a))
            }
            revolve(&m, profile: prof, segments: segments(big + tube))
            m.name = "\(ShapeKind.ring.title) Ø\(fmt(p.ringOuter))"
        case .text:
            let s = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, var letters = textMesh(s, font: p.font, capHeight: f(p.letterHeight), depth: f(p.letterDepth)) else { return nil }
            var paint: [Int32: UInt8] = [:]
            if p.base && (p.role ?? .part) == .part {
                let b = letters.bounds
                let margin = f(p.baseMargin), t = f(p.baseThickness)
                let lo = SIMD2<Float>(b.min.x - margin, b.min.y - margin)
                let hi = SIMD2<Float>(b.max.x + margin, b.max.y + margin)
                let corner: Float = min(margin + 1, (hi.y - lo.y) / 2 - 0.1)
                roundedSlab(&m, min: lo, max: hi, radius: corner, height: t)
                let first = m.triangleCount
                let lift = SIMD3<Float>(0, 0, t)
                letters.vertices = letters.vertices.map { $0 + lift }
                m.vertices += letters.vertices
                if multiHead, p.textHead > 0 {
                    for i in first..<m.triangleCount { paint[Int32(i)] = UInt8(p.textHead) }
                }
            } else {
                m = letters
            }
            m.name = s.count > 24 ? String(s.prefix(24)) + "…" : s
            return m.triangleCount > 0 ? ShapeResult(mesh: m, paint: paint, kind: .text) : nil
        }
        return m.triangleCount > 0 ? ShapeResult(mesh: m, kind: p.kind) : nil
    }

    private static func fmt(_ v: Double) -> String {
        v.rounded() == v ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }

    /// Fine enough to print round (about 0.6 mm per edge), never wasteful.
    private static func segments(_ r: Float) -> Int {
        min(256, max(32, Int((2 * Float.pi * r / 0.6).rounded())))
    }

    private static func tri(_ m: inout TriMesh, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
        // Leave out slivers (a pole of the sphere, a cone's tip).
        guard a != b, b != c, a != c, simd_length(simd_cross(b - a, c - a)) > 1e-7 else { return }
        m.vertices += [a, b, c]
    }
    /// a, b, c, d counter-clockwise seen from outside.
    private static func quad(_ m: inout TriMesh, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
        tri(&m, a, b, c); tri(&m, a, c, d)
    }

    private static func box(_ m: inout TriMesh, min l: SIMD3<Float>, max h: SIMD3<Float>) {
        let p = { (x: Float, y: Float, z: Float) in SIMD3(x, y, z) }
        quad(&m, p(l.x, l.y, l.z), p(l.x, h.y, l.z), p(h.x, h.y, l.z), p(h.x, l.y, l.z))   // bottom
        quad(&m, p(l.x, l.y, h.z), p(h.x, l.y, h.z), p(h.x, h.y, h.z), p(l.x, h.y, h.z))   // top
        quad(&m, p(l.x, l.y, l.z), p(h.x, l.y, l.z), p(h.x, l.y, h.z), p(l.x, l.y, h.z))   // front
        quad(&m, p(h.x, h.y, l.z), p(l.x, h.y, l.z), p(l.x, h.y, h.z), p(h.x, h.y, h.z))   // back
        quad(&m, p(l.x, h.y, l.z), p(l.x, l.y, l.z), p(l.x, l.y, h.z), p(l.x, h.y, h.z))   // left
        quad(&m, p(h.x, l.y, l.z), p(h.x, h.y, l.z), p(h.x, h.y, h.z), p(h.x, l.y, h.z))   // right
    }

    /// A profile (radius, height) from bottom to top turned around Z; open
    /// ends with a radius get a flat cap.
    private static func revolve(_ m: inout TriMesh, profile: [SIMD2<Float>], segments n: Int) {
        let ring = (0..<n).map { i -> (Float, Float) in
            let a = 2 * Float.pi * Float(i) / Float(n); return (cos(a), sin(a))
        }
        func pt(_ k: Int, _ i: Int) -> SIMD3<Float> {
            let (c, s) = ring[i % n]; let q = profile[k]
            // "+ 0" turns −0 into 0: a cone's tip is one point, not two.
            return SIMD3(q.x * c + 0, q.x * s + 0, q.y)
        }
        for k in 0..<(profile.count - 1) {
            for i in 0..<n { quad(&m, pt(k, i), pt(k, i + 1), pt(k + 1, i + 1), pt(k + 1, i)) }
        }
        let closed = profile.count > 2 && simd_distance(profile.first!, profile.last!) < 1e-4
        if !closed, let b = profile.first, b.x > 0 {
            let c = SIMD3<Float>(0, 0, b.y)
            for i in 0..<n { tri(&m, c, pt(0, i + 1), pt(0, i)) }
        }
        if !closed, let t = profile.last, t.x > 0 {
            let k = profile.count - 1, c = SIMD3<Float>(0, 0, t.y)
            for i in 0..<n { tri(&m, c, pt(k, i), pt(k, i + 1)) }
        }
    }

    /// A rounded rectangle plate (the text's base).
    private static func roundedSlab(_ m: inout TriMesh, min lo: SIMD2<Float>, max hi: SIMD2<Float>, radius: Float, height h: Float) {
        let r = max(0, radius), steps = 10
        var pts: [SIMD2<Float>] = []
        let corners: [(SIMD2<Float>, Float)] = [(SIMD2(hi.x - r, lo.y + r), -.pi / 2), (SIMD2(hi.x - r, hi.y - r), 0),
                                                 (SIMD2(lo.x + r, hi.y - r), .pi / 2), (SIMD2(lo.x + r, lo.y + r), .pi)]
        for (c, start) in corners {
            for s in 0...steps {
                let a = start + Float(s) / Float(steps) * .pi / 2
                pts.append(c + r * SIMD2(cos(a), sin(a)))
            }
        }
        let mid = (lo + hi) / 2
        let n = pts.count
        for i in 0..<n {
            let a = pts[i], b = pts[(i + 1) % n]
            tri(&m, SIMD3(mid, 0), SIMD3(b, 0), SIMD3(a, 0))                 // bottom (seen from below)
            tri(&m, SIMD3(mid, h), SIMD3(a, h), SIMD3(b, h))                 // top
            quad(&m, SIMD3(a, 0), SIMD3(b, 0), SIMD3(b, h), SIMD3(a, h))     // side
        }
    }

    /// The letters as a solid lying on the bed, readable from above.
    /// SceneKit's text geometry does the outlines and holes; its triangles
    /// are taken over as they are.
    @MainActor private static func textMesh(_ s: String, font: ShapeParams.TextFont, capHeight: Float, depth: Float) -> TriMesh? {
        let size: CGFloat = 100
        let ui = UIFont(name: font.postscript, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
        let t = SCNText(string: s, extrusionDepth: 10)      // font units; set to the asked depth below
        t.font = ui
        t.flatness = 0.3
        t.chamferRadius = 0
        // SceneKit builds a text's triangles only when it is about to draw
        // them: prepare once off-screen, then they are there (closed, outward).
        let node = SCNNode(geometry: t)
        let scene = SCNScene(); scene.rootNode.addChildNode(node)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        _ = renderer.prepare(node, shouldAbortBlock: nil)
        let g = t as SCNGeometry
        guard let src = g.sources(for: .vertex).first, src.componentsPerVector >= 3, src.bytesPerComponent == 4 else { return nil }
        var pos: [SIMD3<Float>] = []
        pos.reserveCapacity(src.vectorCount)
        src.data.withUnsafeBytes { raw in
            for i in 0..<src.vectorCount {
                let o = src.dataOffset + i * src.dataStride
                pos.append(SIMD3(raw.load(fromByteOffset: o, as: Float.self),
                                 raw.load(fromByteOffset: o + 4, as: Float.self),
                                 raw.load(fromByteOffset: o + 8, as: Float.self)))
            }
        }
        var m = TriMesh()
        for e in g.elements where e.primitiveType == .triangles {
            e.data.withUnsafeBytes { raw in
                func idx(_ k: Int) -> Int {
                    switch e.bytesPerIndex {
                    case 2: return Int(raw.load(fromByteOffset: k * 2, as: UInt16.self))
                    case 4: return Int(raw.load(fromByteOffset: k * 4, as: UInt32.self))
                    default: return Int(raw.load(fromByteOffset: k, as: UInt8.self))
                    }
                }
                for p in 0..<e.primitiveCount {
                    let a = idx(p * 3), b = idx(p * 3 + 1), c = idx(p * 3 + 2)
                    guard a < pos.count, b < pos.count, c < pos.count else { continue }
                    tri(&m, pos[a], pos[b], pos[c])
                }
            }
        }
        guard m.triangleCount > 0 else { return nil }
        // Font units → mm: capital letters as tall as asked; centred, on Z = 0.
        let k = capHeight / Float(ui.capHeight)
        let b = m.bounds
        let centre = SIMD3((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2, b.min.z)
        m.vertices = m.vertices.map { ($0 - centre) * SIMD3(k, k, 1) }
        // Depth exactly as asked (the extrusion was set in font units).
        let zt = m.bounds.max.z
        if zt > 0 { m.vertices = m.vertices.map { SIMD3($0.x, $0.y, $0.z / zt * depth) } }
        return m
    }
}

// MARK: - The sheet

struct ShapeSheet: View {
    /// Colours of the four heads (U1) — for the text colour; empty otherwise.
    var headColors: [Color] = []
    /// The part selected on the plate: the shape can go onto it as a hole
    /// or modifier. nil = only as an object of its own.
    var target: String? = nil
    var onAdd: (ShapeResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("app_language") private var appLanguage: String = "en"
    @State private var p = ShapeParams.load()
    @State private var result: ShapeResult? = nil
    @FocusState private var textFocused: Bool
    @Environment(\.verticalSizeClass) private var vSize

    private var multiHead: Bool { !headColors.isEmpty }
    /// Going onto the selected part as a positive or negative part or modifier.
    private var asVolume: Bool { target != nil && (p.role ?? .part) != .part }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    kindPicker
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    ShapePreview(mesh: result?.mesh, paint: result?.paint ?? [:], base: Color.accentColor,
                                 painted: headColors[safe: p.textHead - 1] ?? .orange, readable: p.kind == .text)
                        // Phone on its side: a smaller preview, so the settings
                        // are in view without scrolling.
                        .frame(height: vSize == .compact ? 110 : 190)
                        .listRowInsets(EdgeInsets())
                }
                if let target { useSection(target) }
                Section { fields }
            }
            .navigationTitle(lz(en: "Shape or text", de: "Form oder Text", fr: "Forme ou texte", es: "Forma o texto", pt: "Forma ou texto", it: "Forma o testo", zh: "形状或文字", tr: "Şekil veya metin", ru: "Фигура или текст", pl: "Kształt lub tekst"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard var r = result else { return }
                        p.save()
                        r.role = target == nil ? .part : (p.role ?? .part)
                        onAdd(r)
                        dismiss()
                    } label: {
                        Label(lz(en: "Add", de: "Hinzufügen", fr: "Ajouter", es: "Añadir", pt: "Adicionar", it: "Aggiungi", zh: "添加", tr: "Ekle", ru: "Добавить", pl: "Dodaj"), systemImage: "plus")
                            .labelStyle(.titleAndIcon)
                    }
                    .fontWeight(.semibold)
                    .disabled(result == nil)
                }
            }
            .onAppear(perform: rebuild)
            .onChange(of: p) { _, _ in rebuild() }
        }
    }

    /// Without a selected part there is nothing to join or cut: always a
    /// separate object, whatever type was chosen last time (else text lost
    /// its base plate).
    private func rebuild() {
        var q = p
        if target == nil { q.role = .part }
        result = ShapeMaker.make(q, multiHead: multiHead)
    }

    /// Onto the selected part: printed as a part of its own, cut out as a
    /// hole (text: engraved), or as a modifier.
    @ViewBuilder private func useSection(_ target: String) -> some View {
        Section {
            HStack(spacing: 6) {
                ForEach([PartRole.part, .positive, .negative, .modifier]) { r in
                    let on = (p.role ?? .part) == r
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.snappy(duration: 0.2)) { p.role = r }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: r.icon).font(.system(size: 18, weight: .medium)).frame(height: 22)
                            Text(r.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Color(r.colour) : Color.secondary.opacity(0.12)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        } footer: {
            switch p.role ?? .part {
            case .part:
                Text(lz(en: "A separate object on the plate.", de: "Ein eigenes Objekt auf der Platte.", fr: "Un objet séparé sur le plateau.", es: "Un objeto aparte en la cama.", pt: "Um objeto separado na mesa.", it: "Un oggetto separato sul piano.", zh: "打印板上的独立对象。", tr: "Tablada ayrı bir nesne.", ru: "Отдельный объект на столе.", pl: "Osobny obiekt na stole."))
            case .positive:
                Text(p.kind == .text
                     ? lz(en: "Raised letters on top of „\(target)“, printed as one with it — in its own head if you like.", de: "Erhabene Schrift oben auf „\(target)“, mit ihm verschmolzen gedruckt — auf Wunsch in eigenem Kopf.", fr: "Lettres en relief sur « \(target) », imprimées d'un seul tenant — dans sa propre tête si tu veux.", es: "Letras en relieve sobre «\(target)», impresas como una sola pieza; con su propio cabezal si quieres.", pt: "Letras em relevo sobre “\(target)”, impressas como uma só peça — em cabeça própria, se quiser.", it: "Lettere in rilievo su «\(target)», stampate tutt'uno — con una testa propria, se vuoi.", zh: "在“\(target)”顶部的凸起文字，与其融为一体打印——也可用单独喷头。", tr: "„\(target)“ üstünde kabartma yazı, onunla tek parça basılır — istersen kendi kafasıyla.", ru: "Выпуклые буквы сверху на «\(target)», печатаются с ним как одно целое — при желании своей головкой.", pl: "Wypukłe litery na „\(target)”, drukowane jako całość — jeśli chcesz, własną głowicą.")
                     : lz(en: "Sits on „\(target)“ and is printed as one with it — in its own head if you like.", de: "Sitzt auf „\(target)“ und wird mit ihm verschmolzen gedruckt — auf Wunsch in eigenem Kopf.", fr: "Posé sur « \(target) » et imprimé d'un seul tenant — dans sa propre tête si tu veux.", es: "Se apoya en «\(target)» y se imprime como una sola pieza; con su propio cabezal si quieres.", pt: "Fica sobre “\(target)” e é impresso como uma só peça — em cabeça própria, se quiser.", it: "Poggia su «\(target)» e viene stampato tutt'uno — con una testa propria, se vuoi.", zh: "位于“\(target)”上，与其融为一体打印——也可用单独喷头。", tr: "„\(target)“ üstünde durur ve onunla tek parça basılır — istersen kendi kafasıyla.", ru: "Стоит на «\(target)» и печатается с ним как одно целое — при желании своей головкой.", pl: "Stoi na „\(target)” i drukuje się z nim jako całość — jeśli chcesz, własną głowicą."))
            case .negative:
                Text(p.kind == .text
                     ? lz(en: "Engraved into the top of „\(target)“.", de: "Wird oben in „\(target)“ eingraviert.", fr: "Gravé sur le dessus de « \(target) ».", es: "Se graba en la parte superior de «\(target)».", pt: "Gravado no topo de “\(target)”.", it: "Inciso sulla parte superiore di «\(target)».", zh: "刻入“\(target)”顶部。", tr: "„\(target)“ üstüne kazınır.", ru: "Гравируется сверху на «\(target)».", pl: "Grawerowane na górze „\(target)”.")
                     : lz(en: "Cut out of „\(target)“ as a hole.", de: "Wird als Loch aus „\(target)“ ausgeschnitten.", fr: "Découpé dans « \(target) » comme un trou.", es: "Se recorta de «\(target)» como hueco.", pt: "Recortado de “\(target)” como furo.", it: "Ritagliato da «\(target)» come foro.", zh: "作为开孔从“\(target)”中挖去。", tr: "„\(target)“ içinden delik olarak kesilir.", ru: "Вырезается из «\(target)» как отверстие.", pl: "Wycinane z „\(target)” jako otwór."))
            case .modifier:
                Text(lz(en: "Changes infill, walls or head inside „\(target)“ — set it with the Type tool.", de: "Ändert Füllung, Wände oder Kopf innerhalb von „\(target)“ — einstellbar mit dem Werkzeug Art.", fr: "Modifie remplissage, parois ou tête dans « \(target) » — réglable avec l'outil Type.", es: "Cambia relleno, paredes o cabezal dentro de «\(target)»; se ajusta con la herramienta Tipo.", pt: "Muda preenchimento, paredes ou cabeça dentro de “\(target)” — ajuste com a ferramenta Tipo.", it: "Cambia riempimento, pareti o testa dentro «\(target)» — si regola con lo strumento Tipo.", zh: "改变“\(target)”内部的填充、墙层或喷头——用“类型”工具设置。", tr: "„\(target)“ içinde dolgu, duvar veya kafayı değiştirir — Tür aracıyla ayarlanır.", ru: "Меняет заполнение, стенки или головку внутри «\(target)» — настраивается инструментом «Тип».", pl: "Zmienia wypełnienie, ściany lub głowicę wewnątrz „\(target)” — ustawiane narzędziem Typ."))
            default:
                EmptyView()
            }
        }
    }

    /// Big icon cards, one per shape — tap to switch.
    private var kindPicker: some View {
        // All six side by side, sharing the width — nothing hidden off-screen.
        HStack(spacing: 6) {
            ForEach(ShapeKind.allCases) { k in
                let on = p.kind == k
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.snappy(duration: 0.2)) { p.kind = k }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: k.icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                        Text(k.title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity).frame(height: 56)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(on ? Color.accentColor : Color.secondary.opacity(0.12)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var tWidth: String { lz(en: "Width", de: "Breite", fr: "Largeur", es: "Ancho", pt: "Largura", it: "Larghezza", zh: "宽度", tr: "Genişlik", ru: "Ширина", pl: "Szerokość") }
    private var tDepth: String { lz(en: "Depth", de: "Tiefe", fr: "Profondeur", es: "Profundidad", pt: "Profundidade", it: "Profondità", zh: "深度", tr: "Derinlik", ru: "Глубина", pl: "Głębokość") }
    private var tHeight: String { lz(en: "Height", de: "Höhe", fr: "Hauteur", es: "Altura", pt: "Altura", it: "Altezza", zh: "高度", tr: "Yükseklik", ru: "Высота", pl: "Wysokość") }
    private var tDiameter: String { lz(en: "Diameter", de: "Durchmesser", fr: "Diamètre", es: "Diámetro", pt: "Diâmetro", it: "Diametro", zh: "直径", tr: "Çap", ru: "Диаметр", pl: "Średnica") }

    @ViewBuilder private var fields: some View {
        switch p.kind {
        case .box:
            Toggle(isOn: $p.cubeEqual) {
                Label(lz(en: "All sides equal", de: "Alle Seiten gleich", fr: "Tous les côtés égaux", es: "Todos los lados iguales", pt: "Todos os lados iguais", it: "Lati tutti uguali", zh: "各边相等", tr: "Tüm kenarlar eşit", ru: "Все стороны равны", pl: "Wszystkie boki równe"),
                      systemImage: "equal.square")
            }
            if p.cubeEqual {
                MeasureRow(title: lz(en: "Edge length", de: "Kantenlänge", fr: "Longueur d'arête", es: "Longitud de arista", pt: "Comprimento da aresta", it: "Lunghezza spigolo", zh: "边长", tr: "Kenar uzunluğu", ru: "Длина ребра", pl: "Długość krawędzi"),
                           value: $p.width, range: 1...300)
            } else {
                MeasureRow(title: tWidth, value: $p.width, range: 1...300)
                MeasureRow(title: tDepth, value: $p.depth, range: 1...300)
                MeasureRow(title: tHeight, value: $p.height, range: 0.2...300)
            }
        case .cylinder:
            MeasureRow(title: tDiameter, value: $p.diameter, range: 1...300)
            MeasureRow(title: tHeight, value: $p.roundHeight, range: 0.2...300)
        case .sphere:
            MeasureRow(title: tDiameter, value: $p.diameter, range: 1...300)
        case .cone:
            MeasureRow(title: lz(en: "Diameter at the bottom", de: "Durchmesser unten", fr: "Diamètre en bas", es: "Diámetro abajo", pt: "Diâmetro embaixo", it: "Diametro in basso", zh: "底部直径", tr: "Alt çap", ru: "Диаметр внизу", pl: "Średnica na dole"),
                       value: $p.diameter, range: 1...300)
            MeasureRow(title: lz(en: "Diameter at the top", de: "Durchmesser oben", fr: "Diamètre en haut", es: "Diámetro arriba", pt: "Diâmetro em cima", it: "Diametro in alto", zh: "顶部直径", tr: "Üst çap", ru: "Диаметр вверху", pl: "Średnica u góry"),
                       value: $p.topDiameter, range: 0...300)
            MeasureRow(title: tHeight, value: $p.roundHeight, range: 0.2...300)
        case .ring:
            MeasureRow(title: lz(en: "Outer diameter", de: "Außendurchmesser", fr: "Diamètre extérieur", es: "Diámetro exterior", pt: "Diâmetro externo", it: "Diametro esterno", zh: "外径", tr: "Dış çap", ru: "Внешний диаметр", pl: "Średnica zewnętrzna"),
                       value: $p.ringOuter, range: 4...300)
            MeasureRow(title: lz(en: "Thickness", de: "Stärke", fr: "Épaisseur", es: "Grosor", pt: "Espessura", it: "Spessore", zh: "粗细", tr: "Kalınlık", ru: "Толщина", pl: "Grubość"),
                       value: $p.ringTube, range: 1...(max(1.5, p.ringOuter / 2 - 0.5)))
        case .text:
            TextField(lz(en: "Your text", de: "Dein Text", fr: "Ton texte", es: "Tu texto", pt: "Seu texto", it: "Il tuo testo", zh: "输入文字", tr: "Metnin", ru: "Ваш текст", pl: "Twój tekst"), text: $p.text)
                .font(.title3.weight(.semibold))
                .focused($textFocused)
                .submitLabel(.done)
            Picker(lz(en: "Font", de: "Schrift", fr: "Police", es: "Fuente", pt: "Fonte", it: "Carattere", zh: "字体", tr: "Yazı tipi", ru: "Шрифт", pl: "Czcionka"), selection: $p.font) {
                ForEach(ShapeParams.TextFont.allCases) { f in
                    Text(p.text.isEmpty ? "Abc" : String(p.text.prefix(14))).font(f.sample).tag(f)
                }
            }
            .pickerStyle(.navigationLink)
            MeasureRow(title: lz(en: "Letter height", de: "Buchstabenhöhe", fr: "Hauteur des lettres", es: "Altura de letra", pt: "Altura das letras", it: "Altezza lettere", zh: "字高", tr: "Harf yüksekliği", ru: "Высота букв", pl: "Wysokość liter"),
                       value: $p.letterHeight, range: 3...150)
            MeasureRow(title: lz(en: "Letter thickness", de: "Buchstabenstärke", fr: "Épaisseur des lettres", es: "Grosor de letra", pt: "Espessura das letras", it: "Spessore lettere", zh: "字厚", tr: "Harf kalınlığı", ru: "Толщина букв", pl: "Grubość liter"),
                       value: $p.letterDepth, range: 0.4...50)
            // A hole or modifier is only the letters — no plate, no colour.
            if !asVolume {
                Toggle(isOn: $p.base.animation(.snappy)) {
                    Label(lz(en: "Base plate", de: "Grundplatte", fr: "Plaque de base", es: "Placa base", pt: "Placa base", it: "Piastra di base", zh: "底板", tr: "Taban plakası", ru: "Основание", pl: "Płytka bazowa"),
                          systemImage: "rectangle.on.rectangle")
                }
                if p.base {
                    MeasureRow(title: lz(en: "Border", de: "Rand", fr: "Bordure", es: "Borde", pt: "Borda", it: "Bordo", zh: "边距", tr: "Kenar payı", ru: "Поле", pl: "Margines"),
                               value: $p.baseMargin, range: 0...50)
                    MeasureRow(title: lz(en: "Plate thickness", de: "Plattenstärke", fr: "Épaisseur de la plaque", es: "Grosor de la placa", pt: "Espessura da placa", it: "Spessore piastra", zh: "底板厚度", tr: "Plaka kalınlığı", ru: "Толщина основания", pl: "Grubość płytki"),
                               value: $p.baseThickness, range: 0.4...30)
                    if multiHead {
                        // The letters in another head: one tap on its colour.
                        HStack {
                            Text(lz(en: "Text colour", de: "Textfarbe", fr: "Couleur du texte", es: "Color del texto", pt: "Cor do texto", it: "Colore del testo", zh: "文字颜色", tr: "Metin rengi", ru: "Цвет текста", pl: "Kolor tekstu"))
                            Spacer()
                            ForEach(1...4, id: \.self) { h in
                                let on = p.textHead == h
                                Button { UISelectionFeedbackGenerator().selectionChanged(); p.textHead = h } label: {
                                    ZStack {
                                        Circle().fill(headColors[safe: h - 1] ?? .gray).frame(width: 28, height: 28)
                                        Text("\(h)").font(.caption.weight(.bold))
                                            .foregroundColor(UIColor(headColors[safe: h - 1] ?? .gray).isLight ? .black : .white)
                                    }
                                    .padding(3)
                                    .overlay(Circle().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2.5))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(lz(en: "Head \(h)", de: "Kopf \(h)", fr: "Tête \(h)", es: "Cabezal \(h)", pt: "Cabeça \(h)", it: "Testa \(h)", zh: "喷头 \(h)", tr: "Kafa \(h)", ru: "Головка \(h)", pl: "Głowica \(h)"))
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A measure in mm: the number to type, − and + beside it.
private struct MeasureRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @State private var text = ""
    @FocusState private var focused: Bool

    private var step: Double { value < 5 ? 0.5 : (value < 50 ? 1 : 5) }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            HStack(spacing: 2) {
                // Tapped: empty, the old value as a grey hint — typing replaces it.
                TextField(show(value), text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 56)
                    .focused($focused)
                    .onSubmit(commit)
                Text("mm").foregroundStyle(.secondary).font(.subheadline)
            }
            Stepper("", onIncrement: { set(value + step) }, onDecrement: { set(value - step) })
                .labelsHidden()
        }
        .onAppear { text = show(value) }
        .onChange(of: value) { _, v in if !focused { text = show(v) } }
        .onChange(of: focused) { _, f in
            if f { text = "" } else { commit() }
        }
        .onChange(of: text) { _, t in
            // Live while typing, as long as it is a number in range.
            if focused, let v = Double(t.replacingOccurrences(of: ",", with: ".")), range.contains(v) { value = v }
        }
        .toolbar {
            if focused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button { focused = false } label: { Image(systemName: "keyboard.chevron.compact.down") }
                }
            }
        }
    }

    private func set(_ v: Double) {
        UISelectionFeedbackGenerator().selectionChanged()
        value = min(max((v * 10).rounded() / 10, range.lowerBound), range.upperBound)
        text = show(value)
    }
    private func commit() {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")) else { text = show(value); return }
        set(v)
    }
    private func show(_ v: Double) -> String {
        v.rounded() == v ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }
}

/// The shape turning slowly — what will land on the plate.
private struct ShapePreview: UIViewRepresentable {
    let mesh: TriMesh?
    let paint: [Int32: UInt8]
    let base: Color
    let painted: Color
    /// Text: held still, facing the reader.
    var readable = false

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.autoenablesDefaultLighting = true
        v.allowsCameraControl = true
        v.scene = SCNScene()
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        guard let scene = v.scene else { return }
        scene.rootNode.childNodes.forEach { $0.removeFromParentNode() }
        guard let mesh, mesh.triangleCount > 0 else { return }
        let b = mesh.bounds
        let centre = (b.min + b.max) / 2
        let ext = b.max - b.min
        let size = max(1, max(ext.x, max(ext.y, ext.z)))
        // Flat things (a name plate) are seen from above, tall ones from the side.
        let flat = ext.z < 0.35 * max(ext.x, ext.y)
        // Two groups: plain and painted triangles, each flat-shaded.
        func geometry(_ pick: (Int) -> Bool, colour: UIColor) -> SCNNode? {
            var verts: [SCNVector3] = [], norms: [SCNVector3] = []
            for i in 0..<mesh.triangleCount where pick(i) {
                let a = mesh.vertices[i * 3] - centre, bb = mesh.vertices[i * 3 + 1] - centre, c = mesh.vertices[i * 3 + 2] - centre
                var n = simd_cross(bb - a, c - a); let l = simd_length(n); if l > 0 { n /= l }
                // Z up in the model, Y up in SceneKit.
                for p in [a, bb, c] { verts.append(SCNVector3(p.x, p.z, -p.y)); norms.append(SCNVector3(n.x, n.z, -n.y)) }
            }
            guard !verts.isEmpty else { return nil }
            let idx = (0..<Int32(verts.count)).map { $0 }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                                elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            let m = SCNMaterial(); m.diffuse.contents = colour; m.lightingModel = .physicallyBased; m.roughness.contents = 0.55
            g.materials = [m]
            return SCNNode(geometry: g)
        }
        let holder = SCNNode()
        if let n = geometry({ paint[Int32($0)] == nil }, colour: UIColor(base)) { holder.addChildNode(n) }
        if !paint.isEmpty, let n = geometry({ paint[Int32($0)] != nil }, colour: UIColor(painted)) { holder.addChildNode(n) }
        holder.scale = SCNVector3(repeating: (flat ? 11.5 : 7.5) / size)
        // Text stays still and readable; other shapes turn slowly on a tilted axis.
        let tilt = SCNNode()
        tilt.eulerAngles = SCNVector3(flat ? 0.95 : 0.45, 0, 0)
        tilt.addChildNode(holder)
        if readable {
            holder.eulerAngles = SCNVector3(0, 0, 0)
        } else {
            holder.eulerAngles = SCNVector3(0, -0.6, 0)
            holder.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 14)))
        }
        scene.rootNode.addChildNode(tilt)
        if v.pointOfView == nil {
            let cam = SCNNode(); cam.camera = SCNCamera(); cam.position = SCNVector3(0, 0, 13)
            scene.rootNode.addChildNode(cam); v.pointOfView = cam
        } else if let cam = v.pointOfView, cam.parent == nil {
            scene.rootNode.addChildNode(cam)
        }
    }
}

private extension SCNVector3 {
    init(repeating v: Float) { self.init(v, v, v) }
}
