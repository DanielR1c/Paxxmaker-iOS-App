import SwiftUI
import CryptoKit

// What PaxxMaker-Connect 1.5 adds with OrcaSlicer 2.5: the plate's statistics,
// a model check with Orca's repair, colour mixing of two heads, and filament
// matching by OrcaSlicer's filament ids.

// MARK: statistics

/// OrcaSlicer's plate statistics as PaxxMaker-Connect hands them on.
struct SliceStats: Decodable {
    struct Head: Decodable, Identifiable {
        var head: Int
        var length_m: Double?
        var weight_g: Double?
        var cost: Double?
        var model_g: Double?
        var tower_g: Double?
        var flush_g: Double?
        var support_g: Double?
        var id: Int { head }
    }
    struct Feature: Decodable, Identifiable {
        var name: String
        var time_s: Int?
        var weight_g: Double?
        var id: String { name }
    }
    var time_s: Int?
    var prepare_s: Int?
    var travel_s: Int?
    var layers: Int?
    var weight_g: Double?
    var cost: Double?
    var changes: Int?
    var heads: [Head]?
    var features: [Feature]?
    var mix_slot: Int?

    /// Orca's feature names in the app's language.
    static func featureName(_ n: String) -> String {
        switch n {
        case "Outer wall": return lz(en: "Outer wall", de: "Außenwand", fr: "Paroi externe", es: "Pared exterior", pt: "Parede externa", it: "Parete esterna", zh: "外墙", tr: "Dış duvar", ru: "Внешний периметр", pl: "Ściana zewnętrzna")
        case "Inner wall": return lz(en: "Inner wall", de: "Innenwand", fr: "Paroi interne", es: "Pared interior", pt: "Parede interna", it: "Parete interna", zh: "内墙", tr: "İç duvar", ru: "Внутренний периметр", pl: "Ściana wewnętrzna")
        case "Overhang wall": return lz(en: "Overhang wall", de: "Überhangwand", fr: "Paroi en surplomb", es: "Pared en voladizo", pt: "Parede em balanço", it: "Parete a sbalzo", zh: "悬垂墙", tr: "Çıkıntı duvarı", ru: "Периметр нависания", pl: "Ściana nawisu")
        case "Sparse infill": return lz(en: "Infill", de: "Füllung", fr: "Remplissage", es: "Relleno", pt: "Preenchimento", it: "Riempimento", zh: "稀疏填充", tr: "Dolgu", ru: "Заполнение", pl: "Wypełnienie")
        case "Internal solid infill": return lz(en: "Solid infill", de: "Massive Füllung", fr: "Remplissage plein", es: "Relleno sólido", pt: "Preenchimento sólido", it: "Riempimento pieno", zh: "内部实心填充", tr: "Katı dolgu", ru: "Сплошное заполнение", pl: "Wypełnienie pełne")
        case "Top surface": return lz(en: "Top surface", de: "Oberseite", fr: "Surface supérieure", es: "Superficie superior", pt: "Superfície superior", it: "Superficie superiore", zh: "顶面", tr: "Üst yüzey", ru: "Верхняя поверхность", pl: "Powierzchnia górna")
        case "Bottom surface": return lz(en: "Bottom surface", de: "Unterseite", fr: "Surface inférieure", es: "Superficie inferior", pt: "Superfície inferior", it: "Superficie inferiore", zh: "底面", tr: "Alt yüzey", ru: "Нижняя поверхность", pl: "Powierzchnia dolna")
        case "Bridge", "Internal Bridge": return lz(en: "Bridge", de: "Brücke", fr: "Pont", es: "Puente", pt: "Ponte", it: "Ponte", zh: "桥接", tr: "Köprü", ru: "Мост", pl: "Most")
        case "Gap infill": return lz(en: "Gap infill", de: "Lückenfüllung", fr: "Remplissage d'espace", es: "Relleno de huecos", pt: "Preenchimento de vãos", it: "Riempimento spazi", zh: "间隙填充", tr: "Boşluk dolgusu", ru: "Заполнение пробелов", pl: "Wypełnienie szczelin")
        case "Prime tower": return lz(en: "Prime tower", de: "Reinigungsturm", fr: "Tour de purge", es: "Torre de purga", pt: "Torre de purga", it: "Torre di spurgo", zh: "擦拭塔", tr: "Temizleme kulesi", ru: "Черновая башня", pl: "Wieża czyszcząca")
        case "Support", "Support transition": return lz(en: "Support", de: "Stütze", fr: "Support", es: "Soporte", pt: "Suporte", it: "Supporto", zh: "支撑", tr: "Destek", ru: "Поддержка", pl: "Podpory")
        case "Support interface": return lz(en: "Support interface", de: "Stützkontakt", fr: "Interface de support", es: "Interfaz de soporte", pt: "Interface de suporte", it: "Interfaccia supporto", zh: "支撑接触面", tr: "Destek arayüzü", ru: "Связующий слой поддержки", pl: "Warstwa łącząca podpór")
        case "Skirt", "Brim": return lz(en: "Skirt / brim", de: "Skirt / Rand", fr: "Jupe / bordure", es: "Falda / borde", pt: "Saia / borda", it: "Skirt / brim", zh: "裙边 / Brim", tr: "Etek / kenar", ru: "Юбка / кайма", pl: "Obwódka / brzeg")
        case "Ironing": return lz(en: "Ironing", de: "Glätten", fr: "Lissage", es: "Planchado", pt: "Passar a ferro", it: "Stiratura", zh: "熨烫", tr: "Ütüleme", ru: "Разглаживание", pl: "Prasowanie")
        default: return n
        }
    }
}

/// The statistics rows under "Result": per head, tool changes, time by part.
struct SliceStatsRows: View {
    let stats: SliceStats
    let currency: String
    let isU1: Bool

    private func g(_ v: Double?) -> String { String(format: "%.1f g", v ?? 0) }

    var body: some View {
        if let heads = stats.heads, !heads.isEmpty {
            ForEach(heads) { h in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(isU1 ? lz(en: "Head \(h.head)", de: "Kopf \(h.head)", fr: "Tête \(h.head)", es: "Cabezal \(h.head)", pt: "Cabeça \(h.head)", it: "Testa \(h.head)", zh: "喷头 \(h.head)", tr: "Kafa \(h.head)", ru: "Головка \(h.head)", pl: "Głowica \(h.head)")
                                  : lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament"))
                        Spacer()
                        Text("\(g(h.weight_g)) · \(String(format: "%.2f m", h.length_m ?? 0))" + (h.cost.map { $0 > 0 ? " · " + EnergyLog.money($0, currency) : "" } ?? ""))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    let parts = breakdown(h)
                    if !parts.isEmpty {
                        Text(parts).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if let c = stats.changes, c > 0 {
            HStack {
                Text(lz(en: "Head changes", de: "Kopfwechsel", fr: "Changements de tête", es: "Cambios de cabezal", pt: "Trocas de cabeça", it: "Cambi testa", zh: "换头次数", tr: "Kafa değişimleri", ru: "Смены головок", pl: "Zmiany głowic"))
                Spacer()
                Text("\(c)").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        if let f = stats.features, !f.isEmpty {
            DisclosureGroup(lz(en: "Time by part", de: "Zeit nach Bereich", fr: "Temps par zone", es: "Tiempo por zona", pt: "Tempo por área", it: "Tempo per zona", zh: "按部位的时间", tr: "Bölüme göre süre", ru: "Время по элементам", pl: "Czas według elementów")) {
                ForEach(f.filter { ($0.time_s ?? 0) > 0 }) { e in
                    HStack {
                        Text(SliceStats.featureName(e.name))
                        Spacer()
                        Text(EnergyLog.duration(e.time_s ?? 0) + " · " + g(e.weight_g))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.footnote)
                }
                if let t = stats.travel_s, t > 0 {
                    HStack {
                        Text(lz(en: "Travel moves", de: "Leerfahrten", fr: "Déplacements", es: "Desplazamientos", pt: "Deslocamentos", it: "Spostamenti", zh: "空驶", tr: "Boş hareketler", ru: "Холостые перемещения", pl: "Ruchy jałowe"))
                        Spacer()
                        Text(EnergyLog.duration(t)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.footnote)
                }
            }
        }
    }

    /// "Model 1.8 g · Tower 2.4 g" — only the parts that use filament.
    private func breakdown(_ h: SliceStats.Head) -> String {
        var out: [String] = []
        let total = h.weight_g ?? 0
        let model = h.model_g ?? 0
        guard total > 0, abs(total - model) > 0.05 else { return "" }
        // OrcaSlicer 2.5 counts the tower of colour mixing against the wrong
        // head at times (parts adding up to more than the head used): then
        // only the total — which matches the G-code — is shown.
        let parts = model + (h.tower_g ?? 0) + (h.flush_g ?? 0) + (h.support_g ?? 0)
        guard abs(parts - total) <= max(0.15, total * 0.1) else { return "" }
        out.append(lz(en: "Model", de: "Modell", fr: "Modèle", es: "Modelo", pt: "Modelo", it: "Modello", zh: "模型", tr: "Model", ru: "Модель", pl: "Model") + " " + g(model))
        if let t = h.tower_g, t > 0.05 { out.append(lz(en: "Tower", de: "Turm", fr: "Tour", es: "Torre", pt: "Torre", it: "Torre", zh: "塔", tr: "Kule", ru: "Башня", pl: "Wieża") + " " + g(t)) }
        if let f = h.flush_g, f > 0.05 { out.append(lz(en: "Flush", de: "Spülen", fr: "Purge", es: "Purga", pt: "Purga", it: "Spurgo", zh: "冲刷", tr: "Temizleme", ru: "Промывка", pl: "Płukanie") + " " + g(f)) }
        if let s = h.support_g, s > 0.05 { out.append(lz(en: "Support", de: "Stütze", fr: "Support", es: "Soporte", pt: "Suporte", it: "Supporto", zh: "支撑", tr: "Destek", ru: "Поддержка", pl: "Podpory") + " " + g(s)) }
        return out.joined(separator: " · ")
    }
}

// MARK: model check

enum MeshCheck {
    /// Edges that belong to one triangle only — holes and cracks. Vertices
    /// are joined by their exact position (an STL repeats them per triangle).
    nonisolated static func openEdges(_ mesh: TriMesh) -> Int {
        struct P: Hashable { let x: UInt32, y: UInt32, z: UInt32 }
        let v = mesh.vertices
        guard v.count >= 3 else { return 0 }
        var ids: [P: UInt32] = [:]
        ids.reserveCapacity(v.count / 2)
        var index = [UInt32](repeating: 0, count: v.count)
        for i in v.indices {
            let p = P(x: v[i].x.bitPattern, y: v[i].y.bitPattern, z: v[i].z.bitPattern)
            if let id = ids[p] { index[i] = id } else { let id = UInt32(ids.count); ids[p] = id; index[i] = id }
        }
        var edges: [UInt64: Int32] = [:]
        edges.reserveCapacity(v.count)
        for t in 0..<(v.count / 3) {
            for k in 0..<3 {
                let a = index[t * 3 + k], b = index[t * 3 + (k + 1) % 3]
                if a == b { continue }
                let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                edges[key, default: 0] += 1
            }
        }
        return edges.values.reduce(0) { $0 + ($1 == 1 ? 1 : 0) }
    }
}

// MARK: colour mixing

/// Two heads printing one colour by taking turns (OrcaSlicer 2.5 "mixed
/// filament"): layer by layer or in finer sub-layers, at a fixed share or as
/// a gradient from bottom to top.
struct MixSettings: Codable, Equatable {
    var on = false
    var headA = 1
    var headB = 2
    /// Share of head A in percent (fixed blend), or at the bottom (gradient).
    var shareA = 50.0
    /// Share of head A at the top (gradient only).
    var shareATop = 10.0
    var gradient = false
    var sublayer = false
    /// Objects that print in the blend; empty = all.
    var objects: Set<UUID> = []

    func applies(to id: UUID) -> Bool { objects.isEmpty || objects.contains(id) }

    /// The colour the blend gives, roughly: the two colours mixed by share.
    static func blend(_ a: String, _ b: String, shareA: Double) -> String {
        func rgb(_ h: String) -> (Double, Double, Double)? {
            let s = h.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            guard s.count >= 6, let v = Int(s.prefix(6), radix: 16) else { return nil }
            return (Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255))
        }
        guard let ca = rgb(a), let cb = rgb(b) else { return "" }
        let t = max(0, min(1, shareA / 100))
        // Mixed in linear light, closer to how stacked layers look than sRGB.
        func lin(_ c: Double) -> Double { pow(c / 255, 2.2) }
        func back(_ c: Double) -> Int { Int((pow(c, 1 / 2.2) * 255).rounded()) }
        let r = back(lin(ca.0) * t + lin(cb.0) * (1 - t))
        let g = back(lin(ca.1) * t + lin(cb.1) * (1 - t))
        let bl = back(lin(ca.2) * t + lin(cb.2) * (1 - t))
        return String(format: "%02X%02X%02X", r, g, bl)
    }
}

// MARK: filament ids

/// OrcaSlicer's filament_id: "OF" + 6 base62 digits of
/// uuid5(namespace, "filament_product/<vendor>/<type>/<name>") — one id per
/// spool product, shared by all its printer variants (docs/HLSD/filament_id.md).
enum OrcaFilamentID {
    private static let namespace: [UInt8] = [0xc4, 0xd3, 0xff, 0x49, 0x4c, 0x32, 0x55, 0x34,
                                             0xa3, 0xe3, 0x00, 0x89, 0x41, 0x57, 0xab, 0x97]
    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")

    static func mint(vendor: String, type: String, name: String) -> String {
        var h = Insecure.SHA1()
        h.update(data: namespace)
        h.update(data: Data("filament_product/\(vendor)/\(type)/\(name)".utf8))
        var b = Array(h.finalize().prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        let m: UInt64 = 56_800_235_584          // 62^6
        var r: UInt64 = 0
        for x in b { r = (r * 256 + UInt64(x)) % m }
        var s = ""
        for _ in 0..<6 { s = String(alphabet[Int(r % 62)]) + s; r /= 62 }
        return "OF" + s
    }

    /// The ids the spool in a head may carry, from what the printer reports
    /// (maker, material, sub-type) — in the spellings the profiles use.
    static func candidates(vendor: String, type: String, subtype: String, vendorSpellings: [String]) -> Set<String> {
        var out = Set<String>()
        let t = type.trimmingCharacters(in: .whitespaces)
        let sub = subtype.trimmingCharacters(in: .whitespaces)
        var baseType = t.uppercased()
        while baseType.hasSuffix("+") { baseType.removeLast() }
        for v in Set([vendor] + vendorSpellings) where !v.isEmpty {
            for ty in Set([t, baseType]) where !ty.isEmpty {
                var names = ["\(v) \(t)", "\(v) \(baseType)"]
                if !sub.isEmpty { names += ["\(v) \(t) \(sub)", "\(v) \(baseType) \(sub)", "\(v) \(t)\(sub)"] }
                for n in names { out.insert(mint(vendor: v, type: ty, name: n)) }
            }
        }
        return out
    }

    /// "GEEETECH" ≈ "Geeetech" ≈ "Geeetec": letters and digits, lower case.
    static func normalisedVendor(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }
    static func sameVendor(_ a: String, _ b: String) -> Bool {
        let x = normalisedVendor(a), y = normalisedVendor(b)
        guard x.count >= 3, y.count >= 3, x != "none", y != "none" else { return false }
        return x.hasPrefix(y) || y.hasPrefix(x)
    }
}

// MARK: colour mixing per object (set in the plate's "Head" tool)

/// An object printed by its own head and a second one taking turns
/// (OrcaSlicer 2.5 "mixed filament"). `share` is the own head's part in
/// percent — at the bottom when it is a gradient, `shareTop` at the top.
nonisolated struct ObjectMix: Codable, Equatable, Hashable {
    var head: Int
    var share = 50.0
    var shareTop = 50.0
    var gradient = false
    var sublayer = false

    /// What the blend looks like, roughly: the two colours mixed in linear
    /// light (stacked thin layers read like that from a distance).
    static func blend(_ a: SIMD4<Float>, _ b: SIMD4<Float>, share: Double) -> SIMD4<Float> {
        let t = Float(max(0, min(1, share / 100)))
        func lin(_ c: Float) -> Float { pow(max(c, 0), 2.2) }
        func back(_ c: Float) -> Float { pow(max(c, 0), 1 / 2.2) }
        return SIMD4(back(lin(a.x) * t + lin(b.x) * (1 - t)),
                     back(lin(a.y) * t + lin(b.y) * (1 - t)),
                     back(lin(a.z) * t + lin(b.z) * (1 - t)), 1)
    }
    static func blend(_ a: UIColor, _ b: UIColor, share: Double) -> UIColor {
        func v(_ c: UIColor) -> SIMD4<Float> {
            var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, al: CGFloat = 0
            c.getRed(&r, green: &g, blue: &bl, alpha: &al)
            return SIMD4(Float(r), Float(g), Float(bl), 1)
        }
        let m = blend(v(a), v(b), share: share)
        return UIColor(red: CGFloat(m.x), green: CGFloat(m.y), blue: CGFloat(m.z), alpha: 1)
    }
}

/// A mixed colour for painting (U1, PaxxMaker-Connect 1.7): two heads taking
/// turns layer by layer in a fixed rhythm — "2:1" = two layers of the first
/// head, one of the second. It names heads, not colours: whatever spools are
/// loaded, the painted surface shows (and prints) their blend.
/// Painted faces carry state 5 + slot (Orca's / Snapmaker Orca's numbering
/// of mixed filaments after the four physical ones); at most 14 slots, the
/// limit of the painting format (states up to 18).
/// A colour gradient over an object's height: from one colour value at the
/// bottom to another at the top. A value is a head (1…4) or a mixed colour of
/// the plate (5 + slot). Printed as height steps, each its own blend of the
/// heads — so it works with OrcaSlicer and Snapmaker Orca alike.
nonisolated struct ColourRamp: Codable, Hashable {
    var from: Int
    var to: Int

    /// Shares per head (index 0…3) of a colour value.
    static func shares(_ v: Int, mixes: [PaintMix]) -> [Double] {
        var s = [0.0, 0.0, 0.0, 0.0]
        if (1...4).contains(v) { s[v - 1] = 1; return s }
        let k = v - PaintMix.firstState
        guard k >= 0, k < mixes.count, mixes[k].isValid else { return s }
        let m = mixes[k]
        for (h, r) in zip(m.heads, m.ratios) where (1...4).contains(h) { s[h - 1] += r }
        return s
    }

    /// The heads the ramp prints with.
    func heads(mixes: [PaintMix]) -> Set<Int> {
        let a = Self.shares(from, mixes: mixes), b = Self.shares(to, mixes: mixes)
        return Set((0..<4).filter { a[$0] > 0 || b[$0] > 0 }.map { $0 + 1 })
    }

    /// One step of the way (t 0…1): a head on its own (Int) or a blend as
    /// layers per head, at most `cycle` layers per round.
    enum Step: Hashable { case head(Int), mix(PaintMix) }
    func step(_ t: Double, mixes: [PaintMix], cycle: Int = 6) -> Step? {
        let a = Self.shares(from, mixes: mixes), b = Self.shares(to, mixes: mixes)
        let v = (0..<4).map { a[$0] * (1 - t) + b[$0] * t }
        let total = v.reduce(0, +)
        guard total > 0 else { return nil }
        // Largest remainder: `cycle` layers shared out by the shares.
        let exact = v.map { $0 / total * Double(cycle) }
        var parts = exact.map { Int($0.rounded(.down)) }
        var left = cycle - parts.reduce(0, +)
        for i in exact.indices.sorted(by: { exact[$0] - Double(parts[$0]) > exact[$1] - Double(parts[$1]) }) where left > 0 {
            parts[i] += 1; left -= 1
        }
        let used = (0..<4).filter { parts[$0] > 0 }
        if used.count == 1 { return .head(used[0] + 1) }
        // Smallest rhythm: 2:2 is 1:1.
        func gcd(_ x: Int, _ y: Int) -> Int { y == 0 ? x : gcd(y, x % y) }
        let g = used.map { parts[$0] }.reduce(0, gcd)
        return .mix(PaintMix(heads: used.map { $0 + 1 }, parts: used.map { parts[$0] / max(g, 1) }))
    }
}

nonisolated struct PaintMix: Codable, Hashable {
    var heads: [Int]        // 1-based, two heads
    var parts: [Int]        // layers per head in one rhythm, e.g. [2, 1]

    static let maxSlots = 14
    static let firstState = 5
    /// A slot whose mix was removed: free for the next one (later slots keep
    /// their numbers — painted faces name them).
    static let free = PaintMix(heads: [], parts: [])

    var isValid: Bool {
        heads.count == parts.count && heads.count >= 2 && Set(heads).count == heads.count
            && heads.allSatisfy { (1...4).contains($0) } && parts.allSatisfy { $0 > 0 }
    }

    /// Shares per head (0…1, same order as `heads`).
    var ratios: [Double] {
        let t = Double(max(parts.reduce(0, +), 1))
        return parts.map { Double($0) / t }
    }

    /// The layer rhythm as indexes into `heads`, spread evenly ("2:1" → 0 0 1).
    var pattern: [Int] {
        let n = parts.reduce(0, +)
        guard n > 0 else { return [] }
        var done = Array(repeating: 0, count: parts.count)
        var out: [Int] = []
        for step in 1...n {
            let i = parts.indices.max { a, b in
                Double(parts[a]) * Double(step) / Double(n) - Double(done[a]) <
                Double(parts[b]) * Double(step) / Double(n) - Double(done[b])
            }!
            done[i] += 1; out.append(i)
        }
        return out
    }

    /// "2:1"
    var ratioText: String { parts.map(String.init).joined(separator: ":") }

    /// How the stacked layers look from a little distance: the head colours
    /// averaged as light, by their share.
    func colour(_ headColours: [UIColor]) -> UIColor {
        var r = 0.0, g = 0.0, b = 0.0
        func lin(_ c: CGFloat) -> Double { pow(Double(max(c, 0)), 2.2) }
        for (h, w) in zip(heads, ratios) {
            var cr: CGFloat = 0.5, cg: CGFloat = 0.5, cb: CGFloat = 0.5, ca: CGFloat = 1
            (h >= 1 && h <= headColours.count ? headColours[h - 1] : .gray).getRed(&cr, green: &cg, blue: &cb, alpha: &ca)
            r += lin(cr) * w; g += lin(cg) * w; b += lin(cb) * w
        }
        func back(_ v: Double) -> CGFloat { CGFloat(pow(max(v, 0), 1 / 2.2)) }
        return UIColor(red: back(r), green: back(g), blue: back(b), alpha: 1)
    }
}
