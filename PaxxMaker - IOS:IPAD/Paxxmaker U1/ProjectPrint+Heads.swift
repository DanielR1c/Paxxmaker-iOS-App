import SwiftUI

// ProjectPrintView — which head prints which colour: the rows, the head chips, dragging a head onto a colour, the list of heads, and "assign by colour".

extension ProjectPrintView {
    // MARK: heads

    var spring: Animation { .spring(response: 0.5, dampingFraction: 0.78) }

    /// "Assign by colour" and, once changed, back to the project's order.
    var assignBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { assignByColour() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                    Text(shown.count == 1
                         ? lz(en: "Head with the closest colour", de: "Kopf mit passender Farbe wählen", fr: "Tête de la couleur la plus proche", es: "Cabezal con el color más parecido", pt: "Cabeça com a cor mais próxima", it: "Testa con il colore più vicino", zh: "选择颜色最接近的喷头", tr: "En yakın renkli kafa", ru: "Головка с ближайшим цветом", pl: "Głowica z najbliższym kolorem")
                         : lz(en: "Assign heads by colour", de: "Köpfe nach Farbe zuordnen", fr: "Associer les têtes par couleur", es: "Asignar cabezales por color", pt: "Atribuir cabeças por cor", it: "Assegna le teste per colore", zh: "按颜色分配喷头", tr: "Kafaları renge göre ata", ru: "Назначить головки по цвету", pl: "Przypisz głowice według koloru"))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            // Note and link swap at once — cross-faded they lay on top of each other.
            Group {
            if let note = assignNote {
                Label(note, systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !wide, headOf != Array(0..<slots) {
                Button { applyMap(Array(0..<slots)) } label: {
                    Label(lz(en: "Back to the project's order", de: "Zurück zur Reihenfolge im Projekt", fr: "Revenir à l'ordre du projet", es: "Volver al orden del proyecto", pt: "Voltar à ordem do projeto", it: "Torna all'ordine del progetto", zh: "恢复项目顺序", tr: "Projenin sırasına geri dön", ru: "Вернуть порядок проекта", pl: "Wróć do kolejności projektu"), systemImage: "arrow.uturn.backward")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            }
            .transaction { $0.animation = nil }
        }
        .padding(.vertical, 2)
    }

    /// One filament of the project: its colour → the head that prints it.
    @ViewBuilder func filamentRow(_ i: Int) -> some View {
        let wanted = info?.filaments[safe: i]
        let h = head(i)
        let isManual = manual[safe: i] ?? false
        let material = effectiveMaterial(i)
        let reported = reportedMaterial(i)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ColorDot(hex: wanted?.colour.replacingOccurrences(of: "#", with: ""), size: 26)
                    .accessibilityLabel(lz(en: "Project colour \(i + 1)", de: "Projektfarbe \(i + 1)", fr: "Couleur du projet \(i + 1)", es: "Color del proyecto \(i + 1)", pt: "Cor do projeto \(i + 1)", it: "Colore del progetto \(i + 1)", zh: "项目颜色 \(i + 1)", tr: "Proje rengi \(i + 1)", ru: "Цвет проекта \(i + 1)", pl: "Kolor projektu \(i + 1)"))
                Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                headChip(slot: i, head: h)
                Spacer(minLength: 0)
                if !presets.isEmpty {
                    Menu {
                        if isManual || !(colourOverride[safe: i] ?? "").isEmpty {
                            Button { reset(i) } label: {
                                Label(lz(en: "As loaded in the printer", de: "Wie im Drucker geladen", fr: "Comme chargé dans l'imprimante", es: "Como está cargado en la impresora", pt: "Como carregado na impressora", it: "Come caricato nella stampante", zh: "按打印机已装", tr: "Yazıcıda yüklü olduğu gibi", ru: "Как заправлено в принтере", pl: "Jak załadowano w drukarce"), systemImage: "arrow.uturn.backward")
                            }
                        }
                        Button { colourEdit = HeadIndex(id: i) } label: {
                            Label(lz(en: "Change colour…", de: "Farbe ändern …", fr: "Changer la couleur…", es: "Cambiar color…", pt: "Mudar a cor…", it: "Cambia colore…", zh: "更改颜色…", tr: "Rengi değiştir…", ru: "Изменить цвет…", pl: "Zmień kolor…"), systemImage: "paintpalette")
                        }
                        Section(lz(en: "Filament profile", de: "Filamentprofil", fr: "Profil de filament", es: "Perfil de filamento", pt: "Perfil de filamento", it: "Profilo filamento", zh: "耗材配置", tr: "Filament profili", ru: "Профиль филамента", pl: "Profil filamentu")) {
                            Button(lz(en: "Profile of the project", de: "Profil aus dem Projekt", fr: "Profil du projet", es: "Perfil del proyecto", pt: "Perfil do projeto", it: "Profilo del progetto", zh: "项目自带配置", tr: "Projenin profili", ru: "Профиль проекта", pl: "Profil projektu")) { set(i, "") }
                            ForEach(presets.filter { fits($0) }) { p in
                                Button { set(i, p.name) } label: {
                                    if p.name == chosen[safe: i] { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                                }
                            }
                        }
                    } label: { Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary).frame(width: 32, height: 32) }
                }
            }
            if let w = wanted, !material.isEmpty, base(w.type) != base(material) {
                Text(lz(en: "\(material) instead of \(w.type) · temperatures adjusted",
                        de: "\(material) statt \(w.type) · Temperaturen angepasst",
                        fr: "\(material) au lieu de \(w.type) · températures adaptées",
                        es: "\(material) en lugar de \(w.type) · temperaturas ajustadas",
                        pt: "\(material) em vez de \(w.type) · temperaturas ajustadas",
                        it: "\(material) invece di \(w.type) · temperature adattate",
                        zh: "\(material) 代替 \(w.type) · 温度已调整", tr: "\(w.type) yerine \(material) · sıcaklıklar ayarlandı", ru: "\(material) вместо \(w.type) · температуры скорректированы", pl: "\(material) zamiast \(w.type) · temperatury dostosowane"))
                    .font(.caption).foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.8).padding(.leading, 36)
            }
            if !reported.isEmpty, !material.isEmpty, base(reported) != base(material) {
                Group {
                    if isManual {
                        Text(lz(en: "The printer reports \(reported) in this head.",
                                de: "Der Drucker meldet \(reported) in diesem Kopf.",
                                fr: "L'imprimante signale \(reported) dans cette tête.",
                                es: "La impresora indica \(reported) en este cabezal.",
                                pt: "A impressora indica \(reported) nesta cabeça.",
                                it: "La stampante segnala \(reported) in questa testa.",
                                zh: "打印机报告此喷头为 \(reported)。", tr: "Yazıcı bu kafada \(reported) bildiriyor.", ru: "Принтер сообщает \(reported) в этой головке.", pl: "Drukarka zgłasza \(reported) w tej głowicy."))
                            .foregroundStyle(.orange)
                    } else {
                        Text(lz(en: "No \(reported) profile was found in \(sourceName). This head is sliced with the project's \(material) settings, which do not fit \(reported). Pick a profile on the right, or create one for \(reported) in \(sourceName).",
                                de: "In \(sourceName) wurde kein \(reported)-Profil gefunden. Dieser Kopf wird mit den \(material)-Einstellungen des Projekts gesliced, die nicht zu \(reported) passen. Wähle rechts ein Profil oder lege in \(sourceName) eines für \(reported) an.",
                                fr: "Aucun profil \(reported) trouvé dans \(sourceName). Cette tête est découpée avec les réglages \(material) du projet, qui ne conviennent pas au \(reported). Choisis un profil à droite ou crées-en un pour le \(reported) dans \(sourceName).",
                                es: "No se encontró ningún perfil de \(reported) en \(sourceName). Este cabezal se lamina con los ajustes de \(material) del proyecto, que no encajan con \(reported). Elige un perfil a la derecha o crea uno para \(reported) en \(sourceName).",
                                pt: "Nenhum perfil de \(reported) foi encontrado em \(sourceName). Esta cabeça é fatiada com os ajustes de \(material) do projeto, que não servem para \(reported). Escolha um perfil à direita ou crie um para \(reported) em \(sourceName).",
                                it: "Nessun profilo \(reported) trovato in \(sourceName). Questa testa viene elaborata con le impostazioni \(material) del progetto, che non vanno bene per \(reported). Scegli un profilo a destra o creane uno per \(reported) in \(sourceName).",
                                zh: "在 \(sourceName) 中未找到 \(reported) 配置。此喷头将按项目的 \(material) 设置切片，这与 \(reported) 不匹配。请在右侧选择配置，或在 \(sourceName) 中为 \(reported) 创建一个。", tr: "\(sourceName) içinde \(reported) profili bulunamadı. Bu kafa, projenin \(reported) ile uyumsuz \(material) ayarlarıyla dilimlenir. Sağdan bir profil seç veya \(sourceName) içinde \(reported) için bir tane oluştur.", ru: "В \(sourceName) не найден профиль \(reported). Эта головка нарезается с настройками проекта для \(material), которые не подходят к \(reported). Выберите профиль справа или создайте его для \(reported) в \(sourceName).", pl: "W \(sourceName) nie znaleziono profilu \(reported). Ta głowica jest cięta z ustawieniami projektu dla \(material), które nie pasują do \(reported). Wybierz profil po prawej lub utwórz go dla \(reported) w \(sourceName)."))
                            .foregroundStyle(.red)
                    }
                }
                .font(.caption).padding(.leading, 36)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(dropTarget == i ? 0.18 : (moved.contains(h) ? 0.12 : 0)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .opacity(dropTarget == i ? 1 : 0)
        )
        .contentShape(Rectangle())
        // Where this row is — a head dropped on it prints this colour.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("paxxAssign")) } action: { rowFrames[i] = $0 }
    }

    /// "Hold a head and drag it onto a colour" — shown on the first project.
    var dragTip: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.draw.fill").foregroundStyle(Color.accentColor)
            Text(lz(en: "Hold a head and drag it onto a colour to swap.",
                    de: "Kopf gedrückt halten und auf eine Farbe ziehen, um zu tauschen.",
                    fr: "Maintiens une tête et glisse-la sur une couleur pour échanger.",
                    es: "Mantén pulsado un cabezal y arrástralo sobre un color para cambiar.",
                    pt: "Segure uma cabeça e arraste-a para uma cor para trocar.",
                    it: "Tieni premuta una testa e trascinala su un colore per scambiare.",
                    zh: "按住喷头并拖到某个颜色上即可交换。", tr: "Bir kafayı basılı tut ve değiştirmek için bir rengin üzerine sürükle.", ru: "Удерживайте головку и перетащите её на цвет, чтобы поменять.", pl: "Przytrzymaj głowicę i przeciągnij ją na kolor, aby zamienić."))
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { withAnimation { dragTipDone = true } } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij"))
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.bottom, 6)
        .task {
            // Twice, a moment apart — enough to be seen, not to annoy.
            for _ in 0..<2 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                wiggle += 1
            }
        }
    }

    /// The chip's one line: the profile it is sliced with — or, without one,
    /// what is loaded (the profile is what the slice really uses).
    func chipTitle(_ i: Int) -> String {
        if let name = chosen[safe: i], !name.isEmpty { return name }
        let loaded = shownLabel(i)
        return loaded.isEmpty ? lz(en: "Profile of the project", de: "Profil aus dem Projekt", fr: "Profil du projet", es: "Perfil del proyecto", pt: "Perfil do projeto", it: "Profilo del progetto", zh: "项目自带配置", tr: "Projenin profili", ru: "Профиль проекта", pl: "Profil projektu") : loaded
    }

    /// Colour and label a head chip shows, wherever the head is.
    func chipLook(_ h: Int) -> (colour: String, title: String) {
        if let i = shown.first(where: { head($0) == h }) { return (colour(i), chipTitle(i)) }
        return (svc?.slotColorHexes[safe: h] ?? "", loadedLabel(h))
    }

    /// Hold a head briefly, then drag it onto a colour: that colour is
    /// printed by it, and the head that printed it before swaps over.
    func headDrag(_ h: Int) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("paxxAssign")))
            .updating($dragging) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                if dragHead == nil {
                    withAnimation(.spring(duration: 0.25)) { dragHead = h }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                guard let drag else { return }
                dragPoint = drag.location
                let over = shown.first { rowFrames[$0]?.contains(drag.location) == true }
                if over != dropTarget {
                    withAnimation(.easeOut(duration: 0.15)) { dropTarget = over }
                    if over != nil { UISelectionFeedbackGenerator().selectionChanged() }
                }
            }
            .onEnded { value in
                guard case .second(true, _) = value, let t = dropTarget else { return }
                dropTarget = nil
                withAnimation(.spring(duration: 0.3)) { dragHead = nil; dragPoint = nil }
                if head(t) != h {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    move(t, to: h)
                }
                withAnimation { dragTipDone = true }
            }
    }

    func endDrag() {
        guard dragHead != nil || dropTarget != nil else { return }
        withAnimation(.spring(duration: 0.3)) { dragHead = nil; dragPoint = nil; dropTarget = nil }
    }

    func headName(_ h: Int) -> String {
        lz(en: "Head", de: "Kopf", fr: "Tête", es: "Cabezal", pt: "Cabeça", it: "Testa", zh: "喷头", tr: "Kafa", ru: "Головка", pl: "Głowica") + " \(h + 1)"
    }

    /// The head printing filament `slot`: its colour, number and what is in
    /// it. Held and dragged onto another colour, it swaps with that colour's
    /// head; a tap opens the list of heads (for those who do not drag).
    @ViewBuilder func headChip(slot i: Int, head h: Int) -> some View {
        let locked = info?.mixing == true
        let chip = headChipBody(head: h, colour: colour(i), title: chipTitle(i), grip: !locked)
            .overlay(Capsule().strokeBorder(moved.contains(h) ? Color.accentColor : Color.clear, lineWidth: 2))
            // A head shared by two colours shows twice: only its first chip
            // carries the head's identity (two would cancel each other out).
            .matchedGeometryEffect(id: shown.first { head($0) == h } == i ? h : 100 + i, in: headSpace)
        if locked {
            chip
        } else {
            chip
                // The first head shakes a little while the tip is shown.
                .phaseAnimator([0.0, -7, 7, -5, 5, -2, 0], trigger: !dragTipDone && i == shown.first ? wiggle : 0) { view, x in
                    view.offset(x: x)
                } animation: { _ in .easeInOut(duration: 0.09) }
                .modifier(LiftStyle(lifted: dragHead == h, travelling: dragHead == h && dragPoint != nil))
                .contentShape(Capsule())
                .onTapGesture { headPick = HeadIndex(id: i) }
                .gesture(headDrag(h))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { headPick = HeadIndex(id: i) }
                .accessibilityHint(lz(en: "Drag onto another colour to swap, or tap to choose", de: "Auf eine andere Farbe ziehen zum Tauschen, oder tippen zum Auswählen", fr: "Glisse sur une autre couleur pour échanger, ou touche pour choisir", es: "Arrastra sobre otro color para cambiar, o toca para elegir", pt: "Arraste para outra cor para trocar, ou toque para escolher", it: "Trascina su un altro colore per scambiare, o tocca per scegliere", zh: "拖到其他颜色上交换，或点按选择", tr: "Değiştirmek için başka bir rengin üzerine sürükle veya seçmek için dokun", ru: "Перетащите на другой цвет, чтобы поменять, или нажмите, чтобы выбрать", pl: "Przeciągnij na inny kolor, aby zamienić, lub stuknij, aby wybrać"))
        }
    }

    /// What a head chip shows: the colour, "Head 3", what is loaded, and
    /// the grip that says it can be moved.
    func headChipBody(head h: Int, colour: String, title: String, grip: Bool) -> some View {
        let loaded = svc?.filamentSlots[safe: h]?.detected ?? false
        return HStack(spacing: 8) {
            ColorDot(hex: colour, size: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(headName(h)).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                if loaded {
                    Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                } else {
                    Label(lz(en: "Head is empty", de: "Kopf ist leer", fr: "Tête vide", es: "Cabezal vacío", pt: "Cabeça vazia", it: "Testa vuota", zh: "喷头为空", tr: "Kafa boş", ru: "Головка пуста", pl: "Głowica pusta"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        // One line at its full width: in the free-heads flow the
                        // chip was offered too little room and broke it letter by letter.
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
            }
            if grip {
                Image(systemName: "line.3.horizontal")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .padding(.leading, 2)
            }
        }
        .padding(.leading, 5).padding(.trailing, 12).padding(.vertical, 5)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .contentShape(.dragPreview, Capsule())
    }

    /// Heads no shown colour uses — dragged onto a colour, they print it.
    @ViewBuilder var freeHeads: some View {
        let free = (0..<4).filter { h in !shown.contains { head($0) == h } }
        if info?.mixing != true, !free.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(lz(en: "Free heads", de: "Freie Köpfe", fr: "Têtes libres", es: "Cabezales libres", pt: "Cabeças livres", it: "Teste libere", zh: "空闲喷头", tr: "Boş kafalar", ru: "Свободные головки", pl: "Wolne głowice"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                // Wraps instead of scrolling: in a narrow column (iPad, two
                // columns) every free head stays visible.
                ChipFlow(spacing: 8) {
                    ForEach(free, id: \.self) { h in
                        let hex = svc?.slotColorHexes[safe: h] ?? ""
                        headChipBody(head: h, colour: hex, title: loadedLabel(h), grip: true)
                            .matchedGeometryEffect(id: h, in: headSpace)
                            .modifier(LiftStyle(lifted: dragHead == h, travelling: dragHead == h && dragPoint != nil))
                            .contentShape(Capsule())
                            .gesture(headDrag(h))
                    }
                }
                .padding(.vertical, 2)
            }
            .padding(.top, 6)
        }
    }

    /// The four heads to choose from: colour, what is loaded, and which of
    /// the project's colours it prints now (that one swaps).
    var headPickerHeight: CGFloat { 330 }

    func headPicker(for i: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                ColorDot(hex: info?.filaments[safe: i]?.colour.replacingOccurrences(of: "#", with: ""), size: 26)
                Text(lz(en: "Which head prints this colour?", de: "Welcher Kopf druckt diese Farbe?", fr: "Quelle tête imprime cette couleur ?", es: "¿Qué cabezal imprime este color?", pt: "Qual cabeça imprime esta cor?", it: "Quale testa stampa questo colore?", zh: "哪个喷头打印这个颜色？", tr: "Bu rengi hangi kafa basıyor?", ru: "Какая головка печатает этот цвет?", pl: "Która głowica drukuje ten kolor?"))
                    .font(.headline)
            }
            .padding(.bottom, 8)
            ForEach(0..<4, id: \.self) { h in
                let loaded = svc?.filamentSlots[safe: h]?.detected ?? false
                Button {
                    headPick = nil
                    move(i, to: h)
                } label: {
                    HStack(spacing: 10) {
                        ColorDot(hex: loaded ? svc?.slotColorHexes[safe: h] : nil, size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(headName(h) + (loaded ? " · " + loadedLabel(h) : "")).font(.subheadline)
                            if !loaded {
                                Text(lz(en: "empty", de: "leer", fr: "vide", es: "vacío", pt: "vazia", it: "vuota", zh: "空", tr: "boş", ru: "пусто", pl: "pusta")).font(.caption).foregroundStyle(.orange)
                            } else if let o = shown.first(where: { $0 != i && head($0) == h }) {
                                HStack(spacing: 4) {
                                    Text(lz(en: "prints", de: "druckt", fr: "imprime", es: "imprime", pt: "imprime", it: "stampa", zh: "打印", tr: "basıyor", ru: "печатает", pl: "drukuje")).font(.caption).foregroundStyle(.secondary)
                                    ColorDot(hex: info?.filaments[safe: o]?.colour.replacingOccurrences(of: "#", with: ""), size: 11)
                                    Text("→ " + (sharing
                                        ? lz(en: "both on this head", de: "beide auf diesem Kopf", fr: "les deux sur cette tête", es: "ambos en este cabezal", pt: "ambas nesta cabeça", it: "entrambi su questa testa", zh: "两者共用此喷头", tr: "ikisi de bu kafada", ru: "оба на этой головке", pl: "oba na tej głowicy")
                                        : lz(en: "swaps", de: "wird getauscht", fr: "échange", es: "se intercambia", pt: "troca", it: "si scambia", zh: "将交换", tr: "değişim", ru: "замены", pl: "zamiany"))).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer(minLength: 12)
                        if head(i) == h { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                if h < 3 { Divider() }
            }
        }
        .padding(.horizontal, 20).padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Filament `i` onto head `h`; the filament that was there takes the
    /// head `i` had. What belongs to a head (its profile, a colour set
    /// here) moves with it.
    func move(_ i: Int, to h: Int) {
        guard headOf.indices.contains(i), head(i) != h else { return }
        var map = headOf
        // More colours on the plate than heads: the colour joins that head.
        // Otherwise the colour printed there swaps over.
        if !sharing, let j = shown.first(where: { $0 != i && map[$0] == h }) ?? (wide ? nil : map.firstIndex(of: h)) { map[j] = map[i] }
        map[i] = h
        applyMap(map)
    }

    /// Another plate of a many-colour project: heads for the colours it
    /// prints, by colour; the others have none.
    func fitHeadsToPlate() {
        guard wide else { return }
        var map = Array(repeating: -1, count: slots)
        for (k, f) in shown.enumerated() { map[f] = k % 4 }
        applyMap(map)
        assignByColour(quiet: true)
    }

    func applyMap(_ map: [Int]) {
        guard map.count == headOf.count, map != headOf else { return }
        // What each head carries now.
        var carried: [Int: (String, Bool, String)] = [:]
        for (slot, h) in headOf.enumerated() where h >= 0 && carried[h] == nil {
            carried[h] = (chosen[safe: slot] ?? "", manual[safe: slot] ?? false, colourOverride[safe: slot] ?? "")
        }
        let changed = Set(map.enumerated().filter { $0.element != headOf[$0.offset] && $0.element >= 0 }.map(\.element))
        withAnimation(spring) {
            headOf = map
            for (slot, h) in map.enumerated() where h >= 0 {
                if let c = carried[h] {
                    chosen[slot] = c.0; manual[slot] = c.1; colourOverride[slot] = c.2
                } else {
                    chosen[slot] = match(head: h); manual[slot] = false; colourOverride[slot] = ""
                }
            }
            moved = changed
        }
        let mark = map
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            guard headOf == mark else { return }
            withAnimation(.easeOut(duration: 0.6)) { moved = [] }
        }
    }

    /// Each colour of the project onto the head with the closest colour —
    /// the best match for all of them together, empty heads only when needed.
    /// What a head stands for when matching colours: the colour (and
    /// material) shown on it — a profile or colour picked for it here wins
    /// over what the printer reports.
    func headLook(_ h: Int) -> (hex: String, material: String, present: Bool) {
        if let slot = shown.first(where: { head($0) == h }) ?? headOf.firstIndex(of: h), let o = colourOverride[safe: slot], o.count == 6 {
            let material = (manual[safe: slot] ?? false) ? effectiveMaterial(slot) : loadedMaterial(h)
            return (o, material.isEmpty ? effectiveMaterial(slot) : material, true)
        }
        return (svc?.slotColorHexes[safe: h] ?? "", loadedMaterial(h), svc?.filamentSlots[safe: h]?.detected ?? false)
    }

    func assignByColour(quiet: Bool = false) {
        let n = slots
        guard n > 0 else { return }
        let decide = Set(shown)
        func lab(_ hex: String) -> (Double, Double, Double)? {
            guard let c = Self.rgb(hex) else { return nil }
            func lin(_ v: Double) -> Double { let x = v / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            let r = lin(c.0), g = lin(c.1), b = lin(c.2)
            let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
            func f(_ t: Double) -> Double { t > 0.008856 ? pow(t, 1.0 / 3) : 7.787 * t + 16.0 / 116 }
            return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
        }
        var cost = [[Double]](repeating: [Double](repeating: 0, count: 4), count: n)
        for i in 0..<n {
            let want = lab(info?.filaments[safe: i]?.colour ?? "")
            // A filament not printed here: wherever is left.
            if !decide.contains(i) { cost[i] = [Double](repeating: 0, count: 4); continue }
            for h in 0..<4 {
                let look = headLook(h)
                guard look.present, let have = lab(look.hex) else { cost[i][h] = 10_000; continue }
                var d = 50.0
                if let w = want {
                    let dl = w.0 - have.0, da = w.1 - have.1, db = w.2 - have.2
                    d = (dl * dl + da * da + db * db).squareRoot()
                }
                // Same colour, other material: a little worse.
                if base(look.material) != base(info?.filaments[safe: i]?.type ?? "") { d += 8 }
                cost[i][h] = d
            }
        }
        var best: ([Int], Double)? = nil
        if wide {
            // Only this plate's colours get heads. Up to four: each its own
            // (the best match for all together); more: two may share one,
            // each then on the head of the closest colour.
            let f = shown
            let map = Array(repeating: -1, count: n)
            if f.count > 4 {
                // Every suitable head in use (loaded, with the project's
                // material), the closest colours sharing one; a head with
                // another material only when nothing else is left.
                let want = Dictionary(grouping: f.map { base(info?.filaments[safe: $0]?.type ?? "") }, by: { $0 })
                    .max { $0.value.count < $1.value.count }?.key ?? ""
                let suitable = Set((0..<4).filter { h in
                    let look = headLook(h)
                    return look.present && (look.material.isEmpty || base(look.material) == want)
                })
                let must = suitable.isEmpty ? Set(0..<4) : suitable
                for i in f { for h in 0..<4 where !must.contains(h) { cost[i][h] += 60 } }
                func share(_ k: Int, _ hs: [Int], _ sum: Double) {
                    if let b = best, sum >= b.1 { return }
                    if k == f.count {
                        guard must.isSubset(of: Set(hs)) else { return }
                        var m = map
                        for (j, i) in f.enumerated() { m[i] = hs[j] }
                        best = (m, sum); return
                    }
                    for h in 0..<4 { share(k + 1, hs + [h], sum + cost[f[k]][h]) }
                }
                share(0, [], 0)
            } else {
                func pick(_ k: Int, _ used: Set<Int>, _ hs: [Int], _ sum: Double) {
                    if let b = best, sum >= b.1 { return }
                    if k == f.count {
                        var m = map
                        for (j, i) in f.enumerated() { m[i] = hs[j] }
                        best = (m, sum); return
                    }
                    for h in 0..<4 where !used.contains(h) { pick(k + 1, used.union([h]), hs + [h], sum + cost[f[k]][h]) }
                }
                pick(0, [], [], 0)
            }
        } else {
            func search(_ i: Int, _ used: Set<Int>, _ map: [Int], _ sum: Double) {
                if let b = best, sum >= b.1 { return }
                if i == n { best = (map, sum); return }
                for h in 0..<4 where !used.contains(h) { search(i + 1, used.union([h]), map + [h], sum + cost[i][h]) }
            }
            search(0, [], [], 0)
        }
        guard let map = best?.0 else { return }
        if quiet { applyMap(map); return }
        if map == headOf {
            withAnimation { assignNote = lz(en: "The colours already sit on the best heads.", de: "Die Farben liegen schon auf den passendsten Köpfen.", fr: "Les couleurs sont déjà sur les meilleures têtes.", es: "Los colores ya están en los cabezales más adecuados.", pt: "As cores já estão nas cabeças mais adequadas.", it: "I colori sono già sulle teste più adatte.", zh: "颜色已在最合适的喷头上。", tr: "Renkler zaten en iyi kafalarda.", ru: "Цвета уже на лучших головках.", pl: "Kolory są już na najlepszych głowicach.") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { withAnimation { assignNote = nil } }
        } else {
            applyMap(map)
        }
    }
}

/// A head chip while it is held: it rises when picked up, and stays behind
/// as a faint outline while its copy travels with the finger.
private struct LiftStyle: ViewModifier {
    let lifted: Bool
    let travelling: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(lifted && !travelling ? 1.08 : 1)
            .shadow(color: .black.opacity(lifted && !travelling ? 0.2 : 0), radius: 8, y: 4)
            .opacity(travelling ? 0.35 : 1)
            .animation(.spring(duration: 0.25), value: lifted)
            .animation(.easeOut(duration: 0.15), value: travelling)
    }
}

/// Lays chips out left to right and starts a new line when one no longer fits.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((i, s))
            x += s.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let r = rows(subviews, width: width)
        let h = r.map { $0.map(\.1.height).max() ?? 0 }.reduce(0, +) + spacing * CGFloat(max(r.count - 1, 0))
        let w = r.map { row in row.map(\.1.width).reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0)) }.max() ?? 0
        return CGSize(width: proposal.width ?? w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            let h = row.map(\.1.height).max() ?? 0
            for (i, s) in row {
                subviews[i].place(at: CGPoint(x: x, y: y + (h - s.height) / 2), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += h + spacing
        }
    }
}
