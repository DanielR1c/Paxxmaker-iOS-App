import SwiftUI

// ProjectPrintView — colour mixing ("Full Spectrum" in Snapmaker Orca).
//
// A mixed colour is not mixed in a nozzle: the four heads print in turn,
// layer by layer (e.g. "112" = two layers of filament 1, one of filament 2),
// and from a little distance the eye blends them. The G-code only knows the
// four heads (T0…T3). So what comes out depends on the spools loaded: the
// recipes stay, the ingredients may differ. The app therefore
//   • puts each project colour on the head with the closest spool (automatic,
//     nothing to set by hand — the recipes keep working wherever a colour sits),
//   • shows every mixed colour as "project → printed with your spools",
//   • refuses to slice when a head the project needs is empty or holds another
//     material (alternating PLA and PETG layers do not hold together).

/// One mixed colour: which physical filaments (0-based) it alternates and in
/// what share.
struct MixRecipe: Identifiable {
    let id: Int                       // the virtual filament number (5, 6, … on the U1)
    let parts: [(filament: Int, share: Double)]
}

nonisolated enum MixParse {
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let h = hex.replacingOccurrences(of: "#", with: "")
        guard h.count >= 6, let v = UInt64(h.prefix(6), radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF))
    }

    /// Snapmaker Orca's `mixed_filament_definitions`: rows split by ";",
    /// fields by ",": a, b, enabled, custom, mix % (share of b), a legacy
    /// flag, then tagged fields (g… gradient ids, w… weights, d1 deleted,
    /// u…, cm…, r…) and, last, the layer pattern ("112": 1 = a, 2 = b,
    /// 3…9 = that filament, [12] = filament 12; groups split by ",").
    /// The pattern wins over the gradient, the gradient over the ratio.
    static func recipes(_ defs: String, physical n: Int) -> [MixRecipe] {
        var out: [MixRecipe] = []
        for row in defs.split(separator: ";") {
            let f = row.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard f.count >= 4, let a = Int(f[0]), let b = Int(f[1]) else { continue }
            let legacy = f.count == 4
            let enabled = f[2] == "1"
            let mix = Double(legacy ? f[3] : f[4]) ?? 50
            var deleted = false
            var gradient: [Int] = []
            var weights: [Double] = []
            var pattern: [Int] = []
            if !legacy {
                for t in f.dropFirst(6) where !t.isEmpty {
                    let first = t.first!
                    if first == "g" {
                        let body = t.dropFirst()
                        gradient = body.contains("/") ? body.split(separator: "/").compactMap { Int($0) }
                                                      : body.compactMap { $0.wholeNumberValue }
                    } else if first == "w" {
                        weights = t.dropFirst().split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
                    } else if t == "d1" {
                        deleted = true
                    } else if first.isNumber || first == "[" {
                        // A layer pattern group.
                        var i = t.startIndex
                        while i < t.endIndex {
                            let c = t[i]
                            if c == "[", let close = t[i...].firstIndex(of: "]") {
                                if let id = Int(t[t.index(after: i)..<close]) { pattern.append(id) }
                                i = t.index(after: close); continue
                            }
                            if let d = c.wholeNumberValue, d > 0 { pattern.append(d == 1 ? a : d == 2 ? b : d) }
                            i = t.index(after: i)
                        }
                    }
                }
            }
            guard enabled, !deleted, a > 0, b > 0, a != b, a <= n, b <= n else { continue }
            var share: [Int: Double] = [:]
            if !pattern.isEmpty {
                for id in pattern { share[id, default: 0] += 1 }
            } else if !gradient.isEmpty {
                for (k, id) in gradient.enumerated() { share[id, default: 0] += weights.count == gradient.count ? weights[k] : 1 }
            } else {
                share[a] = 100 - mix; share[b] = mix
            }
            let total = share.values.reduce(0, +)
            let parts = share.filter { $0.key >= 1 && $0.key <= n && $0.value > 0 }
                .sorted { $0.key < $1.key }
                .map { (filament: $0.key - 1, share: $0.value / max(total, 0.0001)) }
            guard !parts.isEmpty else { continue }
            out.append(MixRecipe(id: n + 1 + out.count, parts: parts))
        }
        return out
    }

    /// How alternating layers look from a little distance: the colours
    /// averaged as light (linear RGB), by their share.
    static func blend(_ items: [(hex: String, share: Double)]) -> String {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func srgb(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        var r = 0.0, g = 0.0, b = 0.0, w = 0.0
        for it in items {
            guard let c = MixParse.rgb(it.hex) else { continue }
            r += lin(c.0 / 255) * it.share; g += lin(c.1 / 255) * it.share; b += lin(c.2 / 255) * it.share; w += it.share
        }
        guard w > 0 else { return "888888" }
        func byte(_ v: Double) -> Int { Int((min(max(srgb(v / w), 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// Visible difference between two colours (CIE76 ΔE).
    static func distance(_ x: String, _ y: String) -> Double {
        func lab(_ hex: String) -> (Double, Double, Double)? {
            guard let c = MixParse.rgb(hex) else { return nil }
            func lin(_ v: Double) -> Double { let t = v / 255; return t <= 0.04045 ? t / 12.92 : pow((t + 0.055) / 1.055, 2.4) }
            let r = lin(c.0), g = lin(c.1), b = lin(c.2)
            let X = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
            let Y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let Z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
            func f(_ t: Double) -> Double { t > 0.008856 ? pow(t, 1.0 / 3) : 7.787 * t + 16.0 / 116 }
            return (116 * f(Y) - 16, 500 * (f(X) - f(Y)), 200 * (f(Y) - f(Z)))
        }
        guard let p = lab(x), let q = lab(y) else { return 0 }
        return ((p.0 - q.0) * (p.0 - q.0) + (p.1 - q.1) * (p.1 - q.1) + (p.2 - q.2) * (p.2 - q.2)).squareRoot()
    }
}

extension ProjectPrintView {
    /// The project's mixed colours (empty when it mixes none).
    var mixes: [MixRecipe] {
        guard info?.mixing == true, let defs = info?.mixed_definitions, !defs.isEmpty else { return [] }
        return MixParse.recipes(defs, physical: slots)
    }

    /// A mixed colour as the project made it, or as it comes out with the
    /// spools in the heads the app chose.
    func mixHex(_ m: MixRecipe, printed: Bool) -> String {
        MixParse.blend(m.parts.map { p in
            (printed ? colour(p.filament) : (info?.filaments[safe: p.filament]?.colour ?? "888888").replacingOccurrences(of: "#", with: ""), p.share)
        })
    }

    /// Mixed colours that come out visibly different from the project's.
    var changedMixes: [MixRecipe] {
        mixes.filter { MixParse.distance(mixHex($0, printed: false), mixHex($0, printed: true)) > 10 }
    }

    /// The filaments a mixing project needs on its heads: every one a mixed
    /// colour uses, and those printed directly.
    var mixingFilaments: [Int] {
        Array(Set(mixes.flatMap { $0.parts.map(\.filament) } + shown)).sorted()
    }

    /// Why a mixing project cannot be sliced as the printer is loaded now —
    /// nothing to set, only something to load.
    var mixingBlock: String? {
        guard info?.mixing == true, svc != nil else { return nil }
        for i in mixingFilaments {
            let h = head(i)
            guard svc?.filamentSlots[safe: h]?.detected ?? false else {
                return lz(en: "Head \(h + 1) is empty. This project mixes its colours from the heads — load a spool there.",
                          de: "Kopf \(h + 1) ist leer. Dieses Projekt mischt seine Farben aus den Köpfen — lege dort eine Spule ein.",
                          fr: "La tête \(h + 1) est vide. Ce projet mélange ses couleurs avec les têtes — charge une bobine.",
                          es: "El cabezal \(h + 1) está vacío. Este proyecto mezcla sus colores con los cabezales: carga una bobina ahí.",
                          pt: "A cabeça \(h + 1) está vazia. Este projeto mistura as cores com as cabeças — coloque um carretel nela.",
                          it: "La testa \(h + 1) è vuota. Questo progetto mescola i colori con le teste — carica una bobina.",
                          zh: "喷头 \(h + 1) 为空。此项目用各喷头混色——请在该喷头装入料卷。", tr: "Kafa \(h + 1) boş. Bu proje renklerini kafalardan karıştırıyor — oraya bir makara yükle.", ru: "Головка \(h + 1) пуста. Этот проект смешивает цвета из головок — установите туда катушку.", pl: "Głowica \(h + 1) jest pusta. Ten projekt miesza kolory z głowic — załaduj tam szpulę.")
            }
            let want = info?.filaments[safe: i]?.type ?? ""
            let have = loadedMaterial(h)
            if !want.isEmpty, !have.isEmpty, base(want) != base(have) {
                return lz(en: "Head \(h + 1) holds \(have), the project mixes \(want). Mixed colours need the same material in every head — load \(want) there.",
                          de: "In Kopf \(h + 1) steckt \(have), das Projekt mischt \(want). Für Mischfarben braucht jeder Kopf dasselbe Material — lege dort \(want) ein.",
                          fr: "La tête \(h + 1) contient du \(have), le projet mélange du \(want). Les couleurs mélangées demandent le même matériau partout — charge du \(want).",
                          es: "El cabezal \(h + 1) tiene \(have) y el proyecto mezcla \(want). Los colores mezclados necesitan el mismo material en cada cabezal: carga \(want).",
                          pt: "A cabeça \(h + 1) tem \(have), o projeto mistura \(want). Cores misturadas precisam do mesmo material em todas as cabeças — coloque \(want).",
                          it: "La testa \(h + 1) contiene \(have), il progetto mescola \(want). I colori misti richiedono lo stesso materiale in ogni testa — carica \(want).",
                          zh: "喷头 \(h + 1) 装的是 \(have)，项目混合的是 \(want)。混色要求所有喷头材料相同——请装入 \(want)。", tr: "Kafa \(h + 1) içinde \(have) var, proje \(want) karıştırıyor. Karışık renkler her kafada aynı malzemeyi gerektirir — oraya \(want) yükle.", ru: "В головке \(h + 1) — \(have), а проект смешивает \(want). Для смешанных цветов во всех головках нужен одинаковый материал — заправьте туда \(want).", pl: "W głowicy \(h + 1) jest \(have), a projekt miesza \(want). Mieszane kolory wymagają tego samego materiału w każdej głowicy — załaduj tam \(want).")
            }
        }
        return nil
    }

    /// The mixed colours: what the project shows → what your spools make.
    @ViewBuilder var mixSection: some View {
        let all = mixes
        if !all.isEmpty {
            let changed = Set(changedMixes.map(\.id))
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: changed.isEmpty ? 34 : 74), spacing: 10)], spacing: 10) {
                    ForEach(all) { m in
                        if changed.contains(m.id) {
                            HStack(spacing: 4) {
                                ColorDot(hex: mixHex(m, printed: false), size: 22)
                                Image(systemName: "arrow.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                                ColorDot(hex: mixHex(m, printed: true), size: 22)
                            }
                        } else {
                            ColorDot(hex: mixHex(m, printed: true), size: 26)
                        }
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(lz(en: "\(all.count) mixed colours", de: "\(all.count) Mischfarben", fr: "\(all.count) couleurs mélangées", es: "\(all.count) colores mezclados", pt: "\(all.count) cores misturadas", it: "\(all.count) colori misti", zh: "\(all.count) 种混合色", tr: "\(all.count) karışık renk", ru: "\(all.count) смешанных цветов", pl: "\(all.count) mieszanych kolorów"))
            } header: {
                Text(lz(en: "Mixed colours", de: "Mischfarben", fr: "Couleurs mélangées", es: "Colores mezclados", pt: "Cores misturadas", it: "Colori misti", zh: "混合色", tr: "Karışık renkler", ru: "Смешанные цвета", pl: "Mieszane kolory"))
            } footer: {
                if changed.isEmpty {
                    Label(lz(en: "Your spools make the mixed colours of the project.",
                             de: "Deine Spulen ergeben die Mischfarben des Projekts.",
                             fr: "Tes bobines donnent les couleurs mélangées du projet.",
                             es: "Tus bobinas dan los colores mezclados del proyecto.",
                             pt: "Seus carretéis formam as cores misturadas do projeto.",
                             it: "Le tue bobine danno i colori misti del progetto.",
                             zh: "你的料卷可混出项目的混合色。", tr: "Makaraların projenin karışık renklerini oluşturuyor.", ru: "Ваши катушки дают смешанные цвета проекта.", pl: "Twoje szpule dają mieszane kolory projektu."), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text(lz(en: "With the spools loaded, \(changed.count) of \(all.count) mixed colours come out differently (left: project, right: print). For the project's look, load the project's colours.",
                            de: "Mit den eingelegten Spulen werden \(changed.count) von \(all.count) Mischfarben anders (links Projekt, rechts Druck). Für das Ergebnis aus dem Projekt die Farben aus dem Projekt einlegen.",
                            fr: "Avec les bobines chargées, \(changed.count) couleurs mélangées sur \(all.count) sortent différemment (gauche : projet, droite : impression). Pour le rendu du projet, charge ses couleurs.",
                            es: "Con las bobinas cargadas, \(changed.count) de \(all.count) colores mezclados salen distintos (izquierda: proyecto, derecha: impresión). Para el aspecto del proyecto, carga sus colores.",
                            pt: "Com os carretéis carregados, \(changed.count) de \(all.count) cores misturadas saem diferentes (esquerda: projeto, direita: impressão). Para o visual do projeto, coloque as cores dele.",
                            it: "Con le bobine caricate, \(changed.count) colori misti su \(all.count) escono diversi (sinistra: progetto, destra: stampa). Per l'aspetto del progetto, carica i suoi colori.",
                            zh: "使用当前料卷，\(all.count) 种混合色中有 \(changed.count) 种会不同（左：项目，右：打印）。要得到项目效果，请装入项目的颜色。", tr: "Yüklü makaralarla \(all.count) karışık rengin \(changed.count) tanesi farklı çıkıyor (sol: proje, sağ: baskı). Projenin görünümü için projenin renklerini yükle.", ru: "С установленными катушками \(changed.count) из \(all.count) смешанных цветов получаются иначе (слева — проект, справа — печать). Чтобы было как в проекте, заправьте цвета проекта.", pl: "Przy załadowanych szpulach \(changed.count) z \(all.count) mieszanych kolorów wychodzi inaczej (po lewej projekt, po prawej druk). Aby uzyskać wygląd projektu, załaduj kolory projektu."))
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}
