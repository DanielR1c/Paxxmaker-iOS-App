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

// MARK: - Extruder Card
struct ExtruderCard: View {
    let index: Int
    let temp: Double
    let target: Double
    let slot: FilamentSlot
    let nozzle: Double
    let nozzleLoaded: Bool
    let switchCount: Int
    let isActive: Bool
    let isPrinting: Bool
    var showAttachButton: Bool = true
    let onAttach: () -> Void
    let onSetTemp: (Double) -> Void

    @State private var showTempInput = false
    @State private var tempInput: String = ""

    var isHeating: Bool { target > 0 && temp < target - 2 }
    var isAtTemp: Bool { target > 0 && abs(temp - target) <= 2 }
    var statusColor: Color {
        if !slot.detected { return .gray }
        if isAtTemp { return .green }
        if isHeating { return .orange }
        return .gray
    }

    var body: some View {
        Button(action: { tempInput = "\(Int(target))"; showTempInput = true }) {
            ZStack(alignment: .topLeading) {
                // Glass base
                RoundedRectangle(cornerRadius: 12).fill(.thinMaterial)
                RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06))

                // Filament color gradient over full card
                let cardColor = slot.detected ? slot.color : Color(.systemGray4)
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(
                        colors: [cardColor.opacity(0.45), cardColor.opacity(0.08)],
                        startPoint: .top, endPoint: .bottom))

                // Active green tint
                if isActive {
                    RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.08))
                }

                // Content
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Ext. \(index + 1)")
                            .font(.caption).fontWeight(.semibold).foregroundColor(isActive ? .green : .secondary)
                        if isActive {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.green)
                        }
                        Spacer()
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                            .shadow(color: statusColor.opacity(0.6), radius: 3)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(Int(temp))")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("°C").font(.system(size: 11, weight: .medium)).foregroundColor(.secondary)
                            .padding(.bottom, 1)
                    }
                    Divider().opacity(0.3)
                    HStack(spacing: 6) {
                        if slot.detected {
                            Circle().fill(slot.color).frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                            Text(slot.material).font(.caption2).fontWeight(.medium).lineLimit(1)
                        } else {
                            Image(systemName: "questionmark.circle").font(.caption2).foregroundColor(.secondary)
                            Text(lz(en: "No Filament", de: "Kein Filament", fr: "Pas de filament", es: "Sin filamento", pt: "Sem filamento", it: "Nessun filamento", zh: "无耗材", tr: "Filament yok", ru: "Нет филамента", pl: "Brak filamentu")).font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer()
                        if target > 0 {
                            Text("→\(Int(target))°").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Divider().opacity(0.3)
                    HStack(spacing: 4) {
                        Image(systemName: "circle.dotted").font(.caption2)
                            .foregroundColor(nozzleLoaded ? .secondary : .secondary.opacity(0.35))
                        Text(nozzleLoaded ? String(format: "%.1f mm", nozzle) : "–")
                            .font(.caption2).fontWeight(.medium)
                            .foregroundColor(nozzleLoaded ? .secondary : .secondary.opacity(0.35))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 2)
                        if switchCount > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "arrow.2.squarepath").font(.system(size: 9))
                                Text("\(switchCount)×").font(.caption2).fontWeight(.medium)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .foregroundColor(.secondary.opacity(0.7))
                        }
                    }
                    Divider().opacity(0.3)
                    if isActive {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.green)
                            Text(lz(en: "Active", de: "Aktiv", fr: "Actif", es: "Activo", pt: "Ativo", it: "Attivo", zh: "使用中", tr: "Aktif", ru: "Активно", pl: "Aktywna"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.green)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.green.opacity(0.15)))
                    } else if showAttachButton {
                        Button(action: { if !isPrinting { onAttach() } }) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(lz(en: "Attach", de: "Greifen", fr: "Attacher", es: "Enganchar", pt: "Prender", it: "Aggancia", zh: "夹取", tr: "Bağla", ru: "Привязать", pl: "Przypisz"))
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(isPrinting ? .secondary : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 9)
                                    .fill(isPrinting
                                        ? AnyShapeStyle(Color.secondary.opacity(0.1))
                                        : AnyShapeStyle(LinearGradient(
                                            colors: [Color.blue, Color.blue.opacity(0.75)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isPrinting)
                    }
                }
                .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(isActive ? Color.green.opacity(0.6) : (slot.detected ? slot.color.opacity(0.35) : Color.clear),
                        lineWidth: isActive ? 1.5 : 1))
            .shadow(color: isActive ? Color.green.opacity(0.25) : Color.black.opacity(0.08),
                    radius: isActive ? 8 : 6, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .alert("Extruder \(index + 1)", isPresented: $showTempInput) {
            TextField(lz(en: "Target temp (°C)", de: "Zieltemperatur (°C)", fr: "Température cible (°C)", es: "Temperatura objetivo (°C)", pt: "Temperatura alvo (°C)", it: "Temperatura obiettivo (°C)", zh: "目标温度 (°C)", tr: "Hedef sıcaklık (°C)", ru: "Целевая температура (°C)", pl: "Temperatura docelowa (°C)"), text: $tempInput).keyboardType(.numberPad)
            Button(lz(en: "Set", de: "Setzen", fr: "Définir", es: "Establecer", pt: "Definir", it: "Imposta", zh: "设置", tr: "Ayarla", ru: "Задать", pl: "Ustaw")) { if let t = Double(tempInput) { onSetTemp(t) } }
            Button(lz(en: "Off", de: "Aus", fr: "Éteindre", es: "Apagar", pt: "Desligar", it: "Spegni", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył.")) { onSetTemp(0) }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: { Text("\(slot.material) · \(lz(en: "Current", de: "Aktuell", fr: "Actuel", es: "Actual", pt: "Atual", it: "Attuale", zh: "当前", tr: "Mevcut", ru: "Текущая", pl: "Bieżąca")): \(Int(temp))°C") }
    }
}

// MARK: - Rounded Corner Shape
struct RoundedCorner: Shape {
    var radius: CGFloat
    var corners: UIRectCorner
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: corners,
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

// MARK: - TempCard
struct TempCard: View {
    let icon: String; let label: String
    let current: Double; let target: Double; let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon).foregroundColor(color)
                Text(label).font(.caption).foregroundColor(.secondary)
            }
            Text("\(Int(current))°C").font(.title2).bold()
            Text("Ziel: \(Int(target))°C").font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(14)
    }
}

// MARK: - ControlButton
struct ControlButton: View {
    let label: String; let icon: String; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title2)
                Text(label).font(.caption).bold()
            }
            .foregroundColor(.white).frame(maxWidth: .infinity)
            .padding().background(color).cornerRadius(12)
        }
    }
}

// MARK: - MJPEG Stream View
struct MJPEGStreamView: UIViewRepresentable {
    let streamURL: URL
    var rotation: Int = 0
    var mirrorH: Bool = false
    var mirrorV: Bool = false

    class Coordinator {
        var loadedURL: URL?
        var rotation: Int = -999
        var mirrorH: Bool = false
        var mirrorV: Bool = false
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    private func buildHTML() -> (html: String, base: URL?) {
        var parts: [String] = []
        if rotation != 0 { parts.append("rotate(\(rotation)deg)") }
        let sx = mirrorH ? -1 : 1
        let sy = mirrorV ? -1 : 1
        if mirrorH || mirrorV { parts.append("scale(\(sx),\(sy))") }
        let transform = parts.isEmpty ? "none" : parts.joined(separator: " ")
        // For 90°/270° the image's width/height swap — constrain against the
        // opposite viewport axis so the rotated frame still fits the tile.
        let odd = (((rotation % 360) + 360) % 360) % 180 != 0
        let fit = odd ? "max-width:100vh;max-height:100vw" : "max-width:100%;max-height:100%"
        let html = """
        <!DOCTYPE html><html><head>
        <style>html,body{margin:0;padding:0;background:#000;width:100%;height:100vh;display:flex;align-items:center;justify-content:center;overflow:hidden}img{\(fit);object-fit:contain;transform:\(transform)}</style>
        </head><body><img src="\(streamURL.absoluteString)"></body></html>
        """
        let base = URL(string: streamURL.absoluteString.components(separatedBy: "/").prefix(3).joined(separator: "/"))
        return (html, base)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        let (html, base) = buildHTML()
        webView.loadHTMLString(html, baseURL: base)
        context.coordinator.loadedURL = streamURL
        context.coordinator.rotation = rotation
        context.coordinator.mirrorH = mirrorH
        context.coordinator.mirrorV = mirrorV
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let c = context.coordinator
        guard c.loadedURL != streamURL || c.rotation != rotation || c.mirrorH != mirrorH || c.mirrorV != mirrorV else { return }
        let (html, base) = buildHTML()
        webView.loadHTMLString(html, baseURL: base)
        c.loadedURL = streamURL
        c.rotation = rotation
        c.mirrorH = mirrorH
        c.mirrorV = mirrorV
    }
}

// MARK: - Single Nozzle Combined Card (Extruder + Bed + M600)
struct SingleNozzleCombinedCard: View {
    @ObservedObject var printer: PrinterService
    @State private var showExtruderTempInput = false
    @State private var extruderTempInput = ""
    @State private var showFilamentColorPicker = false
    @State private var filamentPickerColor: Color = .orange
    // Spoolman: when it is set up, the filament chip mirrors the "Active Spool"
    // tile instead of the manually picked colour, and tapping it opens the very
    // same spool picker — so both tiles can never disagree.
    @AppStorage("spoolman_url") private var spoolmanURL: String = ""
    @State private var spoolmanSpools: [SpoolmanSpool] = []
    @State private var showSpoolPicker = false

    var usesSpoolman: Bool { printer.spoolmanConnected }
    var activeSpool: SpoolmanSpool? {
        guard let id = printer.effectiveActiveSpoolId else { return nil }
        return spoolmanSpools.first { $0.id == id }
    }

    var slot: FilamentSlot { printer.filamentSlots[safe: 0] ?? FilamentSlot(id: 0, color: .gray, colorHex: "888888", material: "–", detected: false) }
    var extruderTemp: Double { printer.extruderTemps[safe: 0] ?? 0 }
    var extruderTarget: Double { printer.extruderTargets[safe: 0] ?? 0 }
    var isHeating: Bool { extruderTarget > 0 && extruderTemp < extruderTarget - 2 }
    var isAtTemp: Bool { extruderTarget > 0 && abs(extruderTemp - extruderTarget) < 3 }
    var statusColor: Color {
        if !slot.detected { return .gray }
        if isAtTemp { return .green }
        if isHeating { return .orange }
        return .gray
    }

    var body: some View {
        // Header + temperature use exactly the same metrics as the Heizbett tile
        // so both headers and both temperatures sit on the same lines.
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { extruderTempInput = "\(Int(extruderTarget))"; showExtruderTempInput = true }) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill").font(.system(size: 12)).foregroundColor(.orange)
                        Text("Extruder")
                            .font(.caption2).fontWeight(.semibold).foregroundColor(.secondary)
                            .textCase(.uppercase).tracking(1).lineLimit(1).minimumScaleFactor(0.7)
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                            .shadow(color: statusColor.opacity(0.6), radius: 3)
                        Spacer(minLength: 0)
                        Image(systemName: "pencil").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(extruderTemp))").font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundColor(.primary).minimumScaleFactor(0.5).lineLimit(1)
                        Text("°C").font(.system(size: 14, weight: .medium)).foregroundColor(.secondary)
                        Spacer(minLength: 0)
                    }
                    Text(extruderTarget > 0 ? "→ \(Int(extruderTarget))°C" : lz(en: "Off", de: "Aus", fr: "Éteint", es: "Apagado", pt: "Desligado", it: "Spento", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."))
                        .font(.system(size: 12, weight: .medium)).foregroundColor(.secondary).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Like the Heizbett tile: spare height between temperature and
            // the bottom row, so both tiles keep their lines together.
            .frame(maxHeight: .infinity, alignment: .top)

            // Filament chip + nozzle diameter.
            HStack(spacing: 8) {
                if usesSpoolman {
                    // Chip follows the active Spoolman spool; tap = spool picker.
                    Button(action: { showSpoolPicker = true }) {
                        HStack(spacing: 4) {
                            if let a = activeSpool {
                                ColorDot(hex: a.filament.color_hex, size: 9)
                                Text(a.filament.material ?? a.filament.rowTitle)
                                    .font(.caption2).fontWeight(.medium).foregroundColor(.primary)
                                    .lineLimit(1)
                            } else {
                                Image(systemName: "smallcircle.filled.circle")
                                    .font(.system(size: 9)).foregroundColor(.secondary)
                                Text(lz(en: "No spool", de: "Keine Spule", fr: "Aucune bobine", es: "Sin bobina", pt: "Sem bobina", it: "Nessuna bobina", zh: "无料盘", tr: "Makara yok", ru: "Нет катушки", pl: "Brak szpuli"))
                                    .font(.caption2).fontWeight(.medium).foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                } else if slot.detected {
                    Button(action: { filamentPickerColor = slot.color; showFilamentColorPicker = true }) {
                        HStack(spacing: 4) {
                            Circle().fill(slot.color).frame(width: 9, height: 9)
                            Text(slot.material).font(.caption2).fontWeight(.medium).foregroundColor(.primary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(lz(en: "No Filament", de: "Kein Filament", fr: "Pas de fil.", es: "Sin filamento", pt: "Sem filamento", it: "Nessun filamento", zh: "无耗材", tr: "Filament yok", ru: "Нет филамента", pl: "Brak filamentu"))
                        .font(.caption2).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                let nozzle = printer.nozzleDiameters[safe: 0] ?? 0.4
                let loaded = printer.nozzleDiametersLoaded[safe: 0] ?? false
                Text(loaded ? String(format: "Ø %.1f mm", nozzle) : "Ø – mm")
                    .font(.caption2).foregroundColor(.secondary)
            }
            // Load / unload / change — where the filament is, with the printer's macros.
            FilamentActionsMenu(printer: printer)
                .padding(.top, 2)
        }
        .alert("Extruder", isPresented: $showExtruderTempInput) {
            TextField(lz(en: "Target temp (°C)", de: "Zieltemperatur (°C)", fr: "Température cible (°C)", es: "Temperatura objetivo (°C)", pt: "Temperatura alvo (°C)", it: "Temperatura obiettivo (°C)", zh: "目标温度 (°C)", tr: "Hedef sıcaklık (°C)", ru: "Целевая температура (°C)", pl: "Temperatura docelowa (°C)"), text: $extruderTempInput).keyboardType(.numberPad)
            Button(lz(en: "Set", de: "Setzen", fr: "Définir", es: "Establecer", pt: "Definir", it: "Imposta", zh: "设置", tr: "Ayarla", ru: "Задать", pl: "Ustaw")) { if let t = Double(extruderTempInput) { printer.setExtruderTemp(extruder: 0, target: t) } }
            Button(lz(en: "Off", de: "Aus", fr: "Éteindre", es: "Apagar", pt: "Desligar", it: "Spegni", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył.")) { printer.setExtruderTemp(extruder: 0, target: 0) }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        }
        .sheet(isPresented: $showFilamentColorPicker) {
            VStack(spacing: 24) {
                Text(lz(en: "Filament Color", de: "Filamentfarbe", fr: "Couleur filament", es: "Color filamento", pt: "Cor do Filamento", it: "Colore Filamento", zh: "耗材颜色", tr: "Filament rengi", ru: "Цвет филамента", pl: "Kolor filamentu"))
                    .font(.headline)
                ColorPicker(lz(en: "Color", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor"),
                            selection: $filamentPickerColor, supportsOpacity: false)
                    .padding(.horizontal)
                Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "OK", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) {
                    showFilamentColorPicker = false
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(32)
            .presentationDetents([.height(220)])
            .onChange(of: filamentPickerColor) { printer.setSNFilamentColor(filamentPickerColor.hexString) }
        }
        .sheet(isPresented: $showSpoolPicker) {
            ActiveSpoolPicker(spools: spoolmanSpools, activeId: printer.effectiveActiveSpoolId) { id in
                printer.setActiveSpool(id)
                showSpoolPicker = false
            }
        }
        .task { await loadSpoolmanSpools() }
        .onChange(of: printer.spoolmanConnected) { Task { await loadSpoolmanSpools() } }
        .onChange(of: printer.effectiveActiveSpoolId) { Task { await loadSpoolmanSpools() } }
    }

    private func loadSpoolmanSpools() async {
        guard usesSpoolman, let svc = SpoolmanService(rawHost: spoolmanURL) else { return }
        if let list = try? await svc.spools(includeArchived: false) {
            await MainActor.run { self.spoolmanSpools = list }
        }
    }
}

// MARK: - Preheat presets (single-nozzle)
struct PreheatPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var nozzle: Int
    var bed: Int
    // Optional so presets saved before colours existed still decode.
    var colorHex: String? = nil

    // Tolerant decoding — a field added later must not wipe saved presets.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name   = try c.decode(String.self, forKey: .name)
        nozzle = try c.decodeIfPresent(Int.self, forKey: .nozzle) ?? 0
        bed    = try c.decodeIfPresent(Int.self, forKey: .bed) ?? 0
        id     = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
    }

    init(id: UUID = UUID(), name: String, nozzle: Int, bed: Int, colorHex: String? = nil) {
        self.id = id; self.name = name; self.nozzle = nozzle
        self.bed = bed; self.colorHex = colorHex
    }
}

struct PreheatIdxBox: Identifiable { let id: Int }

// A tile of tappable preheat presets. Tap = apply (nozzle + bed). Long-press a
// preset → context menu → edit its material name and temperatures. Presets are
// stored per printer.
// Klipper's speed and flow factors (M220 / M221) as their own tile (every
// printer) — they used to be the bottom row of the status tile.
struct SpeedFlowTileView: View {
    @ObservedObject var printer: PrinterService
    /// Narrow tile (half on a phone-wide page, or a third): Tempo above Flow.
    /// Wider: both side by side in one row — the full-width tile used to stack
    /// them with a preset row in between and came out far too tall.
    var compact: Bool = false
    @AppStorage("app_language") private var appLanguage: String = "en"
    // Slider position while the finger is down; sent on release so the
    // printer isn't flooded with M220s on every pixel.
    @State private var speedDrag: Double? = nil
    @State private var flowDrag: Double? = nil

    private let speedPresets: [Int] = [50, 75, 100, 150, 200]
    private let flowPresets: [Int] = [90, 95, 100, 105, 110]

    /// Typing a value: which factor, and the text field's content.
    private enum Entry: Identifiable { case speed, flow; var id: Self { self } }
    @State private var entry: Entry? = nil
    @State private var entryText = ""

    private func applyEntry() {
        guard let e = entry, let pct = Int(entryText.trimmingCharacters(in: .whitespaces)) else { return }
        let v = Double(pct) / 100
        switch e {
        case .speed: printer.setSpeedFactor(min(max(v, 0.5), 3.0))
        case .flow:  printer.setExtrudeFactor(min(max(v, 0.5), 1.5))
        }
    }

    @ViewBuilder
    private func factorRow(label: String, icon: String, color: Color, value: Double,
                           range: ClosedRange<Double>, step: Double, drag: Binding<Double?>, presets: [Int],
                           entryKind: Entry,
                           set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                // Tap the value for the presets (they had a row of their own)
                // or to type a value.
                Menu {
                    ForEach(presets, id: \.self) { p in
                        Button("\(p) %") { haptic(.light); set(Double(p) / 100) }
                    }
                    Divider()
                    Button {
                        entryText = "\(Int((value * 100).rounded()))"
                        entry = entryKind
                    } label: {
                        Label(lz(en: "Enter…", de: "Eingeben…", fr: "Saisir…", es: "Introducir…", pt: "Inserir…", it: "Inserisci…", zh: "输入…", tr: "Gir…", ru: "Ввести…", pl: "Wpisz…"), systemImage: "keyboard")
                    }
                } label: {
                    Text("\(Int(((drag.wrappedValue ?? value) * 100).rounded())) %")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                        .animation(.easeInOut(duration: 0.2), value: value)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                Button { haptic(.light); set(value - step) } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundColor(color)
                }.buttonStyle(.plain)
                Slider(value: Binding(get: { drag.wrappedValue ?? value },
                                      set: { drag.wrappedValue = $0 }),
                       in: range, step: 0.01,
                       onEditingChanged: { editing in
                           if !editing, let v = drag.wrappedValue { set(v); drag.wrappedValue = nil }
                       })
                    .tint(color)
                    .animation(.easeInOut(duration: 0.2), value: value)
                Button { haptic(.light); set(value + step) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundColor(color)
                }.buttonStyle(.plain)
            }
        }
    }

    private var speedRow: some View {
        factorRow(label: lz(en: "Speed", de: "Tempo", fr: "Vitesse", es: "Veloc.", pt: "Veloc.", it: "Velocità", zh: "速度", tr: "Hız", ru: "Скорость", pl: "Prędkość"),
                  icon: "speedometer", color: .blue, value: printer.speedFactor,
                  range: 0.5...2.0, step: 0.05, drag: $speedDrag, presets: speedPresets, entryKind: .speed) { printer.setSpeedFactor($0) }
    }

    private var flowRow: some View {
        factorRow(label: lz(en: "Flow", de: "Flow", fr: "Débit", es: "Flujo", pt: "Fluxo", it: "Flusso", zh: "流量", tr: "Akış", ru: "Поток", pl: "Przepływ"),
                  icon: "drop.fill", color: .teal, value: printer.extrudeFactor,
                  // Flow is fine-tuned: 1 % per tap.
                  range: 0.5...1.5, step: 0.01, drag: $flowDrag, presets: flowPresets, entryKind: .flow) { printer.setExtrudeFactor($0) }
    }

    var body: some View {
        DashboardView_glassCardShell {
            VStack(alignment: .leading, spacing: 12) {
                Text(lz(en: "Speed & Flow", de: "Tempo & Flow", fr: "Vitesse & Débit", es: "Velocidad y flujo", pt: "Velocidade e fluxo", it: "Velocità e flusso", zh: "速度与流量", tr: "Hız ve Akış", ru: "Скорость и поток", pl: "Prędkość i przepływ"))
                    .font(.caption).fontWeight(.semibold)
                    .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                if compact {
                    speedRow.frame(maxHeight: .infinity)
                    flowRow.frame(maxHeight: .infinity)
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        speedRow
                        Divider().frame(height: 44)
                        flowRow
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .disabled(printer.isViaLiveActivity)
        .alert(entry == .flow ? "Flow" : lz(en: "Speed", de: "Tempo", fr: "Vitesse", es: "Velocidad", pt: "Velocidade", it: "Velocità", zh: "速度", tr: "Hız", ru: "Скорость", pl: "Prędkość"),
               isPresented: Binding(get: { entry != nil }, set: { if !$0 { entry = nil } })) {
            TextField("%", text: $entryText).keyboardType(.numberPad)
            Button(lz(en: "Set", de: "Setzen", fr: "Définir", es: "Establecer", pt: "Definir", it: "Imposta", zh: "设置", tr: "Ayarla", ru: "Задать", pl: "Ustaw")) { applyEntry(); entry = nil }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) { entry = nil }
        } message: {
            Text(entry == .flow
                 ? lz(en: "Flow in percent (50–150).", de: "Flow in Prozent (50–150).", fr: "Débit en pour cent (50–150).", es: "Flujo en porcentaje (50–150).", pt: "Fluxo em percentagem (50–150).", it: "Flusso in percentuale (50–150).", zh: "流量百分比（50–150）。", tr: "Yüzde olarak akış (50–150).", ru: "Поток в процентах (50–150).", pl: "Przepływ w procentach (50–150).")
                 : lz(en: "Speed in percent (50–300).", de: "Tempo in Prozent (50–300).", fr: "Vitesse en pour cent (50–300).", es: "Velocidad en porcentaje (50–300).", pt: "Velocidade em percentagem (50–300).", it: "Velocità in percentuale (50–300).", zh: "速度百分比（50–300）。", tr: "Yüzde olarak hız (50–300).", ru: "Скорость в процентах (50–300).", pl: "Prędkość w procentach (50–300)."))
        }
    }
}

struct PreheatTileView: View {
    @ObservedObject var printer: PrinterService
    @State private var presets: [PreheatPreset] = PreheatTileView.defaults
    @State private var editing: PreheatIdxBox? = nil

    static let defaults: [PreheatPreset] = [
        PreheatPreset(name: "PLA",  nozzle: 210, bed: 60,  colorHex: "fd7043"),
        PreheatPreset(name: "PETG", nozzle: 240, bed: 70,  colorHex: "26a69a"),
        PreheatPreset(name: "ABS",  nozzle: 250, bed: 100, colorHex: "ab47bc"),
    ]
    private var storeKey: String { "preheat_presets_\(printer.name)" }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let arr = try? JSONDecoder().decode([PreheatPreset].self, from: data), !arr.isEmpty {
            presets = arr
        }
    }
    private func save() {
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: storeKey) }
    }
    private func apply(_ p: PreheatPreset) {
        printer.setExtruderTemp(extruder: 0, target: Double(p.nozzle))
        printer.setBedTemp(target: Double(p.bed))
    }

    // Same visual weight & metrics as the Statistics tile's statCard.
    @ViewBuilder
    private func presetCard(icon: String, value: String, label: String, gradient: [Color]) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: gradient.map { $0.opacity(0.22) },
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(LinearGradient(colors: gradient.map { $0.opacity(0.5) },
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                    Spacer()
                }
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    // White on the light pastel card was hard to read.
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(10)
        }
    }

    // Colour of a preset — falls back per index for presets saved before
    // colours existed.
    static let fallbackHexes = ["fd7043", "26a69a", "ab47bc"]
    private func presetHex(_ i: Int) -> String {
        presets[safe: i]?.colorHex ?? PreheatTileView.fallbackHexes[i % PreheatTileView.fallbackHexes.count]
    }

    @ViewBuilder private func presetPill(_ i: Int) -> some View {
        let c = Color(hex: presetHex(i)) ?? .orange
        Button(action: { haptic(); apply(presets[i]) }) {
            presetCard(icon: "flame.fill",
                       value: presets[i].name,
                       label: "\(presets[i].nozzle)° · \(presets[i].bed)°",
                       gradient: [c, c.opacity(0.55)])
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { editing = PreheatIdxBox(id: i) } label: {
                Label(lz(en: "Edit", de: "Bearbeiten", fr: "Modifier", es: "Editar", pt: "Editar", it: "Modifica", zh: "编辑", tr: "Düzenle", ru: "Изменить", pl: "Edytuj"), systemImage: "pencil")
            }
        }
    }

    @ViewBuilder private var coolPill: some View {
        Button(action: { haptic(); printer.setExtruderTemp(extruder: 0, target: 0); printer.setBedTemp(target: 0) }) {
            presetCard(icon: "snowflake",
                       value: lz(en: "Off", de: "Aus", fr: "Arrêt", es: "Apagar", pt: "Desligar", it: "Spegni", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."),
                       label: lz(en: "Heaters off", de: "Heizung aus", fr: "Chauffe arrêtée", es: "Sin calor", pt: "Sem aquecer", it: "Riscald. off", zh: "关闭加热", tr: "Isıtıcılar kapalı", ru: "Нагрев выключен", pl: "Grzałki wyłączone"),
                       gradient: [Color(hex: "4facfe") ?? .blue, Color(hex: "00f2fe") ?? .cyan])
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        DashboardView_glassCardShell {
            VStack(alignment: .leading, spacing: 12) {
                Text(lz(en: "Preheat", de: "Vorheizen", fr: "Préchauffage", es: "Precalentar", pt: "Pré-aquecer", it: "Preriscalda", zh: "预热", tr: "Ön ısıtma", ru: "Преднагрев", pl: "Podgrzej"))
                    .font(.caption).fontWeight(.semibold)
                    .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                // Fixed HStack rows (not a LazyVGrid, which reserves extra height
                // and left an uneven gap at the bottom).
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if presets.indices.contains(0) { presetPill(0) }
                        if presets.indices.contains(1) { presetPill(1) }
                    }
                    HStack(spacing: 10) {
                        if presets.indices.contains(2) { presetPill(2) }
                        coolPill
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .onAppear { load() }
        .sheet(item: $editing) { box in
            PreheatEditSheet(preset: presets[box.id], fallbackHex: presetHex(box.id)) { updated in
                presets[box.id] = updated
                save()
                editing = nil
            }
        }
    }
}

// Edit one preset: free material name + nozzle/bed temperatures.
struct PreheatEditSheet: View {
    @State var preset: PreheatPreset
    var fallbackHex: String = "fd7043"
    var onSave: (PreheatPreset) -> Void
    @Environment(\.dismiss) private var dismiss

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(hex: preset.colorHex ?? fallbackHex) ?? .orange },
            set: { preset.colorHex = $0.hexString }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(lz(en: "Material", de: "Material", fr: "Matériau", es: "Material", pt: "Material", it: "Materiale", zh: "材料", tr: "Malzeme", ru: "Материал", pl: "Materiał"))) {
                    TextField(lz(en: "Name", de: "Name", fr: "Nom", es: "Nombre", pt: "Nome", it: "Nome", zh: "名称", tr: "Ad", ru: "Название", pl: "Nazwa"), text: $preset.name)
                    ColorPicker(selection: colorBinding, supportsOpacity: false) {
                        HStack {
                            Image(systemName: "paintpalette.fill").foregroundColor(.pink)
                            Text(lz(en: "Colour", de: "Farbe", fr: "Couleur", es: "Color", pt: "Cor", it: "Colore", zh: "颜色", tr: "Renk", ru: "Цвет", pl: "Kolor"))
                        }
                    }
                }
                Section(header: Text(lz(en: "Temperatures", de: "Temperaturen", fr: "Températures", es: "Temperaturas", pt: "Temperaturas", it: "Temperature", zh: "温度", tr: "Sıcaklıklar", ru: "Температуры", pl: "Temperatury"))) {
                    Stepper(value: $preset.nozzle, in: 0...350, step: 5) {
                        HStack { Image(systemName: "flame.fill").foregroundColor(.orange)
                            Text(lz(en: "Nozzle", de: "Düse", fr: "Buse", es: "Boquilla", pt: "Bico", it: "Ugello", zh: "喷嘴", tr: "Nozul", ru: "Сопло", pl: "Dysza"))
                            Spacer(); Text("\(preset.nozzle) °C").foregroundColor(.secondary) }
                    }
                    Stepper(value: $preset.bed, in: 0...150, step: 5) {
                        HStack { Image(systemName: "square.stack.3d.up.fill").foregroundColor(.red)
                            Text(lz(en: "Bed", de: "Bett", fr: "Plateau", es: "Cama", pt: "Mesa", it: "Piano", zh: "热床", tr: "Tabla", ru: "Стол", pl: "Stół"))
                            Spacer(); Text("\(preset.bed) °C").foregroundColor(.secondary) }
                    }
                }
            }
            .navigationTitle(lz(en: "Edit Preset", de: "Preset bearbeiten", fr: "Modifier le préréglage", es: "Editar preajuste", pt: "Editar predefinição", it: "Modifica preset", zh: "编辑预设", tr: "Ön ayarı düzenle", ru: "Изменить пресет", pl: "Edytuj preset"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Save", de: "Speichern", fr: "Enregistrer", es: "Guardar", pt: "Salvar", it: "Salva", zh: "保存", tr: "Kaydet", ru: "Сохранить", pl: "Zapisz")) { onSave(preset); dismiss() }
                }
            }
        }
    }
}

// Same chrome as the dashboard's glassCard, usable from standalone tile views.
struct DashboardView_glassCardShell<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16).fill(.thinMaterial)
            RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
            RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            content().padding(14)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Temperature Sparkline
struct TempSparklineView: View {
    let extruderHistories: [[Double]]   // one array per head; single-nozzle only uses [0]
    let bedHistory: [Double]
    var extruderColors: [Color] = [.orange, .red, .green, .teal]

    var body: some View {
        GeometryReader { geo in
            let allVals = extruderHistories.flatMap { $0 } + bedHistory
            if allVals.count >= 4 {
                let minV = (allVals.min() ?? 0) - 2
                let maxV = (allVals.max() ?? 1) + 2
                let range = max(maxV - minV, 1)
                ZStack {
                    // Bed (blue, drawn first so extruder lines sit on top)
                    sparkPath(values: bedHistory, geo: geo, minV: minV, range: range)
                        .stroke(Color.blue.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    // One line per extruder head, colored by loaded filament
                    ForEach(extruderHistories.indices, id: \.self) { i in
                        if extruderHistories[i].count >= 2 {
                            let color = extruderColors[safe: i] ?? .orange
                            sparkPath(values: extruderHistories[i], geo: geo, minV: minV, range: range)
                                .stroke(color.opacity(0.9),
                                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
            }
        }
    }

    private func sparkPath(values: [Double], geo: GeometryProxy, minV: Double, range: Double) -> Path {
        guard values.count >= 2 else { return Path() }
        let step = geo.size.width / CGFloat(values.count - 1)
        return Path { p in
            for (i, v) in values.enumerated() {
                let pt = CGPoint(
                    x: CGFloat(i) * step,
                    y: geo.size.height - CGFloat((v - minV) / range) * geo.size.height
                )
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
        }
    }
}

// MARK: - Dashboard Tile
enum DashboardTile: String, CaseIterable, Identifiable {
    case webcam, webcam2, status, screen, extruder, bed, chamber, preheat, filament, spools, cleaning, calibration, stats, smartPlug, activeSpool, energyCost, speed, hardware, zOffset
    var id: String { rawValue }
    var label: String {
        switch self {
        case .webcam: return "Webcam"
        case .webcam2: return "Webcam 2"
        case .status: return lz(en: "Status & Control", de: "Status & Steuerung", fr: "Statut & Contrôle", es: "Estado & Control", pt: "Status e Controle", it: "Stato e Controllo", zh: "状态与控制", tr: "Durum ve Kontrol", ru: "Статус и управление", pl: "Status i sterowanie")
        case .screen: return lz(en: "Printer Screen", de: "Druckerbildschirm", fr: "Écran Imprimante", es: "Pantalla Impresora", pt: "Tela da Impressora", it: "Schermo della stampante", zh: "打印机屏幕", tr: "Yazıcı Ekranı", ru: "Экран принтера", pl: "Ekran drukarki")
        case .extruder: return "Extruder"
        case .bed: return lz(en: "Heated Bed", de: "Heizbett", fr: "Plateau chauffant", es: "Cama caliente", pt: "Mesa aquecida", it: "Piano riscaldato", zh: "热床", tr: "Isıtmalı Tabla", ru: "Нагреваемый стол", pl: "Podgrzewany stół")
        case .chamber: return lz(en: "Chamber", de: "Bauraum", fr: "Enceinte", es: "Cámara", pt: "Câmara", it: "Camera", zh: "腔体", tr: "Hazne", ru: "Камера", pl: "Komora")
        case .preheat: return lz(en: "Preheat", de: "Vorheizen", fr: "Préchauffage", es: "Precalentar", pt: "Pré-aquecer", it: "Preriscalda", zh: "预热", tr: "Ön ısıtma", ru: "Преднагрев", pl: "Podgrzej")
        case .filament: return lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament")
        case .spools: return lz(en: "Spools", de: "Spulen", fr: "Bobines", es: "Bobinas", pt: "Bobinas", it: "Bobine", zh: "料盘", tr: "Makaralar", ru: "Катушки", pl: "Szpule")
        case .cleaning: return lz(en: "Nozzle Cleaning", de: "Düsen Reinigung", fr: "Nettoyage Buse", es: "Limpieza Boquilla", pt: "Limpeza do Bico", it: "Pulizia Ugello", zh: "喷嘴清洁", tr: "Nozul Temizleme", ru: "Очистка сопла", pl: "Czyszczenie dyszy")
        case .calibration: return lz(en: "Calibration", de: "Kalibrierung", fr: "Calibration", es: "Calibración", pt: "Calibração", it: "Calibrazione", zh: "校准", tr: "Kalibrasyon", ru: "Калибровка", pl: "Kalibracja")
        case .stats: return lz(en: "Statistics", de: "Statistiken", fr: "Statistiques", es: "Estadísticas", pt: "Estatísticas", it: "Statistiche", zh: "统计", tr: "İstatistikler", ru: "Статистика", pl: "Statystyki")
        case .smartPlug: return lz(en: "Smart Plug", de: "Smart-Steckdose", fr: "Prise intelligente", es: "Enchufe inteligente", pt: "Tomada Inteligente", it: "Presa Intelligente", zh: "智能插座", tr: "Akıllı Priz", ru: "Умная розетка", pl: "Inteligentne gniazdko")
        case .activeSpool: return lz(en: "Active Spool", de: "Aktive Spule", fr: "Bobine active", es: "Bobina activa", pt: "Bobina ativa", it: "Bobina attiva", zh: "当前料盘", tr: "Aktif makara", ru: "Активная катушка", pl: "Aktywna szpula")
        case .energyCost: return lz(en: "Last Print Cost", de: "Kosten letzter Druck", fr: "Coût dernière impression", es: "Coste última impresión", pt: "Custo da última impressão", it: "Costo ultima stampa", zh: "上次打印费用", tr: "Son baskı maliyeti", ru: "Стоимость последней печати", pl: "Koszt ostatniego druku")
        case .speed: return lz(en: "Speed & Flow", de: "Tempo & Flow", fr: "Vitesse & Débit", es: "Velocidad y flujo", pt: "Velocidade e fluxo", it: "Velocità e flusso", zh: "速度与流量", tr: "Hız ve Akış", ru: "Скорость и поток", pl: "Prędkość i przepływ")
        case .zOffset: return "Z-Offset"
        case .hardware: return lz(en: "Steppers & Electronics", de: "Stepper & Elektronik", fr: "Moteurs pas à pas & Électronique", es: "Motores paso a paso y electrónica", pt: "Motores de passo e eletrônica", it: "Motori passo-passo ed elettronica", zh: "步进电机与电子", tr: "Step Motorlar ve Elektronik", ru: "Моторы и электроника", pl: "Silniki i elektronika")
        }
    }
    var icon: String {
        switch self {
        case .webcam: return "video.fill"
        case .webcam2: return "web.camera.fill"
        case .status: return "play.circle.fill"
        case .screen: return "display"
        case .extruder: return "thermometer"
        case .bed: return "square.stack.3d.up.fill"
        case .chamber: return "cube.transparent.fill"
        case .preheat: return "thermometer.sun.fill"
        case .filament: return "arrow.2.squarepath"
        case .spools: return "cylinder.split.1x2.fill"
        case .cleaning: return "paintbrush.fill"
        case .calibration: return "slider.horizontal.3"
        case .stats: return "chart.bar.fill"
        case .smartPlug: return "powerplug.fill"
        case .activeSpool: return "smallcircle.filled.circle"
        case .energyCost: return "eurosign.circle.fill"
        case .speed: return "speedometer"
        case .hardware: return "thermometer.medium"
        case .zOffset: return "arrow.up.and.down"
        }
    }
}

// MARK: - Tile Editor View
struct TileEditorView: View {
    @Binding var tileOrderString: String
    @AppStorage("hidden_tiles") private var hiddenTilesString: String = ""
    @Environment(\.dismiss) var dismiss
    @State private var items: [DashboardItem]
    let printerType: PrinterConfig.PrinterType
    let groups: [CustomCommandGroup]

    private static func staticItems(for printerType: PrinterConfig.PrinterType) -> [DashboardItem] {
        let singleNozzleHidden: Set<DashboardTile> = [.screen, .filament, .spools, .cleaning]
        return DashboardTile.allCases
            .filter { printerType == .singleNozzle ? !singleNozzleHidden.contains($0) : ($0 != .cleaning && $0 != .zOffset) }
            .map { .tile($0) }
    }

    init(tileOrderString: Binding<String>, printerType: PrinterConfig.PrinterType = .snapmakerU1, groups: [CustomCommandGroup] = []) {
        self._tileOrderString = tileOrderString
        self.printerType = printerType
        self.groups = groups
        let availableStatic = Self.staticItems(for: printerType)
        let groupItems = groups.map { DashboardItem.group($0.id) }
        let allAvailable = availableStatic + groupItems
        let saved = tileOrderString.wrappedValue.split(separator: ",")
            .map { String($0) }
            .compactMap { rawID -> DashboardItem? in
                // legacy "customCommands" → default group
                let id = rawID == "customCommands" ? "cg_default" : rawID
                return allAvailable.first { $0.rawID == id }
            }
        let missing = allAvailable.filter { a in !saved.contains(where: { $0.rawID == a.rawID }) }
        self._items = State(initialValue: saved + missing)
    }

    var hiddenSet: Set<String> { Set(hiddenTilesString.split(separator: ",").map(String.init)) }

    func label(for item: DashboardItem) -> String {
        if let t = item.asStaticTile { return t.label }
        if let gid = item.customGroupID {
            let title = groups.first { $0.id == gid }?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return title.isEmpty ? lz(en: "My Commands", de: "Eigene Befehle", fr: "Mes commandes", es: "Mis comandos", pt: "Meus Comandos", it: "I miei comandi", zh: "我的命令", tr: "Komutlarım", ru: "Мои команды", pl: "Moje polecenia") : title
        }
        return item.rawID
    }
    func icon(for item: DashboardItem) -> String {
        item.asStaticTile?.icon ?? "terminal.fill"
    }
    func toggleHidden(_ item: DashboardItem) {
        var set = hiddenSet
        if set.contains(item.rawID) { set.remove(item.rawID) } else { set.insert(item.rawID) }
        hiddenTilesString = set.joined(separator: ",")
    }

    var body: some View {
        NavigationView {
            List {
                ForEach(items) { item in
                    let hidden = hiddenSet.contains(item.rawID)
                    HStack(spacing: 12) {
                        Image(systemName: icon(for: item))
                            .foregroundColor(hidden ? .secondary : (item.customGroupID != nil ? .purple : .blue))
                            .frame(width: 28)
                        Text(label(for: item))
                            .foregroundColor(hidden ? .secondary : .primary)
                        Spacer()
                        Button(action: { toggleHidden(item) }) {
                            Image(systemName: hidden ? "eye.slash" : "eye")
                                .foregroundColor(hidden ? .secondary : .blue)
                                .font(.system(size: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .onMove { from, to in
                    items.move(fromOffsets: from, toOffset: to)
                    tileOrderString = items.map(\.rawID).joined(separator: ",")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(lz(en: "Customize Tiles", de: "Kacheln anpassen", fr: "Personnaliser", es: "Personalizar", pt: "Personalizar Blocos", it: "Personalizza Riquadri", zh: "自定义卡片", tr: "Kutucukları Özelleştir", ru: "Настроить плитки", pl: "Dostosuj kafelki"))
            .navigationBarItems(trailing: Button(lz(en: "Done", de: "Fertig", fr: "Terminé", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() })
        }
    }
}

// MARK: - Fan Slider Sheet
struct FanSliderSheet: View {
    let title: String
    let currentValue: Double
    let onSet: (Double) -> Void
    @Environment(\.dismiss) var dismiss
    @State private var value: Double

    init(title: String, currentValue: Double, onSet: @escaping (Double) -> Void) {
        self.title = title
        self.currentValue = currentValue
        self.onSet = onSet
        self._value = State(initialValue: currentValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: 36, height: 5)
                .padding(.top, 12)
                .padding(.bottom, 20)

            Text(title)
                .font(.subheadline).fontWeight(.semibold)
                .foregroundColor(.secondary)
                .textCase(.uppercase).tracking(1)

            Text("\(Int(value * 100))%")
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.08), value: Int(value * 100))
                .padding(.vertical, 16)

            HStack(spacing: 14) {
                Image(systemName: "fan")
                    .font(.system(size: 13)).foregroundColor(.secondary)
                Slider(value: $value, in: 0...1)
                    .tint(.blue)
                Image(systemName: "fan.fill")
                    .font(.system(size: 22)).foregroundColor(.blue)
            }
            .padding(.horizontal, 24)

            HStack(spacing: 12) {
                Button(action: {
                    withAnimation { value = 0 }
                    onSet(0)
                    dismiss()
                }) {
                    Text(lz(en: "Off", de: "Aus", fr: "Éteindre", es: "Apagar", pt: "Desligar", it: "Spegni", zh: "关闭", tr: "Kapalı", ru: "Выкл.", pl: "Wył."))
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                }
                .buttonStyle(.plain)

                Button(action: {
                    onSet(value)
                    dismiss()
                }) {
                    Text(lz(en: "Set", de: "Setzen", fr: "Définir", es: "Establecer", pt: "Definir", it: "Imposta", zh: "设置", tr: "Ayarla", ru: "Задать", pl: "Ustaw"))
                        .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color.blue).cornerRadius(14)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            Spacer()
        }
        .presentationDetents([.height(330)])
        .presentationDragIndicator(.hidden)
    }
}

struct DashScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
/// Phone on its side: the system tab bar steps aside for `RootSideRail`.
struct LandscapeTabBarHidden: ViewModifier {
    /// The system's side margin on a phone on its side (same on both sides).
    @MainActor static var systemSideInset: CGFloat {
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return max(w?.safeAreaInsets.left ?? 0, w?.safeAreaInsets.right ?? 0)
    }
    /// Lists (NFC, Spoolman, Slicer, Settings): the side insets are dropped
    /// and laid out here — room for the rail, and only the camera side kept
    /// clear. (The printer pages do the same in PrintControlView.)
    var lists = false
    /// The page's right margin when it isn't the grouped grey
    /// (NFC: its form column is white up to that edge).
    var trailingFill: Color? = nil
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject private var side = LandscapeSide.shared
    /// iPhone Duo standing on its outer display: the printer page is a
    /// full-screen monitor — no tab bar either.
    @ObservedObject private var duo = DuoState.shared
    func body(content: Content) -> some View {
        let land = side.phoneLandscape
        let fit = land && lists
        content
            // Lists keep a fixed, narrow side margin — the list view otherwise
            // added the island's room on BOTH sides and a readable-width inset.
            // On its side the height is short: the title bar slides away while
            // scrolling down and comes back when scrolling up (as in Safari).
            .background { BarsOnSwipe(enabled: fit, islandOnLeft: side.islandOnLeft).frame(width: 0, height: 0) }
            .toolbar(land || (duo.standing && !lists) ? .hidden : .automatic, for: .tabBar)
            // Lists stay inside the safe area (ignoring it made the list cells
            // indent their text by the island's room on the far side); only
            // what the app rail needs beyond the system margin is added.

            .background {
                if fit {
                    HStack(spacing: 0) {
                        Color(.systemGroupedBackground)
                        // The page's own right margin; the rail stands on the grouped grey.
                        if let trailingFill {
                            trailingFill.frame(width: 120)
                            Color(.systemGroupedBackground).frame(width: LandscapeMetrics.contentTrailing(side.islandOnLeft))
                        }
                    }
                    .ignoresSafeArea()
                }
            }
    }
}

/// Sets `hidesBarsOnSwipe` on the navigation controller around it — the
/// title bar hides while the content is swiped up. Switched off again (and
/// the bar shown) when the phone stands upright.
private struct BarsOnSwipe: UIViewRepresentable {
    let enabled: Bool
    let islandOnLeft: Bool
    final class Coordinator { var applied = false }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ v: UIView, context: Context) {
        // Only what this switched on is undone — screens that never used it
        // (the printer pages, which hide their bar themselves; the Duo, which
        // sets its own side insets) are left alone.
        let c = context.coordinator
        guard enabled || c.applied else { return }
        c.applied = enabled
        DispatchQueue.main.async {
            let sys = v.window?.safeAreaInsets ?? .zero
            for nav in Self.navigationControllers(around: v) {
                if nav.hidesBarsOnSwipe != enabled { nav.hidesBarsOnSwipe = enabled }
                if !enabled, nav.isNavigationBarHidden { nav.setNavigationBarHidden(false, animated: true) }
                // Side room: the system keeps the island's width on BOTH sides
                // of a phone on its side. The island-free side gets none; the
                // side with the app rail exactly what the rail needs.
                var add = nav.additionalSafeAreaInsets
                add.left = 0
                add.right = enabled ? LandscapeMetrics.contentTrailing(islandOnLeft) - sys.right : 0
                if add != nav.additionalSafeAreaInsets {
                    nav.additionalSafeAreaInsets = add
                    nav.view.setNeedsLayout()
                }
                // A negative inset is taken by the pages, not by the
                // navigation controller itself.
                let freeLeft: CGFloat = enabled && !islandOnLeft ? -sys.left : 0
                for page in nav.viewControllers where page.additionalSafeAreaInsets.left != freeLeft {
                    page.additionalSafeAreaInsets.left = freeLeft
                    page.view.setNeedsLayout()
                }
            }
        }
    }
    /// The navigation controller(s) of this tab: up the responder chain to the
    /// tab's controller, then down to every navigation controller in it.
    private static func navigationControllers(around v: UIView) -> [UINavigationController] {
        var r: UIResponder? = v
        var top: UIViewController?
        while let next = r?.next {
            if let vc = next as? UIViewController {
                top = vc
                if vc.parent is UITabBarController || vc.parent == nil { break }
            }
            r = next
        }
        func walk(_ vc: UIViewController) -> [UINavigationController] {
            (vc as? UINavigationController).map { [$0] } ?? [] + vc.children.flatMap(walk)
        }
        return top.map(walk) ?? []
    }
}

/// Phone on its side: which side the camera cut-out (Dynamic Island) is on.
/// Only that side keeps its clearance — the other one is used to the edge.
final class LandscapeSide: ObservableObject {
    static let shared = LandscapeSide()
    @Published var islandOnLeft = true
    /// A phone (not the Duo) whose window is wider than tall. Taken from the
    /// window's size (ContentView), not the size class: that one flips before
    /// the turn starts, and the landscape layout was drawn into the upright
    /// window for a moment — tiles on top of each other, black gaps.
    @Published private(set) var phoneLandscape = false
    /// An iPad window too narrow for every tab title in the floating tab
    /// bar at the top (11" upright): the last ones slid behind an arrow,
    /// Settings among them. Then Settings shows only its gear.
    @Published private(set) var padNarrow = false
    func setWindow(_ size: CGSize) {
        let v = size.width > size.height && UIDevice.current.userInterfaceIdiom == .phone && !DuoState.shared.isFoldable
        if v != phoneLandscape { phoneLandscape = v }
        let n = UIDevice.current.userInterfaceIdiom == .pad && size.width < 900
        if n != padNarrow { padNarrow = n }
    }
    private init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.update()
        }
        update()
    }
    private func update() {
        // Device turned left = its top (with the cut-out) on the left.
        switch UIDevice.current.orientation {
        case .landscapeLeft: if !islandOnLeft { islandOnLeft = true }
        case .landscapeRight: if islandOnLeft { islandOnLeft = false }
        default:
            let o = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.effectiveGeometry.interfaceOrientation
            if o == .landscapeRight, !islandOnLeft { islandOnLeft = true }
            if o == .landscapeLeft, islandOnLeft { islandOnLeft = false }
        }
    }
}

/// Where things sit on a phone on its side (points from the screen edges).
enum LandscapeMetrics {
    /// The app rail (tabs) on the right.
    static let appRailWidth: CGFloat = 72
    /// Its distance from the right screen edge.
    static func appRailX(_ islandLeft: Bool) -> CGFloat { islandLeft ? 16 : 56 }
    /// Where page content ends on the right.
    static func contentTrailing(_ islandLeft: Bool) -> CGFloat { appRailX(islandLeft) + appRailWidth + 8 }
    /// Gap left of the printer page's own rail (on the left).
    static func pageRailGap(_ islandLeft: Bool) -> CGFloat { islandLeft ? 54 : 14 }
    /// Lists: clear of the cut-out when it is on the left.
    static func listLeading(_ islandLeft: Bool) -> CGFloat { islandLeft ? 44 : 0 }
}

/// The app's tabs as an upright rail on the right (phone in landscape).
struct RootSideRail: View {
    struct Item: Identifiable { let tag: String; let title: String; let icon: String; var id: String { tag } }
    let items: [Item]
    @Binding var selection: String

    var body: some View {
        VStack(spacing: 2) {
            ForEach(items) { item in
                let on = selection == item.tag
                Button {
                    haptic(.light)
                    selection = item.tag
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon).font(.system(size: 18, weight: .semibold))
                        Text(item.title).font(.system(size: 9, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(on ? Color.accentColor : Color.primary)
                    .frame(width: 64, height: 46)
                    .background { if on { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.1)) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .modifier(RailGlass())
        .frame(maxHeight: .infinity)
    }
}

/// Liquid glass behind a vertical rail (phone in landscape), frosted before.
struct RailGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 26))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }
}

/// Liquid glass behind the Dashboard/Files/… bar (iOS 26), frosted before.
/// The page fades out under the title bar. On wider screens (iPhone Duo,
/// iPad) iOS draws the bar's edge hard — a lighter block with a seam that
/// stops short of a side status bar; soft blends it into the background.
struct SoftTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

struct TabBarGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // Not .interactive(): the interactive glass answers a touch itself
            // (the press bounce) and, tapped quickly, swallowed taps meant
            // for the segments inside — Dashboard ↔ Files did not switch.
            content.padding(3).glassEffect(.regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

/// Reports a scroll view's position (0 = at rest at the top) and when
/// scrolling stops — for the Dashboard/Files/… bar that slides with it.
struct ReportScroll: ViewModifier {
    var onScroll: ((CGFloat) -> Void)?
    var onIdle: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in onScroll?(y) }
            .onScrollPhaseChange { _, phase in if phase == .idle { onIdle?() } }
    }
}

struct HidePickerKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
}

struct WobbleModifier: ViewModifier {
    var active: Bool
    /// Per-tile phase offset so the tiles don't all swing in lockstep.
    private let offset: Double

    init(active: Bool, seed: Int = 0) {
        self.active = active
        offset = Double(abs(seed) % 100) / 100.0        // 0.0 … 0.99
    }

    // phaseAnimator instead of a repeatForever withAnimation on @State: the
    // old form re-armed on every onAppear (each reorder gives the tile a new
    // place in the grid) so animations stacked up, and the repeating
    // transaction leaked into unrelated layout changes — tiles twitched and
    // shot around while dragging. This loop is self-contained and identical
    // for every tile.
    func body(content: Content) -> some View {
        if active {
            content.phaseAnimator([false, true]) { view, phase in
                view.rotationEffect(.degrees(phase ? 1.1 : -1.1), anchor: .center)
            } animation: { _ in
                .easeInOut(duration: 0.14).delay(offset * 0.05)
            }
        } else {
            content
        }
    }
}

// MARK: - Confirmable Button (busy-check + confirmation dialog, used by calibration / filament / macros)
struct ConfirmableButton: View {
    let label: String
    let icon: String
    let color: Color
    let confirmTitle: String
    let confirmMessage: String
    let printer: PrinterService
    let action: () -> Void

    @State private var showConfirm = false
    @State private var showBusy = false

    var body: some View {
        Button {
            haptic()
            if printer.isBusy {
                showBusy = true
            } else {
                showConfirm = true
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .multilineTextAlignment(.center)
                    // Two lines: "Reinigen + Poop entsorgen" was cut off on one.
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [color, color.opacity(0.65)],
                                        startPoint: .top, endPoint: .bottom))
                    .shadow(color: color.opacity(0.4), radius: 6, x: 0, y: 3)
            )
        }
        .buttonStyle(.plain)
        .confirmationDialog(confirmTitle, isPresented: $showConfirm, titleVisibility: .visible) {
            Button(lz(en: "Start", de: "Starten", fr: "Lancer", es: "Iniciar", pt: "Iniciar", it: "Avvia", zh: "开始", tr: "Başlat", ru: "Начать", pl: "Start")) { action() }
            Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
        .alert(lz(en: "Printer busy", de: "Drucker beschäftigt", fr: "Imprimante occupée", es: "Impresora ocupada", pt: "Impressora ocupada", it: "Stampante occupata", zh: "打印机忙碌中", tr: "Yazıcı meşgul", ru: "Принтер занят", pl: "Drukarka zajęta"),
               isPresented: $showBusy) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(printer.printState == "printing"
                 ? lz(en: "A print is running. Available once the print is done.", de: "Ein Druck läuft. Nach dem Druck wieder verfügbar.", fr: "Une impression est en cours.", es: "Hay una impresión en curso.", pt: "Uma impressão está em andamento. Disponível assim que a impressão terminar.", it: "È in corso una stampa. Disponibile al termine della stampa.", zh: "打印正在进行中，打印完成后可用。", tr: "Bir baskı sürüyor. Baskı bitince kullanılabilir.", ru: "Идёт печать. Будет доступно после её завершения.", pl: "Trwa druk. Dostępne po jego zakończeniu.")
                 : lz(en: "A command is currently running. Please wait.", de: "Es läuft gerade ein Befehl. Bitte warte bis er abgeschlossen ist.", fr: "Une commande est en cours. Patientez.", es: "Un comando está en curso. Espere.", pt: "Um comando está em execução. Aguarde.", it: "È in esecuzione un comando. Attendere.", zh: "命令正在执行，请稍候。", tr: "Şu anda bir komut çalışıyor. Lütfen bekle.", ru: "Сейчас выполняется команда. Подождите.", pl: "Trwa wykonywanie polecenia. Poczekaj."))
        }
    }
}

// Convenience init for CustomCommand (used by custom macro tiles)
struct MacroButtonView: View {
    let cmd: CustomCommand
    let printer: PrinterService
    var body: some View {
        ConfirmableButton(
            label: cmd.name,
            icon: cmd.sfSymbol.isEmpty ? "terminal.fill" : cmd.sfSymbol,
            color: cmd.color,
            confirmTitle: cmd.name,
            confirmMessage: lz(en: "Run this command?", de: "Befehl ausführen?", fr: "Exécuter cette commande\u{00A0}?", es: "¿Ejecutar este comando?", pt: "Executar este comando?", it: "Eseguire questo comando?", zh: "执行此命令？", tr: "Bu komut çalıştırılsın mı?", ru: "Выполнить эту команду?", pl: "Wykonać to polecenie?"),
            printer: printer,
            action: { printer.sendGCode(cmd.gcode, checked: false) }
        )
    }
}

/// Tab title in the iPad's floating tab bar: just the symbol when the bar is
/// too narrow for all titles (see LandscapeSide.padNarrow). The bar ignores
/// label styles, so the title is left empty; VoiceOver still reads it.
struct PadTabLabel: View {
    let title: String
    let systemImage: String
    var iconOnly: Bool
    var body: some View {
        Label { Text(iconOnly ? "" : title) } icon: { Image(systemName: systemImage) }
            .accessibilityLabel(title)
    }
}
