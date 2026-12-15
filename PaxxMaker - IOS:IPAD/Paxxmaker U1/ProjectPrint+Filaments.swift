import SwiftUI

// ProjectPrintView — filament profiles and their colours: picking a profile, the colour it stands for (profile, Spoolman, the other slicer, a colour word), and matching a profile to what is loaded in a head.

extension ProjectPrintView {
    func set(_ i: Int, _ name: String) {
        guard chosen.indices.contains(i) else { return }
        chosen[i] = name
        manual[i] = true
        // The profile's colour comes along; when no colour is found for it,
        // the colour shown stays (the printer's, or one set here).
        if let c = profileColour(name) { colourOverride[i] = c }
        syncHead(of: i)
    }

    /// Colours that share a head print with its one spool: the profile, the
    /// colour and "picked by hand" of the row just changed go for all of them.
    func syncHead(of i: Int) {
        let h = head(i)
        guard h >= 0, chosen.indices.contains(i) else { return }
        for j in headOf.indices where j != i && headOf[j] == h && chosen.indices.contains(j) {
            chosen[j] = chosen[i]; manual[j] = manual[i]; colourOverride[j] = colourOverride[i]
        }
    }

    /// The colour a filament profile stands for (hex without #): saved in the
    /// profile; else the matching filament in Spoolman; else the profile of
    /// the same name in the other slicer; else a colour word in its name
    /// ("Esun - PETG Feuerrot" → red). Snapmaker Orca often saves none.
    func profileColour(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        func hex(_ s: String?) -> String? {
            let h = (s ?? "").replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces)
            guard h.count >= 6, h.prefix(6).allSatisfy(\.isHexDigit) else { return nil }
            return String(h.prefix(6)).uppercased()
        }
        let preset = presets.first { $0.name == name }
        if let c = hex(preset?.filament_colour) { return c }
        let words = Self.words(name)
        if let c = spoolmanColour(words: words, type: preset?.filament_type ?? "") { return c }
        if let c = hex(otherPresets.first(where: { Self.words($0.name) == words })?.filament_colour) { return c }
        return Self.colourWord(in: words)
    }

    /// A profile name as a set of lowercase words ("eSUN - PETG Feuerrot" →
    /// esun, petg, feuerrot), so names written a little differently match.
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" }).map(String.init).filter { $0 != "system" })
    }

    /// The Spoolman filament this profile stands for: its maker and its
    /// colour name both in the profile's name, the same material.
    func spoolmanColour(words: Set<String>, type: String) -> String? {
        var best: (score: Double, hex: String)? = nil
        for f in spoolmanFilaments {
            guard let raw = f.color_hex, raw.count >= 6 else { continue }
            let vendor = Self.words(f.vendor?.name ?? "")
            let material = Self.words(f.material ?? "")
            if !vendor.isEmpty, !vendor.isSubset(of: words) { continue }
            if !type.isEmpty, let m = f.material, !m.isEmpty, base(m) != base(type) { continue }
            // What tells this filament apart: its name without maker and
            // material — also inside a longer word ("Rot" in "Feuerrot",
            // "Aperol" in "Aperolorange").
            let own = Self.words(f.name ?? "").subtracting(vendor).subtracting(material).subtracting(Self.finishWords)
            guard !own.isEmpty else { continue }
            // Both name a colour: it has to be the same one ("Black" = "Schwarz").
            let mine = Self.colourWord(in: words), theirs = Self.colourWord(in: own)
            if let mine, let theirs, mine != theirs { continue }
            var hits = own.filter { w in w.count >= 3 && words.contains { $0 == w || $0.contains(w) } }
            if hits.isEmpty, mine != nil, mine == theirs, let w = own.first(where: { Self.colourWord(in: [$0]) == theirs }) { hits.insert(w) }
            guard !hits.isEmpty else { continue }
            let score = Double(hits.count) / Double(own.count) + Double(hits.count) * 0.01 + (vendor.isEmpty ? 0 : 0.001)
            if score > (best?.score ?? 0) { best = (score, String(raw.replacingOccurrences(of: "#", with: "").prefix(6)).uppercased()) }
        }
        return best?.hex
    }

    /// Words about the finish, not the colour — they tell nothing apart.
    static let finishWords: Set<String> = ["matte", "matt", "silk", "glossy", "glanz", "high", "speed", "hs", "plus", "pro", "basic", "hf"]

    /// A colour named in a profile name, also inside a compound word
    /// ("Feuerrot", "Mattweiß", "Aperolorange").
    static func colourWord(in words: Set<String>) -> String? {
        let table: [(String, String)] = [
            ("schwarz", "000000"), ("black", "000000"), ("weiß", "FFFFFF"), ("weiss", "FFFFFF"), ("white", "FFFFFF"),
            ("rot", "E00000"), ("red", "E00000"), ("orange", "FF7B00"), ("gelb", "FFD600"), ("yellow", "FFD600"),
            ("grün", "00A651"), ("gruen", "00A651"), ("green", "00A651"), ("blau", "0057D9"), ("blue", "0057D9"),
            ("lila", "7B2FBE"), ("violett", "7B2FBE"), ("purple", "7B2FBE"), ("pink", "FF5FA2"), ("rosa", "FF8FB8"),
            ("grau", "8A8A8A"), ("grey", "8A8A8A"), ("gray", "8A8A8A"), ("silber", "C0C0C0"), ("silver", "C0C0C0"),
            ("gold", "D4A017"), ("braun", "7B4A26"), ("brown", "7B4A26"), ("beige", "D9C6A5"), ("türkis", "1ABC9C"),
            ("turquoise", "1ABC9C"), ("cyan", "00B7EB"), ("magenta", "E0218A")]
        var best: (len: Int, hex: String)? = nil
        for w in words {
            for (name, hex) in table where w == name || (w.count > name.count && w.hasSuffix(name)) {
                if name.count > (best?.len ?? 0) { best = (name.count, hex) }
            }
        }
        return best?.hex
    }

    /// Spoolman's filaments and the other slicer's profiles, for the colours
    /// of profiles that have none.
    func loadColourSources() async {
        if let sm = SpoolmanConfig.service {
            spoolmanFilaments = (try? await sm.filaments()) ?? []
        }
        if let cfg = ConnectConfig.load(), let other = sources.first(where: { $0 != source }) {
            otherPresets = (try? await ConnectClient(config: cfg).profiles(app: other))?.filament ?? []
        } else {
            otherPresets = []
        }
    }

    /// The profile for what is loaded in a head: same material, then the same
    /// maker, sub-type, a profile made for this printer, the user's own.
    func match(head i: Int) -> String {
        guard let svc, svc.filamentSlots[safe: i]?.detected ?? false else { return "" }
        let material = base(svc.slotMaterials[safe: i] ?? "")
        guard !material.isEmpty, material != "none" else { return "" }
        let vendor = (svc.slotVendors[safe: i] ?? "").lowercased()
        let sub = (svc.slotSubtypes[safe: i] ?? "").lowercased()
        var best: (String, Int)? = nil
        for p in presets where fits(p) {
            guard base(p.filament_type ?? "") == material else { continue }
            let n = p.name.lowercased()
            var score = 10
            if !vendor.isEmpty, vendor != "generic", (p.filament_vendor ?? "").lowercased() == vendor || n.contains(vendor) { score += 5 }
            if !sub.isEmpty, n.contains(sub) { score += 3 }
            if n.contains("@u1") { score += 2 }
            if p.origin == "user" { score += 1 }
            // Several profiles of one maker and material: the one for this colour.
            score += colourScore(p, head: svc.slotColorHexes[safe: i] ?? "")
            if best == nil || score > best!.1 { best = (p.name, score) }
        }
        return best?.0 ?? ""
    }

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let h = hex.replacingOccurrences(of: "#", with: "")
        guard h.count >= 6, let v = UInt64(h.prefix(6), radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF))
    }

    /// Names a colour goes by in profile names ("Esun - PETG Schwarz").
    static let colourWords: [(hex: String, words: [String])] = [
        ("000000", ["schwarz", "black", "noir", "negro", "nero", "preto"]),
        ("FFFFFF", ["weiß", "weiss", "white", "blanc", "blanco", "bianco", "branco"]),
        ("808080", ["grau", "grey", "gray", "gris", "grigio", "cinza", "silber", "silver"]),
        ("E02020", ["rot", "red", "rouge", "rojo", "rosso", "vermelho"]),
        ("FF8000", ["orange", "naranja", "arancio", "laranja"]),
        ("FFD800", ["gelb", "yellow", "jaune", "amarillo", "giallo", "amarelo", "gold"]),
        ("20A040", ["grün", "gruen", "green", "vert", "verde"]),
        ("2060E0", ["blau", "blue", "bleu", "azul", "blu"]),
        ("8040C0", ["lila", "violett", "purple", "violet", "morado", "viola", "roxo"]),
        ("F070A0", ["pink", "rosa", "rose"]),
        ("7A4A20", ["braun", "brown", "marron", "marrón", "marrone", "marrom"]),
    ]

    /// +3 when the profile's own colour is close to the head's, +2 when its
    /// name says the head's colour.
    func colourScore(_ p: SlicerProfiles.Preset, head: String) -> Int {
        guard let c = Self.rgb(head) else { return 0 }
        func dist(_ o: (Double, Double, Double)) -> Double {
            ((c.0 - o.0) * (c.0 - o.0) + (c.1 - o.1) * (c.1 - o.1) + (c.2 - o.2) * (c.2 - o.2)).squareRoot()
        }
        if let own = Self.rgb(p.filament_colour ?? ""), dist(own) < 70 { return 3 }
        guard let nearest = Self.colourWords.min(by: { dist(Self.rgb($0.hex)!) < dist(Self.rgb($1.hex)!) }) else { return 0 }
        let n = p.name.lowercased()
        return nearest.words.contains(where: { n.contains($0) }) ? 2 : 0
    }
}
