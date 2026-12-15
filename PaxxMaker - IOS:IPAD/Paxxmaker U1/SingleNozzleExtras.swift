import SwiftUI

// MARK: - Single nozzle (Klipper) extras
//
// Three things owners of an Ender & co. reach for most:
// • the Z offset during the first layer (and keeping it afterwards),
// • the bed mesh as a picture instead of a bare "start" button,
// • filament load / unload / change in the Extruder tile, with the printer's
//   own macros.

/// Klipper's probed bed mesh (bed_mesh.probed_matrix: rows front → back).
struct BedMesh: Equatable {
    var profile: String
    var matrix: [[Double]]
    var min: [Double]
    var max: [Double]

    var values: [Double] { matrix.flatMap { $0 } }
    var lowest: Double { values.min() ?? 0 }
    var highest: Double { values.max() ?? 0 }
    var range: Double { highest - lowest }
    var mean: Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
    /// Width / depth of the probed area (for the map's proportions).
    var aspect: CGFloat {
        guard min.count >= 2, max.count >= 2, max[1] > min[1] else { return 1 }
        return CGFloat((max[0] - min[0]) / (max[1] - min[1]))
    }
}

// MARK: Z offset tile

/// Nudge the nozzle with ↑/↓ (SET_GCODE_OFFSET Z_ADJUST, as Mainsail's
/// buttons; during a print it moves at once). Like Mainsail, just two
/// actions: "Clear" puts the offset back to 0, "Save" keeps it — mid-print
/// it is noted for the probe/endstop (Z_OFFSET_APPLY_*, no restart) and
/// written into printer.cfg once the print is done; otherwise noted and
/// written right away (SAVE_CONFIG restarts Klipper). Built to fit a half tile.
struct ZOffsetTile: View {
    @ObservedObject var printer: PrinterService
    @AppStorage("zoffset_step") private var step = 0.01
    @State private var confirmSave = false

    private static let steps: [Double] = [0.005, 0.01, 0.025, 0.05]
    private var printing: Bool { printer.printState == "printing" || printer.printState == "paused" }
    private var hasOffset: Bool { abs(printer.zOffset) >= 0.0005 }
    private var valueText: String { String(format: "%+.3f", printer.zOffset) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.and.down").font(.system(size: 12)).foregroundColor(.orange)
                Text("Z-Offset")
                    .font(.caption2).fontWeight(.semibold).foregroundColor(.secondary)
                    .textCase(.uppercase).tracking(1).lineLimit(1)
                Spacer(minLength: 0)
                if printer.configSavePending {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundColor(.green)
                        .accessibilityLabel(lz(en: "Noted", de: "Vorgemerkt", fr: "Noté", es: "Anotado", pt: "Anotado", it: "Annotato", zh: "已记录", tr: "Not edildi", ru: "Принято", pl: "Zapisano"))
                }
            }
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(valueText).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text("mm").font(.caption2).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                if printer.isOnline {
                    // ↑ nozzle away from the bed, ↓ closer — one above the other.
                    VStack(spacing: 6) {
                        nudge("arrow.up", step,
                              lz(en: "Nozzle further from the bed", de: "Düse weiter weg vom Bett", fr: "Buse plus loin du plateau", es: "Boquilla más lejos de la cama", pt: "Bico mais longe da mesa", it: "Ugello più lontano dal piano", zh: "喷嘴远离热床", tr: "Nozul tabladan daha uzak", ru: "Сопло дальше от стола", pl: "Dysza dalej od stołu"))
                        nudge("arrow.down", -step,
                              lz(en: "Nozzle closer to the bed", de: "Düse näher ans Bett", fr: "Buse plus près du plateau", es: "Boquilla más cerca de la cama", pt: "Bico mais perto da mesa", it: "Ugello più vicino al piano", zh: "喷嘴靠近热床", tr: "Nozul tablaya daha yakın", ru: "Сопло ближе к столу", pl: "Dysza bliżej stołu"))
                    }
                }
            }
            if printer.isOnline {
                stepPicker
                actions
            }
        }
        .alert(lz(en: "Save to printer.cfg?", de: "In printer.cfg speichern?", fr: "Enregistrer dans printer.cfg ?", es: "¿Guardar en printer.cfg?", pt: "Salvar no printer.cfg?", it: "Salvare in printer.cfg?", zh: "保存到 printer.cfg？", tr: "printer.cfg'ye kaydedilsin mi?", ru: "Сохранить в printer.cfg?", pl: "Zapisać w printer.cfg?"), isPresented: $confirmSave) {
            Button(lz(en: "Save and restart", de: "Speichern und neu starten", fr: "Enregistrer et redémarrer", es: "Guardar y reiniciar", pt: "Salvar e reiniciar", it: "Salva e riavvia", zh: "保存并重启", tr: "Kaydet ve yeniden başlat", ru: "Сохранить и перезапустить", pl: "Zapisz i uruchom ponownie")) {
                if hasOffset && !printer.configSavePending { printer.applyZOffset() }
                // Give the apply a moment to land before the restart.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { printer.saveConfig() }
            }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: {
            Text(lz(en: "Klipper writes the Z offset into printer.cfg and restarts.",
                    de: "Klipper schreibt den Z-Offset in printer.cfg und startet neu.",
                    fr: "Klipper écrit le décalage Z dans printer.cfg et redémarre.",
                    es: "Klipper escribe el offset Z en printer.cfg y se reinicia.",
                    pt: "O Klipper grava o offset Z no printer.cfg e reinicia.",
                    it: "Klipper scrive l'offset Z in printer.cfg e si riavvia.",
                    zh: "Klipper 会把 Z 偏移写入 printer.cfg 并重启。", tr: "Klipper Z ofsetini printer.cfg'ye yazar ve yeniden başlar.", ru: "Klipper записывает смещение Z в printer.cfg и перезапускается.", pl: "Klipper zapisuje przesunięcie Z w printer.cfg i uruchamia się ponownie."))
        }
    }

    /// 0.005 · 0.01 · 0.025 · 0.05 — small enough for a half tile.
    private var stepPicker: some View {
        HStack(spacing: 3) {
            ForEach(Self.steps, id: \.self) { v in
                let on = abs(step - v) < 0.0001
                Button { haptic(.light); step = v } label: {
                    Text(v == 0.005 ? ".005" : v == 0.025 ? ".025" : String(format: "%.2f", v))
                        .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .foregroundColor(on ? .white : .primary)
                        .background(Capsule().fill(on ? Color.accentColor : Color.secondary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lz(en: "Step \(v) mm", de: "Schritt \(v) mm", fr: "Pas \(v) mm", es: "Paso \(v) mm", pt: "Passo \(v) mm", it: "Passo \(v) mm", zh: "步长 \(v) mm", tr: "Adım \(v) mm", ru: "Шаг \(v) мм", pl: "Krok \(v) mm"))
            }
        }
    }

    /// Clear and Save, as in Klipper — shown once there is something to do.
    @ViewBuilder private var actions: some View {
        let canSave = hasOffset || (printer.configSavePending && !printing)
        if hasOffset || canSave {
            HStack(spacing: 6) {
                if hasOffset {
                    Button { haptic(.light); printer.resetZOffset() } label: {
                        Text(lz(en: "Clear", de: "Löschen", fr: "Effacer", es: "Borrar", pt: "Limpar", it: "Azzera", zh: "清除", tr: "Temizle", ru: "Очистить", pl: "Wyczyść"))
                            .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                if canSave {
                    Button {
                        haptic()
                        // Mid-print only noted (no restart); written after the print.
                        if printing { printer.applyZOffset() } else { confirmSave = true }
                    } label: {
                        Text(lz(en: "Save", de: "Speichern", fr: "Enregistrer", es: "Guardar", pt: "Salvar", it: "Salva", zh: "保存", tr: "Kaydet", ru: "Сохранить", pl: "Zapisz"))
                            .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(printing && printer.configSavePending)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .controlSize(.small)
        }
    }

    private func nudge(_ icon: String, _ delta: Double, _ a11y: String) -> some View {
        Button { haptic(.light); printer.adjustZOffset(by: delta) } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 44, height: 30)
                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11y)
    }
}

// MARK: Filament menu (Extruder tile)

/// Load / unload / change, each only when the printer has the macro for it.
/// Loading and unloading stay out of the menu while a print runs.
struct FilamentActionsMenu: View {
    @ObservedObject var printer: PrinterService

    private struct Action: Identifiable {
        let id: String; let title: String; let icon: String; let gcode: String
    }

    private var actions: [Action] {
        let printing = printer.printState == "printing" || printer.printState == "paused"
        // Macros not read yet (or none at all): M600 as before.
        if printer.klipperMacros.isEmpty {
            return printer.supports("M600") ? [Action(id: "m600", title: change, icon: "arrow.2.squarepath", gcode: "M600")] : []
        }
        var list: [Action] = []
        if !printing, let g = printer.filamentMacro(["load_filament", "filament_load", "load"]) {
            list.append(Action(id: "load", title: lz(en: "Load", de: "Laden", fr: "Charger", es: "Cargar", pt: "Carregar", it: "Carica", zh: "装载", tr: "Yükle", ru: "Загрузить", pl: "Załaduj"), icon: "arrow.down.to.line", gcode: g))
        }
        if !printing, let g = printer.filamentMacro(["unload_filament", "filament_unload", "unload"]) {
            list.append(Action(id: "unload", title: lz(en: "Unload", de: "Entladen", fr: "Décharger", es: "Descargar", pt: "Descarregar", it: "Scarica", zh: "卸载", tr: "Çıkar", ru: "Выгрузить", pl: "Wyładuj"), icon: "arrow.up.to.line", gcode: g))
        }
        if printer.klipperMacros.contains("m600") {
            list.append(Action(id: "m600", title: change, icon: "arrow.2.squarepath", gcode: "M600"))
        }
        return list
    }

    private var change: String {
        lz(en: "Change (M600)", de: "Wechseln (M600)", fr: "Changer (M600)", es: "Cambiar (M600)", pt: "Trocar (M600)", it: "Cambia (M600)", zh: "更换 (M600)", tr: "Değiştir (M600)", ru: "Сменить (M600)", pl: "Zmień (M600)")
    }

    /// Picked in the menu, run only after "really?" — a stray tap must not
    /// start a filament change.
    @State private var pending: Action? = nil

    private func question(_ a: Action) -> String {
        switch a.id {
        case "load": return lz(en: "Load filament?", de: "Filament laden?", fr: "Charger le filament ?", es: "¿Cargar filamento?", pt: "Carregar filamento?", it: "Caricare il filamento?", zh: "装载耗材？", tr: "Filament yüklensin mi?", ru: "Загрузить филамент?", pl: "Załadować filament?")
        case "unload": return lz(en: "Unload filament?", de: "Filament entladen?", fr: "Décharger le filament ?", es: "¿Descargar filamento?", pt: "Descarregar filamento?", it: "Scaricare il filamento?", zh: "卸载耗材？", tr: "Filament çıkarılsın mı?", ru: "Выгрузить филамент?", pl: "Wyładować filament?")
        default: return lz(en: "Change filament?", de: "Filament wirklich wechseln?", fr: "Changer le filament ?", es: "¿Cambiar el filamento?", pt: "Trocar o filamento?", it: "Cambiare il filamento?", zh: "确定更换耗材？", tr: "Filament değiştirilsin mi?", ru: "Сменить филамент?", pl: "Zmienić filament?")
        }
    }

    private func explanation(_ a: Action) -> String {
        a.id == "m600"
            ? lz(en: "Runs M600: a running print pauses until the new filament is in.", de: "Führt M600 aus: Ein laufender Druck pausiert, bis das neue Filament drin ist.", fr: "Exécute M600 : une impression en cours se met en pause jusqu'au nouveau filament.", es: "Ejecuta M600: una impresión en curso se pausa hasta poner el nuevo filamento.", pt: "Executa M600: uma impressão em andamento pausa até o novo filamento.", it: "Esegue M600: una stampa in corso si mette in pausa fino al nuovo filamento.", zh: "执行 M600：正在进行的打印会暂停，直到换上新耗材。", tr: "M600 çalıştırır: süren bir baskı yeni filament takılana kadar duraklar.", ru: "Выполняет M600: текущая печать приостанавливается, пока не будет вставлен новый филамент.", pl: "Wykonuje M600: trwający druk zatrzymuje się, aż nowy filament zostanie włożony.")
            : lz(en: "Runs the printer's macro \(a.gcode).", de: "Führt das Makro \(a.gcode) des Druckers aus.", fr: "Exécute la macro \(a.gcode) de l'imprimante.", es: "Ejecuta la macro \(a.gcode) de la impresora.", pt: "Executa a macro \(a.gcode) da impressora.", it: "Esegue la macro \(a.gcode) della stampante.", zh: "执行打印机宏 \(a.gcode)。", tr: "Yazıcının \(a.gcode) makrosunu çalıştırır.", ru: "Выполняет макрос принтера \(a.gcode).", pl: "Uruchamia makro drukarki \(a.gcode).")
    }

    var body: some View {
        let list = actions
        if !list.isEmpty {
            Menu {
                ForEach(list) { a in
                    Button { haptic(); pending = a } label: { Label(a.title, systemImage: a.icon) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.2.squarepath").font(.system(size: 12, weight: .semibold))
                    Text(lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament"))
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [.green, .green.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .buttonStyle(.plain)
            .confirmationDialog(pending.map(question) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { a in
                Button(a.title) { haptic(); printer.sendGCode(a.gcode); pending = nil }
                Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) { pending = nil }
            } message: { a in Text(explanation(a)) }
        }
    }
}

// MARK: Bed mesh

/// The "Bed mesh" button of the calibration tile: opens the map.
struct BedMeshButton: View {
    @ObservedObject var printer: PrinterService
    @State private var show = false

    var body: some View {
        Button { haptic(); show = true } label: {
            VStack(spacing: 6) {
                Image(systemName: "grid").font(.system(size: 22, weight: .semibold))
                Text(lz(en: "Bed Mesh", de: "Bett-Mesh", fr: "Maillage lit", es: "Malla cama", pt: "Malha da Mesa", it: "Mesh del Piano", zh: "热床网格", tr: "Tabla ağı", ru: "Карта стола", pl: "Siatka stołu"))
                    .font(.system(size: 10, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [.blue, .blue.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Color.blue.opacity(0.4), radius: 6, x: 0, y: 3)
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $show) { BedMeshSheet(printer: printer) }
    }
}

struct BedMeshSheet: View {
    @ObservedObject var printer: PrinterService
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var measuring = false

    private var printing: Bool { printer.printState == "printing" || printer.printState == "paused" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let mesh = printer.bedMesh {
                        BedMeshMap(mesh: mesh)
                        verdict(mesh)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "grid").font(.system(size: 40)).foregroundStyle(.secondary)
                            Text(lz(en: "No bed mesh yet", de: "Noch kein Bett-Mesh", fr: "Pas encore de maillage", es: "Aún no hay malla", pt: "Ainda sem malha", it: "Nessuna mesh ancora", zh: "暂无网格", tr: "Henüz tabla ağı yok", ru: "Карты стола пока нет", pl: "Brak siatki stołu"))
                                .font(.headline)
                            Text(lz(en: "Measure the bed once: the map then shows where it is high or low.",
                                    de: "Miss das Bett einmal aus: Die Karte zeigt dann, wo es hoch oder tief ist.",
                                    fr: "Mesure le plateau une fois : la carte montre alors où il est haut ou bas.",
                                    es: "Mide la cama una vez: el mapa muestra dónde está alta o baja.",
                                    pt: "Meça a mesa uma vez: o mapa mostra onde ela está alta ou baixa.",
                                    it: "Misura il piano una volta: la mappa mostra dove è alto o basso.",
                                    zh: "测量一次热床：地图会显示哪里高、哪里低。", tr: "Tablayı bir kez ölç: harita, nerenin yüksek veya alçak olduğunu gösterir.", ru: "Измерьте стол один раз: карта покажет, где он выше или ниже.", pl: "Zmierz stół raz: mapa pokaże, gdzie jest wyżej, a gdzie niżej."))
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .padding(.vertical, 30)
                    }

                    Button { haptic(); confirm = true } label: {
                        HStack(spacing: 8) {
                            if measuring { ProgressView().tint(.white) } else { Image(systemName: "scope") }
                            Text(measuring
                                 ? lz(en: "Measuring…", de: "Wird gemessen…", fr: "Mesure…", es: "Midiendo…", pt: "Medindo…", it: "Misurazione…", zh: "正在测量…", tr: "Ölçülüyor…", ru: "Измерение…", pl: "Pomiar…")
                                 : lz(en: "Measure again", de: "Neu messen", fr: "Mesurer à nouveau", es: "Medir de nuevo", pt: "Medir de novo", it: "Misura di nuovo", zh: "重新测量", tr: "Yeniden ölç", ru: "Измерить снова", pl: "Zmierz ponownie"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(printing || measuring)
                    if printing {
                        Text(lz(en: "Not while printing.", de: "Nicht während eines Drucks.", fr: "Pas pendant une impression.", es: "No durante una impresión.", pt: "Não durante uma impressão.", it: "Non durante una stampa.", zh: "打印时不可用。", tr: "Baskı sırasında olmaz.", ru: "Не во время печати.", pl: "Nie podczas druku."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle(lz(en: "Bed Mesh", de: "Bett-Mesh", fr: "Maillage lit", es: "Malla cama", pt: "Malha da Mesa", it: "Mesh del Piano", zh: "热床网格", tr: "Tabla ağı", ru: "Карта стола", pl: "Siatka stołu"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "OK", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
            .confirmationDialog(lz(en: "Measure the bed?", de: "Bett neu vermessen?", fr: "Mesurer le plateau ?", es: "¿Medir la cama?", pt: "Medir a mesa?", it: "Misurare il piano?", zh: "测量热床？", tr: "Tabla ölçülsün mü?", ru: "Измерить стол?", pl: "Zmierzyć stół?"),
                                isPresented: $confirm, titleVisibility: .visible) {
                Button(lz(en: "Start", de: "Starten", fr: "Lancer", es: "Iniciar", pt: "Iniciar", it: "Avvia", zh: "开始", tr: "Başlat", ru: "Начать", pl: "Start")) {
                    measuring = true
                    printer.calibrateBedMeshKlipper()
                }
                Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
            } message: {
                Text(lz(en: "The printer homes and probes the bed. This may take several minutes.",
                        de: "Der Drucker fährt in die Ausgangsposition und tastet das Bett ab. Das kann einige Minuten dauern.",
                        fr: "L'imprimante fait le homing et palpe le plateau. Cela peut prendre plusieurs minutes.",
                        es: "La impresora hace homing y sondea la cama. Puede tardar varios minutos.",
                        pt: "A impressora faz o homing e sonda a mesa. Pode levar vários minutos.",
                        it: "La stampante esegue l'homing e tasta il piano. Può richiedere diversi minuti.",
                        zh: "打印机将回零并探测热床，可能需要几分钟。", tr: "Yazıcı referans noktalarına gider ve tablayı yoklar. Bu birkaç dakika sürebilir.", ru: "Принтер выполнит парковку и прощупает стол. Это может занять несколько минут.", pl: "Drukarka wykona bazowanie i zbada stół. Może to potrwać kilka minut."))
            }
            // A new mesh arrived: the measurement is done.
            .onChange(of: printer.bedMesh) { _, _ in measuring = false }
            .onChange(of: printer.lastGCodeError) { _, e in if e != nil { measuring = false } }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private func verdict(_ mesh: BedMesh) -> some View {
        let r = mesh.range
        let (title, detail, colour): (String, String, Color) = r < 0.1
            ? (lz(en: "Very flat", de: "Sehr eben", fr: "Très plat", es: "Muy plana", pt: "Muito plana", it: "Molto piano", zh: "非常平整", tr: "Çok düz", ru: "Очень ровный", pl: "Bardzo płaski"),
               lz(en: "Nothing to do.", de: "Nichts zu tun.", fr: "Rien à faire.", es: "Nada que hacer.", pt: "Nada a fazer.", it: "Niente da fare.", zh: "无需调整。", tr: "Yapılacak bir şey yok.", ru: "Ничего делать не нужно.", pl: "Nic nie trzeba robić."), .green)
            : r < 0.25
            ? (lz(en: "Good", de: "Gut", fr: "Bon", es: "Bien", pt: "Bom", it: "Buono", zh: "良好", tr: "İyi", ru: "Хорошо", pl: "Dobrze"),
               lz(en: "The mesh evens this out while printing.", de: "Das gleicht das Mesh beim Drucken aus.", fr: "Le maillage compense cela pendant l'impression.", es: "La malla lo compensa al imprimir.", pt: "A malha compensa isso ao imprimir.", it: "La mesh lo compensa durante la stampa.", zh: "打印时网格会补偿。", tr: "Ağ, baskı sırasında bunu dengeler.", ru: "Карта компенсирует это во время печати.", pl: "Siatka wyrównuje to podczas druku."), .orange)
            : (lz(en: "Uneven", de: "Uneben", fr: "Irrégulier", es: "Desnivelada", pt: "Desnivelada", it: "Irregolare", zh: "不平", tr: "Düzensiz", ru: "Неровный", pl: "Nierówny"),
               lz(en: "Level the bed first with \"Screw Tilt\" in the calibration tile.", de: "Richte das Bett zuerst mit „Schrauben“ in der Kalibrier-Kachel aus.", fr: "Règle d'abord le plateau avec « Réglage vis » dans la tuile de calibration.", es: "Nivela primero la cama con «Inclinación» en la tarjeta de calibración.", pt: "Nivele a mesa primeiro com “Inclinação dos Parafusos” no bloco de calibração.", it: "Livella prima il piano con «Inclinazione Viti» nel riquadro di calibrazione.", zh: "请先用校准卡片中的“螺丝校平”调平热床。", tr: "Önce kalibrasyon kutucuğundaki \"Screw Tilt\" ile tablayı seviyele.", ru: "Сначала выровняйте стол с помощью \"Screw Tilt\" в плитке калибровки.", pl: "Najpierw wypoziomuj stół funkcją \"Screw Tilt\" w kafelku kalibracji."), .red)
        VStack(spacing: 10) {
            HStack {
                stat(lz(en: "Range", de: "Spanne", fr: "Écart", es: "Rango", pt: "Amplitude", it: "Escursione", zh: "范围", tr: "Aralık", ru: "Диапазон", pl: "Zakres"), String(format: "%.3f mm", r))
                stat(lz(en: "Highest", de: "Höchster", fr: "Plus haut", es: "Más alto", pt: "Mais alto", it: "Più alto", zh: "最高", tr: "En yüksek", ru: "Максимум", pl: "Najwyżej"), String(format: "%+.3f", mesh.highest))
                stat(lz(en: "Lowest", de: "Tiefster", fr: "Plus bas", es: "Más bajo", pt: "Mais baixo", it: "Più basso", zh: "最低", tr: "En düşük", ru: "Минимум", pl: "Najniżej"), String(format: "%+.3f", mesh.lowest))
            }
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(colour).frame(width: 10, height: 10).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(colour.opacity(0.12)))
            if !mesh.profile.isEmpty {
                Text(lz(en: "Profile: \(mesh.profile)", de: "Profil: \(mesh.profile)", fr: "Profil : \(mesh.profile)", es: "Perfil: \(mesh.profile)", pt: "Perfil: \(mesh.profile)", it: "Profilo: \(mesh.profile)", zh: "配置：\(mesh.profile)", tr: "Profil: \(mesh.profile)", ru: "Профиль: \(mesh.profile)", pl: "Profil: \(mesh.profile)"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The probed points as coloured cells, seen from above with the front of
/// the bed at the bottom: blue = low, green = average, red = high.
struct BedMeshMap: View {
    let mesh: BedMesh

    var body: some View {
        let rows = mesh.matrix.count
        let cols = mesh.matrix.first?.count ?? 0
        let mean = mesh.mean
        let showNumbers = cols <= 7
        VStack(spacing: 6) {
            Text(lz(en: "Back", de: "Hinten", fr: "Arrière", es: "Atrás", pt: "Trás", it: "Retro", zh: "后", tr: "Arka", ru: "Сзади", pl: "Tył"))
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach((0..<rows).reversed(), id: \.self) { r in
                    GridRow {
                        ForEach(0..<cols, id: \.self) { c in
                            let v = mesh.matrix[r][safe: c] ?? 0
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Self.colour(v - mean))
                                .overlay {
                                    if showNumbers {
                                        Text(String(format: "%+.2f", v))
                                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.white).minimumScaleFactor(0.6).lineLimit(1)
                                            .shadow(color: .black.opacity(0.35), radius: 1)
                                    }
                                }
                        }
                    }
                }
            }
            .aspectRatio(mesh.aspect, contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(lz(en: "Bed mesh map", de: "Bett-Mesh-Karte", fr: "Carte du maillage", es: "Mapa de la malla", pt: "Mapa da malha", it: "Mappa della mesh", zh: "热床网格图", tr: "Tabla ağı haritası", ru: "Карта стола", pl: "Mapa siatki stołu"))
            Text(lz(en: "Front", de: "Vorne", fr: "Avant", es: "Frente", pt: "Frente", it: "Fronte", zh: "前", tr: "Ön", ru: "Перед", pl: "Przód"))
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                legend(Self.colour(-0.2), lz(en: "low", de: "tief", fr: "bas", es: "bajo", pt: "baixo", it: "basso", zh: "低", tr: "alçak", ru: "низко", pl: "nisko"))
                legend(Self.colour(0), lz(en: "average", de: "Mittel", fr: "moyen", es: "medio", pt: "médio", it: "medio", zh: "平均", tr: "ortalama", ru: "среднее", pl: "średnio"))
                legend(Self.colour(0.2), lz(en: "high", de: "hoch", fr: "haut", es: "alto", pt: "alto", it: "alto", zh: "高", tr: "yüksek", ru: "высоко", pl: "wysoko"))
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 12, height: 12); Text(t) }
    }

    /// Deviation from the average → blue (−0.2 mm and lower) … green … red (+0.2 mm and higher).
    static func colour(_ d: Double) -> Color {
        let t = Swift.min(1, Swift.max(-1, d / 0.2))
        let green = (r: 0.20, g: 0.72, b: 0.35)
        let other = t < 0 ? (r: 0.20, g: 0.45, b: 0.95) : (r: 0.92, g: 0.26, b: 0.22)
        let k = abs(t)
        return Color(red: green.r + (other.r - green.r) * k,
                     green: green.g + (other.g - green.g) * k,
                     blue: green.b + (other.b - green.b) * k)
    }
}
