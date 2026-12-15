import SwiftUI

// "Mix a colour" for the paint tool (U1): either name the colour you want and
// the app finds the closest blend of the spools loaded, or put a blend
// together yourself. A blend is the heads printing in turn, layer by layer —
// so it names heads, never a colour the printer does not have.

/// One head as the mixer sees it.
struct MixerHead: Identifiable {
    let head: Int              // 1…4
    let colour: UIColor
    let material: String       // "PLA", "" = unknown
    let label: String          // "eSUN PLA"
    var id: Int { head }
}

/// What a paint choice is: a head of its own, or a blend.
enum PaintChoice: Equatable {
    case head(Int)
    case mix(PaintMix)
}

extension PaintMix {
    /// Heads ascending, layer counts without a common factor — two ways of
    /// writing the same blend become one.
    var canonical: PaintMix {
        let order = heads.indices.sorted { heads[$0] < heads[$1] }
        var p = order.map { parts[$0] }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = p.reduce(0) { gcd($0, $1) }
        if g > 1 { p = p.map { $0 / g } }
        return PaintMix(heads: order.map { heads[$0] }, parts: p)
    }

    /// "2 layers head 1, 1 layer head 3 — over and over"
    @MainActor func recipeText(_ name: (Int) -> String) -> String {
        let each = zip(heads, parts).map { h, n in
            n == 1 ? lz(en: "1 layer \(name(h))", de: "1 Schicht \(name(h))", fr: "1 couche \(name(h))", es: "1 capa \(name(h))", pt: "1 camada \(name(h))", it: "1 strato \(name(h))", zh: "\(name(h)) 1 层", tr: "1 katman \(name(h))", ru: "1 слой \(name(h))", pl: "1 warstwa \(name(h))")
                   : lz(en: "\(n) layers \(name(h))", de: "\(n) Schichten \(name(h))", fr: "\(n) couches \(name(h))", es: "\(n) capas \(name(h))", pt: "\(n) camadas \(name(h))", it: "\(n) strati \(name(h))", zh: "\(name(h)) \(n) 层", tr: "\(n) katman \(name(h))", ru: "\(n) слоёв \(name(h))", pl: "\(n) warstw \(name(h))")
        }
        return each.joined(separator: ", ") + lz(en: " — over and over", de: " — immer im Wechsel", fr: " — en alternance", es: " — alternando", pt: " — alternando", it: " — a turno", zh: "——循环交替", tr: " — tekrar tekrar", ru: " — снова и снова", pl: " — w kółko")
    }
}

enum MixSearch {
    static func hex(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// Head colours by head number (1…4) for PaintMix.colour.
    static func colours(_ heads: [MixerHead]) -> [UIColor] {
        (1...4).map { h in heads.first { $0.head == h }?.colour ?? .gray }
    }

    static func base(_ m: String) -> String {
        m.uppercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
    }

    /// Heads that may print in turn: the same material (or unknown).
    static func compatible(_ hs: [MixerHead]) -> Bool {
        Set(hs.map { base($0.material) }.filter { !$0.isEmpty }).count <= 1
    }

    /// The closest the loaded spools come to `target`: a head itself, two
    /// heads at up to 4:1, or three at up to 3:3:3 — same material only.
    /// Small extra cost for more layers and heads: of two near-equal
    /// results the simpler one wins.
    static func best(for target: UIColor, heads: [MixerHead]) -> (choice: PaintChoice, colour: UIColor, distance: Double)? {
        guard !heads.isEmpty else { return nil }
        let want = hex(target)
        let cols = colours(heads)
        var best: (PaintChoice, UIColor, Double, Double)? = nil
        func consider(_ c: PaintChoice, _ colour: UIColor, extra: Double) {
            let d = MixParse.distance(want, hex(colour))
            if best == nil || d + extra < best!.3 { best = (c, colour, d, d + extra) }
        }
        for h in heads { consider(.head(h.head), h.colour, extra: 0) }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        for i in heads.indices { for j in heads.indices where j > i {
            let pair = [heads[i], heads[j]]
            guard compatible(pair) else { continue }
            for a in 1...4 { for b in 1...4 where gcd(a, b) == 1 {
                let m = PaintMix(heads: [pair[0].head, pair[1].head], parts: [a, b])
                consider(.mix(m), m.colour(cols), extra: 1 + 0.15 * Double(a + b))
            } }
        } }
        if heads.count >= 3 {
            for i in heads.indices { for j in heads.indices where j > i { for k in heads.indices where k > j {
                let three = [heads[i], heads[j], heads[k]]
                guard compatible(three) else { continue }
                for a in 1...3 { for b in 1...3 { for c in 1...3 where gcd(gcd(a, b), c) == 1 {
                    let m = PaintMix(heads: three.map(\.head), parts: [a, b, c])
                    consider(.mix(m), m.colour(cols), extra: 2.5 + 0.15 * Double(a + b + c))
                } } }
            } } }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }
}

/// The sheet behind "Mix a colour…".
struct PaintMixerSheet: View {
    let heads: [MixerHead]
    let headName: (Int) -> String
    /// Called with the choice; the sheet closes itself.
    let onChoose: (PaintChoice) -> Void
    /// The button's words ("Paint with this colour" by default).
    var actionTitle: String? = nil
    /// false: only a real mix can be taken (the Mix tool adds to the palette —
    /// a head on its own is already there).
    var allowHead = true

    @Environment(\.dismiss) private var dismiss
    @AppStorage("app_language") private var appLanguage: String = "en"
    @AppStorage("paint_mixer_mode") private var ownMode = false
    @State private var target = Color(red: 0.55, green: 0.35, blue: 0.75)
    @State private var showWishPicker = false
    @State private var picked: [Int] = []          // heads, in tap order
    @State private var parts: [Int: Int] = [:]     // head → layers

    private var cols: [UIColor] { MixSearch.colours(heads) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $ownMode) {
                        Text(lz(en: "Colour I want", de: "Wunschfarbe", fr: "Couleur voulue", es: "Color deseado", pt: "Cor desejada", it: "Colore desiderato", zh: "目标颜色", tr: "İstediğim renk", ru: "Нужный цвет", pl: "Kolor, który chcę")).tag(false)
                        Text(lz(en: "Mix it myself", de: "Selbst mischen", fr: "Mélanger moi-même", es: "Mezclar yo", pt: "Misturar eu mesmo", it: "Mescolo io", zh: "自己混合", tr: "Kendim karıştırayım", ru: "Смешать самому", pl: "Zmieszam sam")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if ownMode { ownSection } else { wishSection }
            }
            .navigationTitle(lz(en: "Mix a colour", de: "Farbe mischen", fr: "Mélanger une couleur", es: "Mezclar un color", pt: "Misturar uma cor", it: "Mescola un colore", zh: "混合颜色", tr: "Renk karıştır", ru: "Смешать цвет", pl: "Zmieszaj kolor"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj")) { dismiss() }
                }
            }
            .sheet(isPresented: $showWishPicker) {
                SystemColorPicker(colour: $target)
                    .presentationDetents([.medium, .large])
            }
            .onAppear {
                if picked.isEmpty, let first = heads.first {
                    picked = [first.head]
                    if let second = heads.first(where: { $0.head != first.head && MixSearch.compatible([first, $0]) }) { picked.append(second.head) }
                    for h in picked { parts[h] = 1 }
                }
            }
        }
    }

    // MARK: colour I want

    @ViewBuilder private var wishSection: some View {
        let result = MixSearch.best(for: UIColor(target), heads: heads)
        Section {
            if let r = result {
                HStack(spacing: 14) {
                    // The wanted colour itself is the button for choosing it.
                    Button { showWishPicker = true } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(target)
                                .frame(width: 60, height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "eyedropper.halffull")
                                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                        .padding(5).background(Circle().fill(Color.black.opacity(0.45)))
                                        .padding(4)
                                }
                            Text(lz(en: "Wanted – tap", de: "Wunsch – antippen", fr: "Voulu – toucher", es: "Deseado – tocar", pt: "Desejado – tocar", it: "Voluto – tocca", zh: "目标 – 点按", tr: "İstenen – dokun", ru: "Нужный – нажмите", pl: "Docelowy – stuknij"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lz(en: "Choose the colour you want", de: "Wunschfarbe wählen", fr: "Choisir la couleur voulue", es: "Elegir el color deseado", pt: "Escolher a cor desejada", it: "Scegli il colore desiderato", zh: "选择目标颜色", tr: "İstediğin rengi seç", ru: "Выберите нужный цвет", pl: "Wybierz kolor, który chcesz"))
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    swatch(r.colour, lz(en: "Printed", de: "Druck", fr: "Imprimé", es: "Impreso", pt: "Impresso", it: "Stampato", zh: "打印", tr: "Basılan", ru: "Печать", pl: "Drukowany"))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                Label(quality(r.distance).text, systemImage: quality(r.distance).icon)
                    .foregroundStyle(quality(r.distance).colour)
                Text(describe(r.choice)).font(.subheadline).foregroundStyle(.secondary)
                paintButton(r.choice)
            }
        } footer: {
            Text(lz(en: "Only the spools loaded now — mixed from heads with the same material.",
                    de: "Nur mit den jetzt eingelegten Spulen — gemischt werden nur Köpfe mit demselben Material.",
                    fr: "Seulement avec les bobines chargées — mélange uniquement entre têtes du même matériau.",
                    es: "Solo con las bobinas cargadas ahora: se mezclan solo cabezales del mismo material.",
                    pt: "Só com os carretéis carregados agora — misturam-se apenas cabeças do mesmo material.",
                    it: "Solo con le bobine caricate ora — si mescolano solo teste dello stesso materiale.",
                    zh: "仅使用当前装载的料卷——只混合材料相同的喷头。", tr: "Yalnızca şu an yüklü makaralar — aynı malzemeli kafalardan karıştırılır.", ru: "Только установленные сейчас катушки — смешиваются из головок с одинаковым материалом.", pl: "Tylko obecnie załadowane szpule — mieszane z głowic z tym samym materiałem."))
        }
    }

    private func quality(_ d: Double) -> (text: String, icon: String, colour: Color) {
        if d < 6 { return (lz(en: "Very close", de: "Sehr nah dran", fr: "Très proche", es: "Muy cercano", pt: "Muito próximo", it: "Molto vicino", zh: "非常接近", tr: "Çok yakın", ru: "Очень близко", pl: "Bardzo blisko"), "checkmark.circle.fill", .green) }
        if d < 14 { return (lz(en: "Close", de: "Nah dran", fr: "Proche", es: "Cercano", pt: "Próximo", it: "Vicino", zh: "接近", tr: "Kapat", ru: "Закрыть", pl: "Zamknij"), "checkmark.circle", .green) }
        return (lz(en: "Not reachable with these spools — this is the closest blend",
                   de: "Mit diesen Spulen nicht erreichbar — das ist die nächste Mischung",
                   fr: "Inaccessible avec ces bobines — voici le mélange le plus proche",
                   es: "No alcanzable con estas bobinas: esta es la mezcla más cercana",
                   pt: "Inalcançável com estes carretéis — esta é a mistura mais próxima",
                   it: "Non raggiungibile con queste bobine — questa è la miscela più vicina",
                   zh: "当前料卷无法达到——这是最接近的混合", tr: "Bu makaralarla ulaşılamaz — en yakın karışım bu", ru: "С этими катушками недостижимо — это самая близкая смесь", pl: "Nieosiągalny z tymi szpulami — to najbliższa mieszanka"), "exclamationmark.triangle.fill", .orange)
    }

    private func describe(_ c: PaintChoice) -> String {
        switch c {
        case .head(let h):
            return lz(en: "\(headName(h)) on its own — no mixing needed.", de: "\(headName(h)) allein — ohne Mischen.", fr: "\(headName(h)) seule — sans mélange.", es: "\(headName(h)) solo, sin mezclar.", pt: "\(headName(h)) sozinha — sem mistura.", it: "\(headName(h)) da sola — senza miscela.", zh: "仅用\(headName(h))——无需混合。", tr: "Tek başına \(headName(h)) — karıştırma gerekmez.", ru: "\(headName(h)) сам по себе — смешивание не нужно.", pl: "\(headName(h)) samodzielnie — mieszanie niepotrzebne.")
        case .mix(let m):
            return m.recipeText(headName)
        }
    }

    // MARK: mix it myself

    @ViewBuilder private var ownSection: some View {
        let chosen = heads.filter { picked.contains($0.head) }
        let mix = PaintMix(heads: chosen.map(\.head), parts: chosen.map { parts[$0.head] ?? 1 })
        Section {
            ForEach(heads) { h in
                let on = picked.contains(h.head)
                let fits = on || (picked.count < 3 && MixSearch.compatible(heads.filter { picked.contains($0.head) } + [h]))
                HStack(spacing: 10) {
                    Button {
                        if on { picked.removeAll { $0 == h.head } } else if fits { picked.append(h.head); parts[h.head] = parts[h.head] ?? 1 }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Color.accentColor : .secondary)
                            Circle().fill(Color(h.colour)).frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                            VStack(alignment: .leading, spacing: 0) {
                                Text(headName(h.head))
                                Text(h.label).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!fits)
                    .opacity(fits ? 1 : 0.4)
                    Spacer()
                    if on {
                        Stepper(value: Binding(get: { parts[h.head] ?? 1 }, set: { parts[h.head] = $0 }), in: 1...4) {
                            Text(lz(en: "\(parts[h.head] ?? 1)×", de: "\(parts[h.head] ?? 1)×", fr: "\(parts[h.head] ?? 1)×", es: "\(parts[h.head] ?? 1)×", pt: "\(parts[h.head] ?? 1)×", it: "\(parts[h.head] ?? 1)×", zh: "\(parts[h.head] ?? 1)×", tr: "\(parts[h.head] ?? 1)×", ru: "\(parts[h.head] ?? 1)×", pl: "\(parts[h.head] ?? 1)×"))
                                .monospacedDigit()
                        }
                        .fixedSize()
                    }
                }
            }
        } header: {
            Text(lz(en: "Heads and layers", de: "Köpfe und Schichten", fr: "Têtes et couches", es: "Cabezales y capas", pt: "Cabeças e camadas", it: "Teste e strati", zh: "喷头与层数", tr: "Kafalar ve katmanlar", ru: "Головки и слои", pl: "Głowice i warstwy"))
        } footer: {
            Text(lz(en: "Two or three heads with the same material; the number is how many layers each prints in one round.",
                    de: "Zwei oder drei Köpfe mit demselben Material; die Zahl sagt, wie viele Schichten jeder pro Runde druckt.",
                    fr: "Deux ou trois têtes du même matériau ; le nombre indique combien de couches chacune imprime par tour.",
                    es: "Dos o tres cabezales del mismo material; el número indica cuántas capas imprime cada uno por ronda.",
                    pt: "Duas ou três cabeças do mesmo material; o número diz quantas camadas cada uma imprime por rodada.",
                    it: "Due o tre teste dello stesso materiale; il numero indica quanti strati stampa ciascuna per giro.",
                    zh: "选两个或三个材料相同的喷头；数字表示每轮各打印几层。", tr: "Aynı malzemeli iki veya üç kafa; sayı, her birinin bir turda kaç katman bastığıdır.", ru: "Две или три головки с одинаковым материалом; число — сколько слоёв печатает каждая за один цикл.", pl: "Dwie lub trzy głowice z tym samym materiałem; liczba to ile warstw każda drukuje w jednej rundzie."))
        }
        if mix.isValid {
            Section {
                HStack {
                    Spacer()
                    swatch(mix.colour(cols), lz(en: "Printed", de: "Druck", fr: "Imprimé", es: "Impreso", pt: "Impresso", it: "Stampato", zh: "打印", tr: "Basılan", ru: "Печать", pl: "Drukowany"), size: 72)
                    Spacer()
                }
                .padding(.vertical, 4)
                Text(mix.canonical.recipeText(headName)).font(.subheadline).foregroundStyle(.secondary)
                paintButton(.mix(mix.canonical))
            }
        }
    }

    // MARK: parts

    private func swatch(_ c: UIColor, _ title: String, size: CGFloat = 60) -> some View {
        VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(c))
                .frame(width: size, height: size)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func paintButton(_ c: PaintChoice) -> some View {
        var isHead = false
        if case .head = c { isHead = true }
        let blocked = isHead && !allowHead
        return Button {
            onChoose(c)
            dismiss()
        } label: {
            Label(actionTitle ?? lz(en: "Paint with this colour", de: "Mit dieser Farbe malen", fr: "Peindre avec cette couleur", es: "Pintar con este color", pt: "Pintar com esta cor", it: "Dipingi con questo colore", zh: "用此颜色绘制", tr: "Bu renkle boya", ru: "Раскрасить этим цветом", pl: "Maluj tym kolorem"),
                  systemImage: actionTitle == nil ? "paintbrush.pointed.fill" : "plus.circle.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(blocked)
    }
}


/// The system colour picker (grid, spectrum, sliders, eyedropper) as a sheet —
/// opened from the "wanted" swatch instead of a small well.
struct SystemColorPicker: UIViewControllerRepresentable {
    @Binding var colour: Color

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let vc = UIColorPickerViewController()
        vc.supportsAlpha = false
        vc.selectedColor = UIColor(colour)
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIColorPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        let parent: SystemColorPicker
        init(_ p: SystemColorPicker) { parent = p }
        func colorPickerViewController(_ vc: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
            parent.colour = Color(color)
        }
    }
}
