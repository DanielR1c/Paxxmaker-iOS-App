import SwiftUI

// MARK: - Energy tracking (power cost per print)
// The measuring happens on the printer, inside the same daemon that handles
// Auto-Shutdown: a Tuya plug accepts only ONE connection at a time, so a second
// poller would lock the first one out. Each print's consumption is appended to
// a small JSON file that Moonraker serves, and the app reads it from there.

struct EnergyRecord: Identifiable, Decodable {
    var file: String
    var started: Int
    var ended: Int
    var seconds: Int
    var wh: Double
    var pricePerKWh: Double
    var currency: String
    var result: String
    /// Successful / failed wattage reads. 0 samples means the plug was never
    /// readable — the row then shows a warning instead of a silent 0.00.
    var samples: Int
    var failed: Int
    /// Filament, as measured by Klipper and weighed by the slicer's numbers.
    var filamentMm: Double
    var filamentG: Double
    var filamentType: String
    /// Slicer profile name(s) from the G-code ("Sunlu PLA+ Black"), one per
    /// tool separated by ";" — the fallback label when Spoolman knows nothing.
    var filamentName: String
    var filamentToolsG: [Double]?
    var filamentToolsMm: [Double]?
    /// Channel → FIRST Spoolman spool id seen feeding it during the print.
    var spools: [Int: Int]
    /// Channel → spool id → mm extruded from that spool. Carries a spool
    /// swapped mid-print, so both spools get charged at their own price.
    var spoolUsageMm: [Int: [Int: Double]]
    /// Spool id → description of every spool seen during the print.
    var spoolInfos: [Int: FilamentChannel]
    /// U1: what was loaded per channel when the print started.
    var channels: [FilamentChannel]
    /// U1: sliced tool index → channel really used (remapped at print start).
    var extruderMap: [Int]
    /// Priced once by the app and written back — so a later switch of the
    /// price source or a changed spool price never rewrites history.
    var filamentCost: Double?
    var filamentToolCosts: [Double?]?
    var priceSource: String?
    /// The tool → channel map the stored price was made with (newer records).
    var priceMap: [Int]?
    /// Per tool: where the price came from ("spoolman"/"slicer") and the
    /// price per kg that was applied — so the details can always say so.
    var toolSources: [String?]
    var toolPricesKg: [Double?]
    var toolParts: [[StoredPart]]
    struct StoredPart: Decodable, Hashable {
        var spool: Int; var share: Double; var source: String; var price_kg: Double; var cost: Double
    }
    /// What the slicer profile said the filament costs per kg (Orca/Prusa
    /// write `; filament_cost = …` per tool into the file), 0 = not set.
    var slicerPricesKg: [Double]
    /// Added afterwards by the app (the script was not running): power
    /// estimated, filament from the printer's job history.
    var estimated = false

    var id: Int { started }
    var noReadings: Bool { samples == 0 }
    var kwh: Double { wh / 1000 }
    /// Cost at the price that applied WHEN it was printed — recomputing old
    /// prints with today's price would quietly rewrite history.
    var cost: Double { kwh * pricePerKWh }

    enum CodingKeys: String, CodingKey {
        case file, started, ended, seconds, wh, result, samples, failed, spools
        case spoolUsageMm = "spool_usage_mm"
        case spoolInfos = "spool_infos"
        case pricePerKWh = "price_per_kwh"
        case filamentMm = "filament_mm"
        case filamentG = "filament_g"
        case filamentType = "filament_type"
        case filamentName = "filament_name"
        case filamentToolsG = "filament_tools_g"
        case filamentToolsMm = "filament_tools_mm"
        case channels = "filament_channels"
        case extruderMap = "extruder_map"
        case filamentCost = "filament_cost"
        case filamentToolCosts = "filament_tool_costs"
        case priceSource = "price_source"
        case priceMap = "filament_price_map"
        case toolSources = "filament_tool_sources"
        case toolPricesKg = "filament_tool_price_kg"
        case toolParts = "filament_tool_parts"
        case slicerPricesKg = "filament_slicer_price_kg"
        case currency
        case estimated
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        file = try c.decodeIfPresent(String.self, forKey: .file) ?? ""
        started = try c.decodeIfPresent(Int.self, forKey: .started) ?? 0
        ended = try c.decodeIfPresent(Int.self, forKey: .ended) ?? 0
        seconds = try c.decodeIfPresent(Int.self, forKey: .seconds) ?? 0
        wh = try c.decodeIfPresent(Double.self, forKey: .wh) ?? 0
        pricePerKWh = try c.decodeIfPresent(Double.self, forKey: .pricePerKWh) ?? 0
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "EUR"
        result = try c.decodeIfPresent(String.self, forKey: .result) ?? ""
        // Records from the first script version carry no counters; treat them
        // as "measured" so they don't all light up as faulty after an update.
        samples = try c.decodeIfPresent(Int.self, forKey: .samples) ?? 1
        failed = try c.decodeIfPresent(Int.self, forKey: .failed) ?? 0
        filamentMm = try c.decodeIfPresent(Double.self, forKey: .filamentMm) ?? 0
        filamentG = try c.decodeIfPresent(Double.self, forKey: .filamentG) ?? 0
        filamentType = try c.decodeIfPresent(String.self, forKey: .filamentType) ?? ""
        filamentName = try c.decodeIfPresent(String.self, forKey: .filamentName) ?? ""
        filamentToolsG = try c.decodeIfPresent([Double].self, forKey: .filamentToolsG)
        filamentToolsMm = try c.decodeIfPresent([Double].self, forKey: .filamentToolsMm)
        let sp = try c.decodeIfPresent([String: Int].self, forKey: .spools) ?? [:]
        spools = Dictionary(uniqueKeysWithValues: sp.compactMap { k, v in Int(k).map { ($0, v) } })
        let su = try c.decodeIfPresent([String: [String: Double]].self, forKey: .spoolUsageMm) ?? [:]
        spoolUsageMm = Dictionary(uniqueKeysWithValues: su.compactMap { k, v in
            Int(k).map { ($0, Dictionary(uniqueKeysWithValues: v.compactMap { k2, v2 in Int(k2).map { ($0, v2) } })) }
        })
        let si = try c.decodeIfPresent([String: FilamentChannel].self, forKey: .spoolInfos) ?? [:]
        spoolInfos = Dictionary(uniqueKeysWithValues: si.compactMap { k, v in Int(k).map { ($0, v) } })
        channels = try c.decodeIfPresent([FilamentChannel].self, forKey: .channels) ?? []
        extruderMap = try c.decodeIfPresent([Int].self, forKey: .extruderMap) ?? []
        filamentCost = try c.decodeIfPresent(Double.self, forKey: .filamentCost)
        filamentToolCosts = try c.decodeIfPresent([Double?].self, forKey: .filamentToolCosts)
        priceSource = try c.decodeIfPresent(String.self, forKey: .priceSource)
        priceMap = try c.decodeIfPresent([Int].self, forKey: .priceMap)
        toolSources = try c.decodeIfPresent([String?].self, forKey: .toolSources) ?? []
        toolPricesKg = try c.decodeIfPresent([Double?].self, forKey: .toolPricesKg) ?? []
        toolParts = try c.decodeIfPresent([[StoredPart]].self, forKey: .toolParts) ?? []
        slicerPricesKg = try c.decodeIfPresent([Double].self, forKey: .slicerPricesKg) ?? []
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
    }

    /// Grams per tool; a single-tool print is just its total.
    var gramsPerTool: [Double] {
        if let t = filamentToolsG, !t.isEmpty { return t }
        return filamentG > 0 ? [filamentG] : []
    }
    /// Metres per tool: from the slicer footer, otherwise the total split by
    /// each tool's share of the grams.
    func metres(forTool i: Int) -> Double {
        if let mm = filamentToolsMm, i < mm.count { return mm[i] / 1000 }
        let g = gramsPerTool
        guard i < g.count, filamentG > 0 else { return filamentMm / 1000 }
        return filamentMm / 1000 * g[i] / filamentG
    }
    /// The channel that really printed sliced tool `i`.
    func channel(forTool i: Int) -> Int { effectiveMap[safe: i] ?? i }

    /// Tool → channel as it really happened. The firmware's extruder_map_table
    /// does not always follow a reassignment on the printer's own "Filament
    /// Setup" screen (sliced for head 2, printed with head 1, table still
    /// 0,1,2,3). The daemon measures per channel what was extruded, so the
    /// tools are matched to the channels that really ran, by their amounts.
    var effectiveMap: [Int] { measuredMap ?? extruderMap }

    /// Sliced tool → the channel(s) that really printed it, from what the
    /// script measured per channel. A tool can run on SEVERAL heads: when a
    /// spool runs out, the U1 carries on with a head holding the same filament
    /// (head 4 → head 3 mid-print, both counted). Every used channel is given
    /// to one tool; the split whose sums fit the slicer's amounts best wins.
    var measuredGroups: [Int: [Int]]? {
        let toolMm: [Double] = (0..<gramsPerTool.count).map { metres(forTool: $0) * 1000 }
        let tools = toolMm.indices.filter { toolMm[$0] > 0 && $0 < 4 }
        let chanMm = spoolUsageMm.mapValues { $0.values.reduce(0, +) }
        let total = chanMm.values.reduce(0, +)
        let chans = chanMm.keys.filter { (0..<4).contains($0) && chanMm[$0]! > max(1, total * 0.005) }.sorted()
        guard !tools.isEmpty, chans.count >= tools.count, chans.count <= 4 else { return nil }
        // Every way to give each channel to a tool (at most 4^4 = 256).
        var best: [Int: [Int]] = [:], bestErr = Double.infinity
        let n = chans.count, k = tools.count
        var combo = [Int](repeating: 0, count: n)
        func tryCombo() {
            var groups: [Int: [Int]] = [:]
            for (ci, ti) in combo.enumerated() { groups[tools[ti], default: []].append(chans[ci]) }
            guard groups.count == k else { return }                 // every tool needs a head
            var err = 0.0
            for t in tools {
                let a = toolMm[t], b = (groups[t] ?? []).reduce(0) { $0 + (chanMm[$1] ?? 0) }
                err += abs(a - b) / max(a, b, 1)
            }
            // Same error: prefer keeping each tool on as few heads as possible.
            if err < bestErr - 1e-9 { bestErr = err; best = groups }
        }
        func walk(_ i: Int) {
            if i == n { tryCombo(); return }
            for t in 0..<k { combo[i] = t; walk(i + 1) }
        }
        walk(0)
        // Each tool has to agree roughly, otherwise trust the firmware's table.
        guard !best.isEmpty, bestErr / Double(k) < 0.35 else { return nil }
        return best.mapValues { g in g.sorted { (chanMm[$0] ?? 0) > (chanMm[$1] ?? 0) } }
    }

    /// One channel per tool (the one that printed most of it), as a full map.
    var measuredMap: [Int]? {
        guard let groups = measuredGroups else { return nil }
        var map = (0..<4).map { extruderMap[safe: $0] ?? $0 }
        for (t, g) in groups.sorted(by: { $0.key < $1.key }) {
            guard let ch = g.first, t < 4 else { continue }
            if let other = map.firstIndex(of: ch), other != t { map[other] = map[t] }
            map[t] = ch
        }
        return map
    }

    /// Every head that printed sliced tool `i` (most first).
    func channels(forTool i: Int) -> [Int] {
        measuredGroups?[i] ?? [channel(forTool: i)]
    }

    /// Which spools fed sliced tool `i`, with their share of its filament —
    /// over all heads it ran on. A single spool (or an older record) is one
    /// entry with share 1.
    func spoolShares(forTool i: Int) -> [(spool: Int?, share: Double)] {
        let chs = channels(forTool: i)
        var per: [Int: Double] = [:]
        for ch in chs { for (sid, mm) in spoolUsageMm[ch] ?? [:] { per[sid, default: 0] += mm } }
        let total = per.values.reduce(0, +)
        if total > 0 {
            return per.sorted { $0.value > $1.value }.map { (spool: $0.key == 0 ? nil : $0.key, share: $0.value / total) }
        }
        return [(spool: spools[chs.first ?? i], share: 1)]
    }
}

struct FilamentChannel: Decodable, Hashable {
    var type: String
    var vendor: String
    var color: String   // RRGGBB or ""
    /// Filled by the daemon from Spoolman when the channel had a spool:
    /// the filament's name, the spool id and source = "spoolman".
    var name: String = ""
    var spoolId: Int? = nil
    var source: String = ""
    var fromSpoolman: Bool { source == "spoolman" }
    /// "Sunlu PETG Schwarz" from Spoolman, else "Sunlu PETG" from the printer.
    var label: String {
        let parts = fromSpoolman && !name.isEmpty ? [vendor, name] : [vendor, type]
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }
    enum CodingKeys: String, CodingKey { case type, vendor, color, name, source, spoolId = "spool_id" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        vendor = try c.decodeIfPresent(String.self, forKey: .vendor) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        spoolId = try c.decodeIfPresent(Int.self, forKey: .spoolId)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
    }
    init(type: String, vendor: String, color: String) { self.type = type; self.vendor = vendor; self.color = color }
    /// The same channel described by a Spoolman spool (for records written
    /// before the daemon asked Spoolman itself).
    init(spool: SpoolmanSpool) {
        type = spool.filament.material ?? ""
        vendor = spool.filament.vendor?.name ?? ""
        color = String((spool.filament.color_hex ?? "").replacingOccurrences(of: "#", with: "").prefix(6))
        name = spool.filament.name ?? ""
        spoolId = spool.id
        source = "spoolman"
    }
    var swiftUIColor: Color? {
        guard color.count == 6, let v = UInt32(color, radix: 16) else { return nil }
        return Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// Puts a price on the grams. Spoolman knows what a spool cost; without it
/// (or for spools without a price) the app's own per-kg prices apply.
enum FilamentPricing {
    private static var spoolCache: [Int: SpoolmanSpool?] = [:]

    static func pricePerGram(spool: SpoolmanSpool) -> Double? {
        let price = spool.price ?? spool.filament.price
        let weight = spool.initial_weight ?? spool.filament.weight
        guard let price, let weight, weight > 0 else { return nil }
        return price / weight
    }

    static func spool(_ id: Int) async -> SpoolmanSpool? {
        if let cached = spoolCache[id] { return cached }
        // Only answers are kept: a failed lookup (Spoolman unreachable for a
        // moment) is asked again next time instead of counting as "no spool".
        guard let s = try? await SpoolmanConfig.service?.spool(id) else { return nil }
        spoolCache[id] = s
        return s
    }

    /// Which real source the user wants (settings → power costs). Global like
    /// the Spoolman connection itself; "spoolman" only makes sense with it on.
    static let sourceKey = "filament_price_source"
    static var useSpoolman: Bool {
        let v = UserDefaults.standard.string(forKey: sourceKey)
        return v == nil ? SpoolmanConfig.isEnabled : v == "spoolman"
    }

    /// One tool's pricing: nil cost = no real price found anywhere.
    struct ToolPrice {
        var cost: Double?
        var source: String?      // "spoolman" / "slicer"
        var pricePerKg: Double?
        /// Per spool when more than one fed the tool (spool swapped mid-print).
        var parts: [Part] = []
        /// Spoolman was chosen and the spool is known, but Spoolman did not
        /// answer — a fallback price then is only for now, never stored.
        var unreachable = false
        struct Part { var spool: Int?; var share: Double; var source: String?; var pricePerKg: Double?; var cost: Double?
                      var unreachable = false }
    }

    /// Real data only. Spoolman first when chosen, and if THAT spool has no
    /// price the slicer profile's figure from the file steps in for this
    /// head. Nothing is guessed — nil means "unknown".
    static func priceFor(tool: Int, spoolID: Int?, slicer: [Double]) async -> ToolPrice {
        var unreachable = false
        if useSpoolman, let sid = spoolID {
            if let s = await spool(sid) {
                if let p = pricePerGram(spool: s) { return ToolPrice(cost: nil, source: "spoolman", pricePerKg: p * 1000) }
            } else {
                unreachable = true
            }
        }
        if tool < slicer.count, slicer[tool] > 0 {
            return ToolPrice(cost: nil, source: "slicer", pricePerKg: slicer[tool], unreachable: unreachable)
        }
        return ToolPrice(unreachable: unreachable)
    }

    /// Cost per sliced tool; the spool is looked up by the channel that
    /// really printed the tool.
    static func costPerTool(grams: [Double], spools: [Int: Int], map: [Int], slicerPrices: [Double],
                            shares: ((Int) -> [(spool: Int?, share: Double)])? = nil) async -> [ToolPrice] {
        var out: [ToolPrice] = []
        for (tool, g) in grams.enumerated() {
            guard g > 0 else { out.append(ToolPrice(cost: 0)); continue }
            let segs = shares?(tool) ?? [(spool: spools[map[safe: tool] ?? tool], share: 1)]
            if segs.count == 1 {
                var tp = await priceFor(tool: tool, spoolID: segs[0].spool, slicer: slicerPrices)
                tp.cost = tp.pricePerKg.map { g * $0 / 1000 }
                out.append(tp)
                continue
            }
            // Several spools: each share at its own price; the tool's cost is
            // known only when every share is.
            var parts: [ToolPrice.Part] = []
            for seg in segs {
                let p = await priceFor(tool: tool, spoolID: seg.spool, slicer: slicerPrices)
                parts.append(.init(spool: seg.spool, share: seg.share, source: p.source, pricePerKg: p.pricePerKg,
                                   cost: p.pricePerKg.map { g * seg.share * $0 / 1000 }, unreachable: p.unreachable))
            }
            let complete = !parts.contains { $0.cost == nil }
            out.append(ToolPrice(cost: complete ? parts.compactMap(\.cost).reduce(0, +) : nil,
                                 source: parts.first?.source, pricePerKg: nil, parts: parts,
                                 unreachable: parts.contains(where: \.unreachable)))
        }
        return out
    }

    /// Sum over all tools — nil as soon as one tool has no price, so a
    /// half-priced print never shows up as a total.
    static func total(of parts: [Double?], grams: [Double]) -> Double? {
        guard grams.contains(where: { $0 > 0 }), !parts.contains(where: { $0 == nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0, +)
    }

    /// Stored result if the print was priced before, otherwise price it now
    /// and — when every tool got a price — write it into the record on the
    /// printer, so it stays what it was measured as.
    static func price(_ r: EnergyRecord, source: EnergySource) async -> (total: Double?, tools: [ToolPrice]) {
        // A price stored with heads that were not the ones that printed is
        // made again (once — the new one is stored with its map).
        let staleMap = r.filamentCost != nil && r.measuredMap != nil
            && r.effectiveMap != (r.priceMap ?? r.extruderMap)
        // A slicer price stored for a head whose Spoolman spool is known
        // while Spoolman is the chosen source: priced at a moment Spoolman
        // did not answer (older app versions stored that for good). Asked
        // again; kept if the spool really has no price.
        let fellBack = r.filamentCost != nil && !staleMap && useSpoolman && r.gramsPerTool.indices.contains { i in
            guard r.gramsPerTool[i] > 0 else { return false }
            let parts = r.toolParts[safe: i] ?? []
            if !parts.isEmpty { return parts.contains { $0.source == "slicer" && $0.spool != 0 } }
            return (r.toolSources[safe: i] ?? nil) == "slicer" && r.spools[r.channel(forTool: i)] != nil
        }
        if let c = r.filamentCost, !staleMap {
            let costs = r.filamentToolCosts ?? [c]
            let stored = costs.indices.map { i in
                ToolPrice(cost: costs[i], source: r.toolSources[safe: i] ?? nil,
                          pricePerKg: r.toolPricesKg[safe: i] ?? nil,
                          parts: (r.toolParts[safe: i] ?? []).map {
                              .init(spool: $0.spool == 0 ? nil : $0.spool, share: $0.share,
                                    source: $0.source.isEmpty ? nil : $0.source,
                                    pricePerKg: $0.price_kg > 0 ? $0.price_kg : nil, cost: $0.cost)
                          })
            }
            if !fellBack { return (c, stored) }
            let again = await priceNow(r, source: source, replace: true)
            // Only a real Spoolman answer replaces what was stored.
            if again.total != nil, !again.tools.contains(where: \.unreachable),
               again.tools.contains(where: { $0.source == "spoolman" || $0.parts.contains { $0.source == "spoolman" } }) {
                return again
            }
            return (c, stored)
        }
        return await priceNow(r, source: source, replace: staleMap)
    }

    /// Price a print from the spools / slicer figures and note the result —
    /// unless a head only got the slicer figure because Spoolman did not answer.
    private static func priceNow(_ r: EnergyRecord, source: EnergySource, replace: Bool) async -> (total: Double?, tools: [ToolPrice]) {
        var spools = r.spools
        // A record from the daemon version that only sampled the active spool
        // knows one channel at best. Before falling back to the slicer price,
        // ask the printer's own channel → spool table (the app's 4-colour
        // hook keeps it in the _SPOOLMAN_MAP macro) for the missing heads.
        if useSpoolman {
            let missing = r.gramsPerTool.indices.filter { r.gramsPerTool[$0] > 0 && spools[r.channel(forTool: $0)] == nil }
            if !missing.isEmpty {
                for (ch, sid) in await EnergyLog.spoolmanChannelMap(baseURL: source.baseURL, apiKey: source.apiKey)
                where spools[ch] == nil { spools[ch] = sid }
            }
        }
        let sp = spools
        let parts = await costPerTool(grams: r.gramsPerTool, spools: sp, map: r.effectiveMap, slicerPrices: r.slicerPricesKg,
                                      shares: { tool in
                                          // Mid-print swaps from the record; a channel without usage
                                          // data falls back to the (possibly looked-up) single spool.
                                          let segs = r.spoolShares(forTool: tool)
                                          if segs.count == 1, segs[0].spool == nil { return [(spool: sp[r.channel(forTool: tool)], share: 1)] }
                                          return segs
                                      })
        let sum = total(of: parts.map(\.cost), grams: r.gramsPerTool)
        if let sum, !parts.contains(where: \.unreachable) {
            await EnergyLog.storePrice(started: r.started, total: sum, tools: parts, map: r.effectiveMap, replace: replace,
                                       baseURL: source.baseURL, apiKey: source.apiKey, dir: source.dir)
        }
        return (sum, parts)
    }
}

enum EnergyLog {
    static let fileName = "paxxmaker_energy.json"

    private static func get(_ path: String, baseURL: String, apiKey: String) async -> Data? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // The history file is written by the printer's script ONLY. The app keeps
    // what it adds (prices worked out later, prints removed by the user) in
    // one small file of its own. Rewriting the whole history from the phone
    // once met a smart plug cutting the power mid-write and left the file
    // with a hole — all prints unreadable.
    static let appFileName = "paxxmaker_energy_app.json"

    struct AppFile {
        var prices: [String: [String: Any]] = [:]     // "started" → price fields
        var deleted: [Int] = []
        /// Prints the script missed, added by the app (estimated, marked so).
        var added: [[String: Any]] = []
    }

    static func loadAppFile(baseURL: String, apiKey: String, dir: String) async -> AppFile {
        guard let data = await get("/server/files/config/\(AutoShutdownInstaller.path(dir, appFileName))",
                                   baseURL: baseURL, apiKey: apiKey),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return AppFile() }       // missing or damaged: prices are simply worked out again
        return AppFile(prices: o["prices"] as? [String: [String: Any]] ?? [:],
                       deleted: (o["deleted"] as? [Any] ?? []).compactMap { ($0 as? Int) ?? ($0 as? Double).map(Int.init) },
                       added: o["added"] as? [[String: Any]] ?? [])
    }

    /// Writes the app's file — never while the plug is about to cut the power.
    /// Entries of prints no longer in the history are dropped, so it stays small.
    private static func saveAppFile(_ f: AppFile, history: [[String: Any]],
                                    baseURL: String, apiKey: String, dir: String) async -> Bool {
        if let st = await liveStatus(baseURL: baseURL, apiKey: apiKey, dir: dir, withPrices: false),
           let off = st.shutdownAt, Double(off) + 120 > Date().timeIntervalSince1970 { return false }
        let present = Set(history.compactMap { $0["started"] as? Int }).union(f.added.compactMap { $0["started"] as? Int })
        let prices = f.prices.filter { Int($0.key).map(present.contains) ?? false }
        let deleted = f.deleted.filter(present.contains)
        var out: [String: Any] = ["prices": prices, "deleted": deleted]
        if !f.added.isEmpty { out["added"] = f.added }
        guard let data = try? JSONSerialization.data(withJSONObject: out,
                                                     options: [.sortedKeys, .prettyPrinted]) else { return false }
        return await AutoShutdownInstaller.upload(baseURL: baseURL, apiKey: apiKey, dir: dir,
                                                  filename: appFileName, data: data)
    }

    /// The history as the printer wrote it (every record still readable, even
    /// in a damaged file), without the prints removed in the app and with the
    /// app's prices filled in.
    private static func loadRaw(baseURL: String, apiKey: String, dir: String,
                                raw keepAll: Bool = false) async -> [[String: Any]]? {
        guard let data = await get("/server/files/config/\(AutoShutdownInstaller.path(dir, fileName))",
                                   baseURL: baseURL, apiKey: apiKey) else { return nil }
        var list: [[String: Any]]
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            list = obj["prints"] as? [[String: Any]] ?? []
        } else {
            list = salvage(data)
        }
        if keepAll { return list }
        let app = await loadAppFile(baseURL: baseURL, apiKey: apiKey, dir: dir)
        let gone = Set(app.deleted)
        // Prints the app added afterwards (the script had missed them).
        let have = Set(list.compactMap { $0["started"] as? Int })
        list += app.added.filter { ($0["started"] as? Int).map { !have.contains($0) } ?? false }
        list = list.filter { !gone.contains($0["started"] as? Int ?? -1) }
        for i in list.indices {
            guard let st = list[i]["started"] as? Int, let p = app.prices[String(st)] else { continue }
            for (k, v) in p { list[i][k] = v }
        }
        return list
    }

    /// Every complete record left in a damaged file: each "{" is tried as the
    /// start of a record, up to its matching "}" (strings respected).
    static func salvage(_ data: Data) -> [[String: Any]] {
        let b = [UInt8](data)
        var out: [[String: Any]] = []
        var i = 0
        while i < b.count {
            guard b[i] == UInt8(ascii: "{") else { i += 1; continue }
            var depth = 0, inStr = false, esc = false, j = i, end = -1
            while j < b.count {
                let c = b[j]
                if inStr {
                    if esc { esc = false } else if c == UInt8(ascii: "\\") { esc = true } else if c == UInt8(ascii: "\"") { inStr = false }
                } else if c == UInt8(ascii: "\"") { inStr = true }
                else if c == UInt8(ascii: "{") { depth += 1 }
                else if c == UInt8(ascii: "}") { depth -= 1; if depth == 0 { end = j; break } }
                else if c == 0 { break }                       // a hole: this one is lost
                j += 1
            }
            if end > i, let o = try? JSONSerialization.jsonObject(with: Data(b[i...end])) as? [String: Any] {
                if o["started"] != nil, o["wh"] != nil { out.append(o); i = end + 1; continue }
                if let p = o["prints"] as? [[String: Any]] { return p }
            }
            i += 1
        }
        return out.sorted { ($0["started"] as? Int ?? 0) > ($1["started"] as? Int ?? 0) }
    }

    /// Newest first, as written by the printer.
    static func load(baseURL: String, apiKey: String, dir: String) async -> [EnergyRecord] {
        guard let raw = await loadRaw(baseURL: baseURL, apiKey: apiKey, dir: dir),
              let arr = try? JSONSerialization.data(withJSONObject: raw),
              let list = try? JSONDecoder().decode([EnergyRecord].self, from: arr)
        else { return [] }
        return list
    }

    /// Remove one print from the printer's file. The daemon only touches the
    /// file when a print ends, so a plain read-modify-upload is safe here.
    static func delete(started: Int, baseURL: String, apiKey: String, dir: String) async -> Bool {
        // Only noted in the app's file; the script leaves it out the next
        // time it writes the history.
        guard let raw = await loadRaw(baseURL: baseURL, apiKey: apiKey, dir: dir, raw: true) else { return false }
        var app = await loadAppFile(baseURL: baseURL, apiKey: apiKey, dir: dir)
        if !app.deleted.contains(started) { app.deleted.append(started) }
        return await saveAppFile(app, history: raw, baseURL: baseURL, apiKey: apiKey, dir: dir)
    }

    /// Live view of the running print, refreshed by the daemon every ~30 s.
    struct LiveStatus {
        var printing: Bool; var at: Int; var watts: Double?; var wh: Double
        var samples: Int; var failed: Int; var file: String
        var pricePerKWh: Double; var currency: String
        var filamentG: Double; var filamentToolsG: [Double]?; var filamentType: String; var spools: [Int: Int]
        var slicerPricesKg: [Double]; var extruderMap: [Int]
        /// Set by the script while it waits to cut the power after a print.
        var shutdownAt: Int? = nil
        /// Version of the script on the printer (1 = before versions existed).
        var scriptVersion: Int = 1
        /// The newest finished print, written by the daemon at print end —
        /// the tile shows it without downloading the whole history.
        var last: EnergyRecord?
        var cost: Double { wh / 1000 * pricePerKWh }
        var gramsPerTool: [Double] {
            if let t = filamentToolsG, !t.isEmpty { return t }
            return filamentG > 0 ? [filamentG] : []
        }
    }

    static func liveStatus(baseURL: String, apiKey: String, dir: String, withPrices: Bool = true) async -> LiveStatus? {
        guard let data = await get("/server/files/config/\(AutoShutdownInstaller.path(dir, "paxxmaker_energy_status.json"))",
                                   baseURL: baseURL, apiKey: apiKey),
              var o = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        // The newest print with the price the app noted for it, so the tile
        // does not work it out (and try to store it) on every refresh.
        if withPrices, var last = o["last"] as? [String: Any], let st = last["started"] as? Int,
           let p = await loadAppFile(baseURL: baseURL, apiKey: apiKey, dir: dir).prices[String(st)] {
            for (k, v) in p { last[k] = v }
            o["last"] = last
        }
        return LiveStatus(printing: o["printing"] as? Bool ?? false,
                          at: o["at"] as? Int ?? 0,
                          watts: o["watts"] as? Double,
                          wh: o["wh"] as? Double ?? 0,
                          samples: o["samples"] as? Int ?? 0,
                          failed: o["failed"] as? Int ?? 0,
                          file: o["file"] as? String ?? "",
                          pricePerKWh: o["price_per_kwh"] as? Double ?? 0,
                          currency: o["currency"] as? String ?? "EUR",
                          filamentG: o["filament_g"] as? Double ?? 0,
                          filamentToolsG: o["filament_tools_g"] as? [Double],
                          filamentType: o["filament_type"] as? String ?? "",
                          spools: Dictionary(uniqueKeysWithValues: (o["spools"] as? [String: Int] ?? [:])
                                    .compactMap { k, v in Int(k).map { ($0, v) } }),
                          slicerPricesKg: o["filament_slicer_price_kg"] as? [Double] ?? [],
                          extruderMap: o["extruder_map"] as? [Int] ?? [],
                          shutdownAt: o["shutdown_at"] as? Int,
                          scriptVersion: o["v"] as? Int ?? 1,
                          last: (o["last"] as? [String: Any]).flatMap { d in
                              (try? JSONSerialization.data(withJSONObject: d)).flatMap { try? JSONDecoder().decode(EnergyRecord.self, from: $0) }
                          })
    }

    /// Note the app's pricing of one print (see FilamentPricing.price) in the
    /// app's own file — the history itself is never rewritten from here.
    static func storePrice(started: Int, total: Double, tools: [FilamentPricing.ToolPrice],
                           map: [Int] = [], replace: Bool = false,
                           baseURL: String, apiKey: String, dir: String) async {
        guard let raw = await loadRaw(baseURL: baseURL, apiKey: apiKey, dir: dir, raw: true),
              let rec = raw.first(where: { ($0["started"] as? Int) == started }) else { return }
        var app = await loadAppFile(baseURL: baseURL, apiKey: apiKey, dir: dir)
        let key = String(started)
        // Already priced (by an older app version into the history, or here).
        guard replace || (app.prices[key] == nil && rec["filament_cost"] == nil) else { return }
        var p: [String: Any] = [:]
        if !map.isEmpty { p["filament_price_map"] = map }
        p["filament_cost"] = (total * 10000).rounded() / 10000
        p["filament_tool_costs"] = tools.map { t -> Any in t.cost.map { ($0 * 10000).rounded() / 10000 } ?? NSNull() }
        p["filament_tool_sources"] = tools.map { t -> Any in t.source ?? NSNull() }
        p["filament_tool_price_kg"] = tools.map { t -> Any in t.pricePerKg.map { ($0 * 100).rounded() / 100 } ?? NSNull() }
        p["filament_tool_parts"] = tools.map { t -> Any in
            t.parts.map { q -> [String: Any] in
                ["spool": q.spool ?? 0, "share": (q.share * 1000).rounded() / 1000,
                 "source": q.source ?? "", "price_kg": q.pricePerKg.map { ($0 * 100).rounded() / 100 } ?? 0,
                 "cost": q.cost.map { ($0 * 10000).rounded() / 10000 } ?? 0]
            }
        }
        p["price_source"] = FilamentPricing.useSpoolman ? "spoolman" : "slicer"
        app.prices[key] = p
        _ = await saveAppFile(app, history: raw, baseURL: baseURL, apiKey: apiKey, dir: dir)
    }

    /// Apply a new limit right away. The daemon only trims when it writes the
    /// next record, so without this a lowered limit would show no effect
    /// until the next print.
    static func trim(keep: Int, baseURL: String, apiKey: String, dir: String) async {
        // The prints beyond the limit are noted as removed (shown at once);
        // the script drops them for good when it next writes the history.
        guard keep > 0, let raw = await loadRaw(baseURL: baseURL, apiKey: apiKey, dir: dir, raw: true),
              raw.count > keep else { return }
        let over = raw.sorted { ($0["started"] as? Int ?? 0) > ($1["started"] as? Int ?? 0) }
            .dropFirst(keep).compactMap { $0["started"] as? Int }
        var app = await loadAppFile(baseURL: baseURL, apiKey: apiKey, dir: dir)
        app.deleted = Array(Set(app.deleted).union(over))
        _ = await saveAppFile(app, history: raw, baseURL: baseURL, apiKey: apiKey, dir: dir)
    }

    /// U1: channel → Spoolman spool id from the _SPOOLMAN_MAP macro.
    static func spoolmanChannelMap(baseURL: String, apiKey: String) async -> [Int: Int] {
        guard let data = await get("/printer/objects/query?gcode_macro%20_SPOOLMAN_MAP", baseURL: baseURL, apiKey: apiKey),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = ((o["result"] as? [String: Any])?["status"] as? [String: Any])?["gcode_macro _SPOOLMAN_MAP"] as? [String: Any]
        else { return [:] }
        var out: [Int: Int] = [:]
        for i in 0..<4 {
            if let v = m["spool\(i)"] as? Int, v > 0 { out[i] = v }
            else if let v = m["spool\(i)"] as? Double, v > 0 { out[i] = Int(v) }
        }
        return out
    }

    /// U1: material / vendor / colour per channel from the firmware.
    static func channelInfo(baseURL: String, apiKey: String) async -> [FilamentChannel] {
        guard let data = await get("/printer/objects/query?print_task_config", baseURL: baseURL, apiKey: apiKey),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ptc = ((o["result"] as? [String: Any])?["status"] as? [String: Any])?["print_task_config"] as? [String: Any],
              let types = ptc["filament_type"] as? [String]
        else { return [] }
        let vendors = ptc["filament_vendor"] as? [String] ?? []
        let colors = ptc["filament_color_rgba"] as? [String] ?? []
        return types.indices.map { i in
            FilamentChannel(type: types[i], vendor: vendors[safe: i] ?? "",
                            color: String((colors[safe: i] ?? "").prefix(6)))
        }
    }

    /// Wipe the whole history on the printer (asked for when deactivating).
    static func deleteAll(baseURL: String, apiKey: String, dir: String) async -> Bool {
        for extra in [appFileName, "paxxmaker_energy.defekt.json"] {
            if let u = URL(string: "\(baseURL)/server/files/config/\(AutoShutdownInstaller.path(dir, extra))") {
                var r = URLRequest(url: u, timeoutInterval: 10); r.httpMethod = "DELETE"
                if !apiKey.isEmpty { r.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
                _ = try? await URLSession.shared.data(for: r)
            }
        }
        guard let url = URL(string: "\(baseURL)/server/files/config/\(AutoShutdownInstaller.path(dir, fileName))")
        else { return false }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "DELETE"
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return code == 200 || code == 404          // already gone counts as done
    }

    // MARK: Thumbnails — Moonraker keeps the slicer's preview next to the G-code
    private static var thumbCache: [String: UIImage] = [:]
    private static var thumbMisses: Set<String> = []

    static func thumbnail(file: String, baseURL: String, apiKey: String) async -> UIImage? {
        let key = "\(baseURL)|\(file)"
        if let img = thumbCache[key] { return img }
        if thumbMisses.contains(key) || file.isEmpty { return nil }
        var q = CharacterSet.urlQueryAllowed; q.remove(charactersIn: "&+")
        guard let enc = file.addingPercentEncoding(withAllowedCharacters: q),
              let data = await get("/server/files/metadata?filename=\(enc)", baseURL: baseURL, apiKey: apiKey),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let res = obj["result"] as? [String: Any],
              let thumbs = res["thumbnails"] as? [[String: Any]]
        else { thumbMisses.insert(key); return nil }
        let sizes = thumbs.compactMap { t -> (w: Int, path: String)? in
            guard let w = t["width"] as? Int, let p = t["relative_path"] as? String else { return nil }
            return (w, p)
        }.sorted { $0.w < $1.w }
        // Smallest one that is still crisp in a list row (~64 pt at 3x),
        // otherwise the biggest there is.
        guard let pick = sizes.first(where: { $0.w >= 150 }) ?? sizes.last
        else { thumbMisses.insert(key); return nil }
        // relative_path is relative to the G-code's own directory.
        let dir = (file as NSString).deletingLastPathComponent
        let rel = dir.isEmpty ? pick.path : "\(dir)/\(pick.path)"
        guard let path = rel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let img = await get("/server/files/gcodes/\(path)", baseURL: baseURL, apiKey: apiKey),
              let ui = UIImage(data: img)
        else { thumbMisses.insert(key); return nil }
        thumbCache[key] = ui
        return ui
    }

    static func symbol(_ code: String) -> String {
        switch code.uppercased() {
        case "EUR": return "€"
        case "USD": return "$"
        case "GBP": return "£"
        case "CHF": return "CHF"
        default:    return code
        }
    }

    /// Energy for a small label: "2.32 kWh", from 10 kWh on "12.4 kWh",
    /// below 0.1 kWh in Wh ("85 Wh").
    static func kWhText(_ wh: Double) -> String {
        if wh < 100 { return String(format: "%.0f Wh", wh) }
        let k = wh / 1000
        return String(format: k < 10 ? "%.2f kWh" : "%.1f kWh", k)
    }

    static func money(_ value: Double, _ code: String) -> String {
        String(format: "%.2f %@", value, symbol(code))
    }
    /// Money is shown to cents, so every displayed total is built from the
    /// already-rounded parts — 0.20 + 2.16 must read 2.36, not 2.35.
    nonisolated static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60
        return h > 0 ? "\(h) h \(m) min" : "\(m) min"
    }
}

// MARK: - Setup sheet
struct EnergyTrackingSheet: View {
    @Binding var config: PrinterConfig
    let sshUser: String
    let sshPassword: String
    var persist: (PrinterConfig) -> Void
    @AppStorage("app_language") private var appLanguage: String = "en"
    @Environment(\.dismiss) private var dismiss

    @State private var busy = false
    @State private var sending = false
    @State private var message: String? = nil
    @State private var failed = false
    @State private var priceText = ""
    @State private var original: PrinterConfig? = nil
    @State private var askDeleteHistory = false
    @AppStorage(FilamentPricing.sourceKey) private var priceSource: String = ""
    private var effectiveSource: String {
        priceSource.isEmpty ? (SpoolmanConfig.isEnabled ? "spoolman" : "slicer") : priceSource
    }

    private var host: String {
        config.ip.replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .components(separatedBy: ":").first?
            .trimmingCharacters(in: .whitespaces) ?? config.ip
    }
    private var baseURL: String { config.ip.hasPrefix("http") ? config.ip : "http://\(config.ip)" }
    private var user: String {
        let u = sshUser.trimmingCharacters(in: .whitespaces)
        if !u.isEmpty { return u }
        return config.type == .snapmakerU1 ? "root" : "pi"
    }
    private var effectivePassword: String {
        if !sshPassword.isEmpty { return sshPassword }
        if let saved = SSHCredentialStore.load(for: config.name), !saved.isEmpty { return saved }
        return config.type == .snapmakerU1 ? "snapmaker" : ""
    }
    /// The daemon stays when Auto-Shutdown still uses it.
    private func stillNeeded() -> Bool { config.autoShutdownEnabled }

    var body: some View {
        NavigationStack {
            Form {
                Section(footer: Text(lz(
                    en: "Your price per kilowatt hour. It is stored with each print, so an later price change does not rewrite past costs.",
                    de: "Dein Preis je Kilowattstunde. Er wird bei jedem Druck mitgespeichert — eine spätere Preisänderung schreibt vergangene Kosten nicht um.",
                    fr: "Ton prix du kilowattheure. Il est enregistré avec chaque impression, donc un changement ultérieur ne réécrit pas les coûts passés.",
                    es: "Tu precio por kilovatio hora. Se guarda con cada impresión, así que un cambio posterior no reescribe los costes pasados.",
                    pt: "Seu preço por quilowatt-hora. Ele é salvo junto com cada impressão, então uma alteração posterior não reescreve custos passados.",
                    it: "Il tuo prezzo al chilowattora. Viene salvato con ogni stampa, quindi una modifica successiva non riscrive i costi passati.",
                    zh: "你的每千瓦时电价。每次打印都会一并保存，因此之后改价不会改写以往的费用。", tr: "Kilovatsaat başına fiyatın. Her baskıyla birlikte saklanır, böylece sonraki bir fiyat değişikliği geçmiş maliyetleri değiştirmez.", ru: "Ваша цена за киловатт-час. Она сохраняется с каждой печатью, поэтому последующее изменение цены не меняет прошлые расходы.", pl: "Twoja cena za kilowatogodzinę. Jest zapisywana z każdym wydrukiem, więc późniejsza zmiana ceny nie zmienia dawnych kosztów."))) {
                    HStack {
                        Image(systemName: "eurosign.circle").foregroundColor(.orange).frame(width: 28)
                        Text(lz(en: "Price per kWh", de: "Preis pro kWh", fr: "Prix par kWh", es: "Precio por kWh", pt: "Preço por kWh", it: "Prezzo per kWh", zh: "每千瓦时价格", tr: "kWh fiyatı", ru: "Цена за кВт·ч", pl: "Cena za kWh"))
                        Spacer()
                        TextField("0.30", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                        Text(EnergyLog.symbol(config.energyCurrency)).foregroundStyle(.secondary)
                    }
                    Picker(lz(en: "Currency", de: "Währung", fr: "Devise", es: "Moneda", pt: "Moeda", it: "Valuta", zh: "货币", tr: "Para birimi", ru: "Валюта", pl: "Waluta"),
                           selection: $config.energyCurrency) {
                        Text("€ EUR").tag("EUR")
                        Text("$ USD").tag("USD")
                        Text("£ GBP").tag("GBP")
                        Text("CHF").tag("CHF")
                    }
                }

                Section(footer: Text(effectiveSource == "spoolman"
                    ? lz(en: "The price of the spool loaded in the head. Spoolman not reachable → falls back to the slicer.",
                         de: "Der Preis der im Kopf eingelegten Spule. Spoolman nicht erreichbar → Rückfall auf Slicer.",
                         fr: "Le prix de la bobine chargée dans la tête. Spoolman injoignable → repli sur le slicer.",
                         es: "El precio de la bobina cargada en el cabezal. Spoolman no accesible → se usa el slicer.",
                         pt: "O preço da bobina carregada na cabeça. Spoolman inacessível → usa o fatiador.",
                         it: "Il prezzo della bobina caricata nella testa. Spoolman non raggiungibile → si usa lo slicer.",
                         zh: "喷头所装料盘的价格。Spoolman 无法连接 → 回退到切片软件。", tr: "Kafada yüklü makaranın fiyatı. Spoolman'e ulaşılamazsa → dilimleyiciye geri döner.", ru: "Цена катушки, установленной в головке. Если Spoolman недоступен → берётся из слайсера.", pl: "Cena szpuli załadowanej w głowicy. Gdy Spoolman jest nieosiągalny → używana jest wartość ze slicera.")
                    : lz(en: "The price per kg from the filament profile — what you entered in the slicer.",
                         de: "Der Preis pro kg aus dem Filamentprofil — die im Slicer hinterlegten Preise.",
                         fr: "Le prix au kg du profil filament — les prix saisis dans le slicer.",
                         es: "El precio por kg del perfil de filamento: los precios guardados en el slicer.",
                         pt: "O preço por kg do perfil de filamento — os preços definidos no fatiador.",
                         it: "Il prezzo al kg del profilo filamento — i prezzi impostati nello slicer.",
                         zh: "耗材配置中的每公斤价格——即你在切片软件中填写的价格。", tr: "Filament profilindeki kg başına fiyat — dilimleyicide girdiğin değer.", ru: "Цена за кг из профиля филамента — то, что вы указали в слайсере.", pl: "Cena za kg z profilu filamentu — to, co wpisałeś w slicerze."))) {
                    Picker(selection: Binding(
                        get: { effectiveSource },
                        set: { priceSource = $0 })) {
                        Text("Slicer").tag("slicer")
                        Text("Spoolman").tag("spoolman")
                    } label: {
                        HStack {
                            Image(systemName: "circle.hexagongrid.fill").foregroundColor(.purple).frame(width: 28)
                            Text(lz(en: "Filament price from", de: "Filamentpreis aus", fr: "Prix du filament depuis", es: "Precio del filamento de", pt: "Preço do filamento de", it: "Prezzo filamento da", zh: "耗材价格来源", tr: "Filament fiyatı kaynağı", ru: "Цена филамента из", pl: "Cena filamentu z"))
                        }
                    }
                }

                Section(footer: config.energyKeepCount == 0 ? Text("") : Text(lz(
                    en: "Older prints are dropped from the list on the printer once the limit is reached.",
                    de: "Ist die Grenze erreicht, fallen die ältesten Drucke aus der Liste auf dem Drucker.",
                    fr: "Une fois la limite atteinte, les impressions les plus anciennes disparaissent de la liste sur l'imprimante.",
                    es: "Al alcanzar el límite, las impresiones más antiguas desaparecen de la lista en la impresora.",
                    pt: "Ao atingir o limite, as impressões mais antigas saem da lista na impressora.",
                    it: "Raggiunto il limite, le stampe più vecchie escono dall'elenco sulla stampante.",
                    zh: "达到上限后，最早的打印会从打印机上的列表中移除。", tr: "Sınıra ulaşıldığında eski baskılar yazıcıdaki listeden çıkarılır.", ru: "При достижении лимита старые печати удаляются из списка на принтере.", pl: "Po osiągnięciu limitu starsze wydruki są usuwane z listy na drukarce."))) {
                    Toggle(isOn: Binding(
                        get: { config.energyKeepCount == 0 },
                        set: { config.energyKeepCount = $0 ? 0 : 100 })) {
                        HStack {
                            Image(systemName: "infinity").foregroundColor(.blue).frame(width: 28)
                            Text(lz(en: "Keep all prints", de: "Alle Drucke behalten", fr: "Garder toutes les impressions", es: "Conservar todas las impresiones", pt: "Manter todas as impressões", it: "Conserva tutte le stampe", zh: "保留所有打印", tr: "Tüm baskıları sakla", ru: "Хранить все печати", pl: "Zachowaj wszystkie wydruki"))
                        }
                    }
                    if config.energyKeepCount > 0 {
                        Stepper(value: $config.energyKeepCount, in: 1...9999, step: config.energyKeepCount >= 100 ? 50 : (config.energyKeepCount >= 20 ? 5 : 1)) {
                            HStack {
                                Image(systemName: "list.number").foregroundColor(.secondary).frame(width: 28)
                                Text(lz(en: "Prints kept", de: "Gespeicherte Drucke", fr: "Impressions conservées", es: "Impresiones guardadas", pt: "Impressões guardadas", it: "Stampe conservate", zh: "保留的打印数", tr: "Saklanan baskılar", ru: "Хранимые печати", pl: "Przechowywane wydruki"))
                                Spacer()
                                Text("\(config.energyKeepCount)").foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    if effectivePassword.isEmpty {
                        Label(lz(en: "Enter the SSH password under \"SSH Access\" first.", de: "Bitte zuerst oben unter \"SSH-Zugriff\" das SSH-Passwort eintragen.", fr: "Saisis d'abord le mot de passe SSH sous « Accès SSH ».", es: "Introduce primero la contraseña SSH en «Acceso SSH».", pt: "Insira primeiro a senha SSH em \"Acesso SSH\".", it: "Inserisci prima la password SSH in «Accesso SSH».", zh: "请先在\"SSH 访问\"中输入 SSH 密码。", tr: "Önce \"SSH Erişimi\" altında SSH parolasını gir.", ru: "Сначала введите пароль SSH в разделе \"Доступ по SSH\".", pl: "Najpierw wpisz hasło SSH w sekcji \"Dostęp SSH\"."),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                    }
                    Button {
                        config.energyTrackingEnabled ? (askDeleteHistory = true) : activate()
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().padding(.trailing, 6) }
                            Text(config.energyTrackingEnabled
                                 ? lz(en: "Deactivate", de: "Deaktivieren", fr: "Désactiver", es: "Desactivar", pt: "Desativar", it: "Disattiva", zh: "停用", tr: "Devre dışı bırak", ru: "Отключить", pl: "Wyłącz")
                                 : lz(en: "Install", de: "Installieren", fr: "Installer", es: "Instalar", pt: "Instalar", it: "Installa", zh: "安装", tr: "Yükle", ru: "Установить", pl: "Zainstaluj"))
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(busy || sending || effectivePassword.isEmpty)
                    .foregroundColor(config.energyTrackingEnabled ? .red : .accentColor)
                    .confirmationDialog(
                        lz(en: "Delete the cost history too?", de: "Kostenverlauf auch löschen?", fr: "Supprimer aussi l'historique des coûts ?", es: "¿Eliminar también el historial de costes?", pt: "Excluir também o histórico de custos?", it: "Eliminare anche la cronologia dei costi?", zh: "同时删除费用记录？", tr: "Maliyet geçmişi de silinsin mi?", ru: "Удалить также историю затрат?", pl: "Usunąć też historię kosztów?"),
                        isPresented: $askDeleteHistory, titleVisibility: .visible) {
                        Button(lz(en: "Delete history", de: "Verlauf löschen", fr: "Supprimer l'historique", es: "Eliminar historial", pt: "Excluir histórico", it: "Elimina cronologia", zh: "删除记录", tr: "Geçmişi sil", ru: "Удалить историю", pl: "Usuń historię"), role: .destructive) {
                            deactivate(deleteHistory: true)
                        }
                        Button(lz(en: "Keep history", de: "Verlauf behalten", fr: "Garder l'historique", es: "Conservar historial", pt: "Manter histórico", it: "Mantieni cronologia", zh: "保留记录", tr: "Geçmişi sakla", ru: "Сохранить историю", pl: "Zachowaj historię")) {
                            deactivate(deleteHistory: false)
                        }
                        Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj"), role: .cancel) {}
                    } message: {
                        Text(lz(en: "The list of recorded prints stays on the printer unless you delete it now.", de: "Die Liste der erfassten Drucke bleibt auf dem Drucker, wenn du sie jetzt nicht löschst.", fr: "La liste des impressions enregistrées reste sur l'imprimante si tu ne la supprimes pas maintenant.", es: "La lista de impresiones registradas permanece en la impresora si no la eliminas ahora.", pt: "A lista de impressões registradas permanece na impressora se você não a excluir agora.", it: "L'elenco delle stampe registrate resta sulla stampante se non lo elimini ora.", zh: "如果现在不删除，已记录的打印列表会保留在打印机上。", tr: "Şimdi silmezsen kayıtlı baskıların listesi yazıcıda kalır.", ru: "Список записанных печатей останется на принтере, если не удалить его сейчас.", pl: "Lista zapisanych wydruków zostanie na drukarce, jeśli jej teraz nie usuniesz."))
                    }

                    if sending {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(lz(en: "Sending change to the printer…", de: "Änderung wird an den Drucker geschickt…", fr: "Envoi de la modification à l'imprimante…", es: "Enviando el cambio a la impresora…", pt: "Enviando a alteração para a impressora…", it: "Invio della modifica alla stampante…", zh: "正在将更改发送到打印机…", tr: "Değişiklik yazıcıya gönderiliyor…", ru: "Отправка изменения на принтер…", pl: "Wysyłanie zmiany do drukarki…"))
                                .font(.footnote)
                        }
                        .foregroundColor(.blue)
                    }
                    if let message {
                        Label(message, systemImage: failed ? "xmark.octagon.fill" : "checkmark.circle.fill")
                            .font(.footnote).foregroundColor(failed ? .red : .green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section {
                    Text(lz(
                        en: "The printer reads the plug's wattage every few seconds while printing and adds it up. Note that the plug measures everything connected to it, not just the printer.",
                        de: "Der Drucker liest während des Drucks alle paar Sekunden die Wattzahl der Steckdose und summiert sie auf. Beachte: Die Steckdose misst alles, was an ihr hängt — nicht nur den Drucker.",
                        fr: "Pendant l'impression, l'imprimante lit la puissance de la prise toutes les quelques secondes et la cumule. Attention : la prise mesure tout ce qui y est branché, pas seulement l'imprimante.",
                        es: "Durante la impresión, la impresora lee los vatios del enchufe cada pocos segundos y los suma. Ojo: el enchufe mide todo lo conectado a él, no solo la impresora.",
                        pt: "Durante a impressão, a impressora lê a potência da tomada a cada poucos segundos e soma. Atenção: a tomada mede tudo que estiver ligado nela, não apenas a impressora.",
                        it: "Durante la stampa la stampante legge i watt della presa ogni pochi secondi e li somma. Attenzione: la presa misura tutto ciò che vi è collegato, non solo la stampante.",
                        zh: "打印期间，打印机每隔几秒读取插座功率并累加。注意：插座测量的是接在它上面的全部设备，而不只是打印机。", tr: "Yazıcı baskı sırasında birkaç saniyede bir prizin güç değerini okur ve toplar. Prizin yalnızca yazıcıyı değil, ona bağlı her şeyi ölçtüğünü unutma.", ru: "Во время печати принтер каждые несколько секунд считывает мощность розетки и суммирует её. Учтите, что розетка измеряет всё, что к ней подключено, а не только принтер.", pl: "Podczas druku drukarka co kilka sekund odczytuje moc gniazdka i ją sumuje. Pamiętaj, że gniazdko mierzy wszystko, co jest do niego podłączone, nie tylko drukarkę."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .onAppear {
                if original == nil { original = config }

                if priceText.isEmpty {
                    priceText = String(format: "%.2f", config.energyPricePerKWh)
                }
            }
            .navigationTitle(lz(en: "Power costs", de: "Stromkosten", fr: "Coûts d'électricité", es: "Costes de electricidad", pt: "Custos de energia", it: "Costi di energia", zh: "电费", tr: "Elektrik maliyetleri", ru: "Затраты на электроэнергию", pl: "Koszty energii"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lz(en: "Cancel", de: "Abbrechen", fr: "Annuler", es: "Cancelar", pt: "Cancelar", it: "Annulla", zh: "取消", tr: "İptal", ru: "Отмена", pl: "Anuluj")) {
                        if let o = original {
                            config.energyPricePerKWh = o.energyPricePerKWh
                            config.energyCurrency = o.energyCurrency
                            config.energyKeepCount = o.energyKeepCount
                        }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: confirm) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(busy || sending ? .gray : .blue)
                    }
                    .disabled(busy || sending)
                }
            }
        }
    }

    private func parsedPrice() -> Double {
        Double(priceText.replacingOccurrences(of: ",", with: ".")) ?? config.energyPricePerKWh
    }

    private func settings() -> AutoShutdownInstaller.Settings {
        AutoShutdownInstaller.Settings(
            shutdownEnabled: config.autoShutdownEnabled,
            trackEnergy: config.energyTrackingEnabled,
            pricePerKWh: parsedPrice(),
            currency: config.energyCurrency,
            keepCount: config.energyKeepCount,
            delayMinutes: config.autoShutdownDelayMin,
            onComplete: config.autoShutdownOnComplete,
            onCancelled: config.autoShutdownOnCancelled,
            plugType: config.smartPlugType,
            plugHost: config.smartPlugIP
                .replacingOccurrences(of: "http://", with: "")
                .replacingOccurrences(of: "https://", with: ""),
            deviceID: config.smartPlugDeviceID,
            localKey: config.smartPlugLocalKey,
            proto: UserDefaults.standard.string(
                forKey: "tuyaProto." + config.smartPlugIP
                    .replacingOccurrences(of: "http://", with: "")
                    .replacingOccurrences(of: "https://", with: "")) ?? "auto")
    }

    private func confirm() {
        config.energyPricePerKWh = parsedPrice()
        guard config.energyTrackingEnabled else { persist(config); dismiss(); return }
        sending = true
        Task {
            do {
                var st = settings(); st.trackEnergy = true
                try await AutoShutdownInstaller.updateSettings(baseURL: baseURL, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type), settings: st)
                await EnergyLog.trim(keep: st.keepCount, baseURL: baseURL, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type))
                await MainActor.run { persist(config); sending = false; dismiss() }
            } catch {
                await MainActor.run { sending = false; failed = true; message = error.localizedDescription }
            }
        }
    }

    private func activate() {
        busy = true; message = nil; failed = false
        config.energyPricePerKWh = parsedPrice()
        let b = baseURL, h = host, u = user, pw = effectivePassword
        var st = settings(); st.trackEnergy = true
        let settingsToSend = st
        Task {
            do {
                if config.type == .snapmakerU1 {
                    var ok = true
                    if let enabled = await AutoShutdownInstaller.octoEverywhereEnabled(baseURL: b, apiKey: "") {
                        ok = enabled
                    } else {
                        ok = try await SSHInstaller.checkOctoEverywhereInstalled(host: h, user: u, password: pw)
                    }
                    if !ok {
                        await MainActor.run {
                            busy = false; failed = true
                            message = lz(en: "OctoEverywhere required — the measuring service starts together with it.", de: "OctoEverywhere erforderlich — der Messdienst startet gemeinsam mit ihm.", fr: "OctoEverywhere requis — le service de mesure démarre avec lui.", es: "Se requiere OctoEverywhere: el servicio de medición arranca junto con él.", pt: "OctoEverywhere é necessário — o serviço de medição inicia junto com ele.", it: "OctoEverywhere richiesto — il servizio di misura parte insieme a esso.", zh: "需要 OctoEverywhere——测量服务会随它一起启动。", tr: "OctoEverywhere gerekli — ölçüm hizmeti onunla birlikte başlar.", ru: "Нужен OctoEverywhere — служба измерения запускается вместе с ним.", pl: "Wymagany OctoEverywhere — usługa pomiaru uruchamia się razem z nim.")
                        }
                        return
                    }
                }
                let out = try await AutoShutdownInstaller.install(baseURL: b, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type), host: h,
                                                                  user: u, password: pw,
                                                                  settings: settingsToSend)
                let placed = !out.contains("NOMOVE")
                await MainActor.run {
                    config.energyTrackingEnabled = placed
                    if placed { persist(config) }
                    busy = false; failed = !placed
                    message = placed
                        ? lz(en: "Installed and running on the printer.", de: "Auf dem Drucker eingerichtet und aktiv.", fr: "Installé et actif sur l'imprimante.", es: "Instalado y activo en la impresora.", pt: "Instalado e ativo na impressora.", it: "Installato e attivo sulla stampante.", zh: "已在打印机上安装并运行。", tr: "Yazıcıda yüklü ve çalışıyor.", ru: "Установлено и работает на принтере.", pl: "Zainstalowane i działa na drukarce.")
                        : lz(en: "The script could not be placed on the printer.", de: "Das Skript konnte auf dem Drucker nicht abgelegt werden.", fr: "Le script n'a pas pu être placé sur l'imprimante.", es: "No se pudo colocar el script en la impresora.", pt: "Não foi possível colocar o script na impressora.", it: "Non è stato possibile collocare lo script sulla stampante.", zh: "无法在打印机上放置脚本。", tr: "Betik yazıcıya yerleştirilemedi.", ru: "Не удалось разместить скрипт на принтере.", pl: "Nie udało się umieścić skryptu na drukarce.")
                }
            } catch {
                await MainActor.run { busy = false; failed = true; message = error.localizedDescription }
            }
        }
    }

    private func deactivate(deleteHistory: Bool) {
        busy = true; message = nil; failed = false
        let b = baseURL, h = host, u = user, pw = effectivePassword
        let keep = stillNeeded()
        var st = settings(); st.trackEnergy = false
        let settingsToSend = st
        Task {
            do {
                if deleteHistory, !(await EnergyLog.deleteAll(baseURL: b, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type))) {
                    throw AutoShutdownInstaller.Failure.upload(lz(en: "Printer not reachable — nothing was changed.", de: "Drucker nicht erreichbar — es wurde nichts geändert.", fr: "Imprimante injoignable — rien n'a été modifié.", es: "Impresora no accesible: no se cambió nada.", pt: "Impressora inacessível — nada foi alterado.", it: "Stampante non raggiungibile — non è stato modificato nulla.", zh: "无法连接打印机——未做任何更改。", tr: "Yazıcıya ulaşılamıyor — hiçbir şey değiştirilmedi.", ru: "Принтер недоступен — ничего не изменено.", pl: "Drukarka jest nieosiągalna — nic nie zmieniono."))
                }
                if keep {
                    // Auto-Shutdown still needs the daemon: only switch the
                    // feature off instead of removing everything.
                    try await AutoShutdownInstaller.updateSettings(baseURL: b, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type), settings: settingsToSend)
                } else {
                    _ = try await AutoShutdownInstaller.remove(baseURL: b, apiKey: "", dir: AutoShutdownInstaller.dir(for: config.type), host: h, user: u, password: pw)
                }
                await MainActor.run {
                    config.energyTrackingEnabled = false
                    persist(config)
                    busy = false
                    message = lz(en: "Tracking switched off.", de: "Zählung abgeschaltet.", fr: "Suivi désactivé.", es: "Seguimiento desactivado.", pt: "Contagem desativada.", it: "Conteggio disattivato.", zh: "统计已关闭。", tr: "Takip kapatıldı.", ru: "Учёт выключен.", pl: "Śledzenie wyłączone.")
                }
            } catch {
                await MainActor.run { busy = false; failed = true; message = error.localizedDescription }
            }
        }
    }
}

// MARK: - History window
/// One printer's log endpoint. The tile knows only these two values, the
/// settings entry derives them from every configured printer.
struct EnergySource: Hashable {
    let baseURL: String
    let apiKey: String
    /// Where the printer keeps the log (see AutoShutdownInstaller.dir).
    let dir: String
}

struct EnergyHistoryView: View {
    let sources: [EnergySource]

    init(sources: [EnergySource]) { self.sources = sources }

    init(printers: [PrinterConfig]) {
        self.sources = printers.filter { $0.energyTrackingEnabled }.map {
            EnergySource(baseURL: $0.effectiveBaseURL,
                         apiKey: $0.connectionMode == .octoEverywhere ? $0.octoEverywhereAPIKey : "",
                         dir: AutoShutdownInstaller.dir(for: $0.type))
        }
    }

    /// A record together with the printer it came from — needed to delete it
    /// and to fetch its preview image.
    struct Row: Identifiable {
        let record: EnergyRecord
        let source: EnergySource
        /// Priced after loading (Spoolman lookups are async).
        var priced = false
        /// nil once priced = no real price available for this print.
        var filamentCost: Double? = nil
        var id: String { "\(source.baseURL)|\(record.started)" }
        var total: Double { EnergyLog.cents(record.cost) + EnergyLog.cents(filamentCost ?? 0) }
        var priceMissing: Bool { priced && filamentCost == nil && record.filamentG > 0 }
    }

    @Environment(\.dismiss) private var dismiss
    // Read so the view re-renders the moment the app language is switched.
    @AppStorage("app_language") private var appLanguage: String = "en"
    @State private var rows: [Row] = []
    @State private var loading = true
    @State private var deleteFailed = false
    /// A printer still runs the script from before the history was written safely.
    @State private var scriptOutdated = false
    /// The tapped row — carried in the item so the sheet never reads stale state.
    @State private var selected: Row? = nil

    private var totalEnergy: Double { rows.reduce(0) { $0 + EnergyLog.cents($1.record.cost) } }
    private var totalFilament: Double { rows.reduce(0) { $0 + EnergyLog.cents($1.filamentCost ?? 0) } }
    private var total: Double { totalEnergy + totalFilament }
    private var totalKWh: Double { rows.reduce(0) { $0 + $1.record.kwh } }
    private var totalGrams: Double { rows.reduce(0) { $0 + $1.record.filamentG } }
    private var currency: String { rows.first?.record.currency ?? "EUR" }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if rows.isEmpty {
                    ContentUnavailableView(
                        lz(en: "No prints recorded yet", de: "Noch keine Drucke erfasst", fr: "Aucune impression enregistrée", es: "Aún no hay impresiones registradas", pt: "Nenhuma impressão registrada", it: "Nessuna stampa registrata", zh: "尚未记录打印", tr: "Henüz kayıtlı baskı yok", ru: "Пока нет записанных печатей", pl: "Brak zapisanych wydruków"),
                        systemImage: "bolt.slash",
                        description: Text(lz(
                            en: "Consumption is recorded once a print finishes.",
                            de: "Der Verbrauch wird erfasst, sobald ein Druck beendet ist.",
                            fr: "La consommation est enregistrée dès qu'une impression se termine.",
                            es: "El consumo se registra cuando termina una impresión.",
                            pt: "O consumo é registrado assim que uma impressão termina.",
                            it: "Il consumo viene registrato quando una stampa termina.",
                            zh: "打印结束后才会记录用电量。", tr: "Tüketim, baskı bittiğinde kaydedilir.", ru: "Потребление записывается после завершения печати.", pl: "Zużycie jest zapisywane po zakończeniu druku.")))
                } else {
                    List {
                        if scriptOutdated {
                            Section {
                                Label(lz(en: "Update the printer script", de: "Drucker-Skript aktualisieren", fr: "Mettre à jour le script", es: "Actualiza el script de la impresora", pt: "Atualize o script da impressora", it: "Aggiorna lo script della stampante", zh: "更新打印机脚本", tr: "Yazıcı betiğini güncelle", ru: "Обновить скрипт на принтере", pl: "Zaktualizuj skrypt drukarki"),
                                      systemImage: "arrow.down.circle.fill")
                                    .font(.subheadline.weight(.semibold)).foregroundColor(.orange)
                                Text(lz(en: "It keeps this history safe when the plug switches off. Settings › your printer › Auto Shutdown › \"Update now\".",
                                        de: "Es schützt diesen Verlauf, wenn die Steckdose abschaltet. Einstellungen › dein Drucker › Auto-Shutdown › „Jetzt aktualisieren“.",
                                        fr: "Il protège cet historique quand la prise coupe. Réglages › ton imprimante › Arrêt automatique › « Mettre à jour ».",
                                        es: "Protege este historial cuando el enchufe se apaga. Ajustes › tu impresora › Apagado automático › «Actualizar ahora».",
                                        pt: "Ele protege este histórico quando a tomada desliga. Ajustes › sua impressora › Desligamento automático › “Atualizar agora”.",
                                        it: "Protegge questa cronologia quando la presa si spegne. Impostazioni › la tua stampante › Spegnimento automatico › «Aggiorna ora».",
                                        zh: "它能在插座断电时保护这些记录。设置 › 你的打印机 › 自动关机 ›“立即更新”。", tr: "Priz kapandığında bu geçmişi güvende tutar. Ayarlar › yazıcın › Otomatik Kapatma › \"Şimdi güncelle\".", ru: "Он сохраняет эту историю, когда розетка выключается. Настройки › ваш принтер › Автовыключение › \"Обновить сейчас\".", pl: "Chroni tę historię, gdy gniazdko się wyłącza. Ustawienia › Twoja drukarka › Automatyczne wyłączanie › \"Aktualizuj teraz\"."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(lz(en: "Total", de: "Gesamt", fr: "Total", es: "Total", pt: "Total", it: "Totale", zh: "合计", tr: "Toplam", ru: "Итого", pl: "Razem"))
                                        .fontWeight(.semibold)
                                    Spacer()
                                    Text(EnergyLog.money(total, currency)).fontWeight(.semibold)
                                }
                                HStack(spacing: 10) {
                                    Label("\(String(format: "%.2f", totalKWh)) kWh · \(EnergyLog.money(totalEnergy, currency))", systemImage: "bolt.fill")
                                    Label("\(String(format: "%.0f", totalGrams)) g · \(EnergyLog.money(totalFilament, currency))", systemImage: "circle.hexagongrid.fill")
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Section {
                            ForEach(rows) { row in
                                rowView(row)
                            }
                            .onDelete(perform: delete)
                        }
                    }
                }
            }
            .navigationTitle(lz(en: "Power costs", de: "Stromkosten", fr: "Coûts d'électricité", es: "Costes de electricidad", pt: "Custos de energia", it: "Costi di energia", zh: "电费", tr: "Elektrik maliyetleri", ru: "Затраты на электроэнергию", pl: "Koszty energii"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fine", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
            .alert(lz(en: "Could not delete", de: "Löschen fehlgeschlagen", fr: "Suppression impossible", es: "No se pudo eliminar", pt: "Não foi possível excluir", it: "Impossibile eliminare", zh: "无法删除", tr: "Silinemedi", ru: "Не удалось удалить", pl: "Nie można usunąć"),
                   isPresented: $deleteFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(lz(en: "The printer is not reachable — the entry stays.", de: "Der Drucker ist nicht erreichbar — der Eintrag bleibt.", fr: "L'imprimante est injoignable — l'entrée reste.", es: "La impresora no está accesible: la entrada se mantiene.", pt: "A impressora não está acessível — a entrada permanece.", it: "La stampante non è raggiungibile — la voce resta.", zh: "打印机无法连接——条目保留。", tr: "Yazıcıya ulaşılamıyor — kayıt kalıyor.", ru: "Принтер недоступен — запись остаётся.", pl: "Drukarka jest nieosiągalna — wpis zostaje."))
            }
            .refreshable { await load() }
            .task { await load() }
            .sheet(item: $selected) { row in
                EnergyDetailView(row: row)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        let r = row.record
        Button { selected = row } label: {
            HStack(spacing: 12) {
                EnergyThumb(file: r.file, source: row.source)
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.file.replacingOccurrences(of: ".gcode", with: ""))
                        .font(.subheadline).fontWeight(.medium).lineLimit(1)
                        .foregroundColor(.primary)
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill").foregroundColor(.yellow)
                        Text(EnergyLog.money(r.cost, r.currency))
                        Text("+")
                        Image(systemName: "circle.hexagongrid.fill").foregroundColor(.purple)
                        Text(row.priced ? (row.filamentCost.map { EnergyLog.money($0, r.currency) } ?? "?") : "…")
                        Text("=")
                        Text(row.priceMissing ? "?" : EnergyLog.money(row.total, r.currency)).fontWeight(.semibold)
                        if r.noReadings {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                        }
                        if r.estimated {
                            Text(lz(en: "est.", de: "geschätzt", fr: "estimé", es: "estimado", pt: "estimado", it: "stimato", zh: "估算", tr: "tahm.", ru: "прибл.", pl: "szac."))
                                .italic()
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func delete(at offsets: IndexSet) {
        let doomed = offsets.map { rows[$0] }
        // Optimistic: drop the row now, put it back if the printer refuses.
        rows.remove(atOffsets: offsets)
        Task {
            for row in doomed {
                let ok = await EnergyLog.delete(started: row.record.started,
                                                baseURL: row.source.baseURL, apiKey: row.source.apiKey, dir: row.source.dir)
                if !ok {
                    await MainActor.run {
                        rows.append(row)
                        rows.sort { $0.record.started > $1.record.started }
                        deleteFailed = true
                    }
                }
            }
        }
    }

    private func load() async {
        // Several printers can each keep their own log; merge and sort.
        var all: [Row] = []
        for src in sources {
            all += await EnergyLog.load(baseURL: src.baseURL, apiKey: src.apiKey, dir: src.dir)
                .map { r in
                    // A price already stored with the print counts at once —
                    // otherwise the total dropped to the power cost alone on
                    // every refresh and climbed back print by print.
                    var row = Row(record: r, source: src)
                    if let c = r.filamentCost { row.filamentCost = c; row.priced = true }
                    return row
                }
        }
        let sorted = all.sorted { $0.record.started > $1.record.started }
        var old = false
        for src in sources {
            if let st = await EnergyLog.liveStatus(baseURL: src.baseURL, apiKey: src.apiKey, dir: src.dir, withPrices: false),
               st.scriptVersion < AutoShutdownInstaller.scriptVersion { old = true }
        }
        await MainActor.run { rows = sorted; loading = false; scriptOutdated = old }
        // Price the filament afterwards — Spoolman lookups must not hold up
        // the list, and the rows show "…" until their number is in.
        for row in sorted {
            let r = row.record
            let c = await FilamentPricing.price(r, source: row.source).total
            await MainActor.run {
                // A failed new lookup does not wipe a price that was there.
                if let i = rows.firstIndex(where: { $0.id == row.id }) {
                    if c != nil || rows[i].filamentCost == nil { rows[i].filamentCost = c }
                    rows[i].priced = true
                }
            }
        }
    }
}

/// Everything recorded for one print.
struct EnergyDetailView: View {
    let row: EnergyHistoryView.Row
    @Environment(\.dismiss) private var dismiss
    @AppStorage("app_language") private var appLanguage: String = "en"

    private var r: EnergyRecord { row.record }
    @State private var tools: [FilamentPricing.ToolPrice] = []
    private var toolCosts: [Double?] { tools.map(\.cost) }
    @State private var priced = false
    /// Channel → Spoolman description, fetched for older records whose
    /// daemon only stored the printer's display entry.
    @State private var spoolChannels: [Int: FilamentChannel] = [:]

    private func channel(tool: Int) -> FilamentChannel? {
        let ch = r.channel(forTool: tool)
        if let c = r.channels[safe: ch], c.fromSpoolman { return c }
        if let c = spoolChannels[ch] { return c }
        return r.channels[safe: ch]
    }

    /// Priced HERE, not taken from the list row: the row is a snapshot from
    /// the moment it was tapped and may not have been priced yet.
    private var filamentTotal: Double? {
        // Sum of the per-head amounts as displayed, so the lines add up.
        priced ? FilamentPricing.total(of: toolCosts.map { $0.map(EnergyLog.cents) }, grams: r.gramsPerTool) : row.filamentCost
    }
    private var grandTotal: Double { EnergyLog.cents(r.cost) + EnergyLog.cents(filamentTotal ?? 0) }
    private var totalMissing: Bool { priced && filamentTotal == nil && r.filamentG > 0 }

    /// Material per sliced tool, from the channel that REALLY printed it
    /// (the user may have remapped at print start); else the slicer's list.
    private func material(tool: Int) -> String {
        if let ch = channel(tool: tool), !ch.type.isEmpty { return ch.type }
        let types = r.filamentType.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        return types[safe: tool] ?? types.first ?? ""
    }
    private func color(tool: Int) -> Color? { channel(tool: tool)?.swiftUIColor }
    /// "Sunlu ASA" — what was really loaded in the head that printed this tool.
    private func loaded(tool: Int) -> String {
        // Spoolman's name first, then the slicer's profile name from the
        // G-code, then the printer's own channel entry, then the bare material.
        if let ch = channel(tool: tool), ch.fromSpoolman, !ch.label.isEmpty { return ch.label }
        // Printed from other heads than sliced for: the slicer's names speak of
        // the sliced ones — what was loaded in the real head counts.
        let remapped = r.measuredMap.map { $0 != r.extruderMap } ?? false
        let names = r.filamentName.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        if !remapped, let n = names[safe: tool] ?? (names.count == 1 ? names.first : nil), !n.isEmpty { return n }
        if let ch = channel(tool: tool), !ch.label.isEmpty { return ch.label }
        return material(tool: tool)
    }
    private func head(_ tool: Int) -> String {
        lz(en: "Head", de: "Kopf", fr: "Tête", es: "Cabezal", pt: "Cabeça", it: "Testa", zh: "喷头", tr: "Kafa", ru: "Головка", pl: "Głowica") + " "
            + r.channels(forTool: tool).sorted().map { String($0 + 1) }.joined(separator: " + ")
    }
    private var usedTools: [Int] { r.gramsPerTool.indices.filter { r.gramsPerTool[$0] > 0 } }
    private var priceMissing: String {
        lz(en: "Price per kg could not be determined", de: "Preis/kg konnte nicht ermittelt werden", fr: "Prix au kg indéterminable", es: "No se pudo determinar el precio por kg", pt: "Não foi possível determinar o preço por kg", it: "Prezzo al kg non determinabile", zh: "无法确定每公斤价格", tr: "Kg başına fiyat belirlenemedi", ru: "Не удалось определить цену за кг", pl: "Nie można ustalić ceny za kg")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        EnergyThumb(file: r.file, source: row.source, size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.file.replacingOccurrences(of: ".gcode", with: ""))
                                .font(.headline).lineLimit(2)
                            Text(Date(timeIntervalSince1970: TimeInterval(r.started)),
                                 format: .dateTime.day().month().year().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Image(systemName: r.result == "complete" ? "checkmark.circle.fill" : "xmark.circle.fill")
                                Text(r.result == "complete"
                                     ? lz(en: "Completed", de: "Fertig", fr: "Terminé", es: "Completado", pt: "Concluído", it: "Completata", zh: "完成", tr: "Tamamlandı", ru: "Завершено", pl: "Ukończono")
                                     : lz(en: "Cancelled", de: "Abgebrochen", fr: "Annulé", es: "Cancelado", pt: "Cancelado", it: "Annullata", zh: "已取消", tr: "İptal edildi", ru: "Отменено", pl: "Anulowano"))
                            }
                            .font(.caption.weight(.medium)).foregroundColor(r.result == "complete" ? .green : .orange)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(lz(en: "Costs", de: "Kosten", fr: "Coûts", es: "Costes", pt: "Custos", it: "Costi", zh: "费用", tr: "Maliyetler", ru: "Затраты", pl: "Koszty")) {
                    line(lz(en: "Power", de: "Strom", fr: "Électricité", es: "Electricidad", pt: "Energia", it: "Elettricità", zh: "电费", tr: "Güç", ru: "Мощность", pl: "Moc"), EnergyLog.money(r.cost, r.currency), "bolt.fill", .yellow)
                    // Single material: its real colour and name. Several: one line per head below.
                    if usedTools.count <= 1 {
                        let t = usedTools.first ?? 0
                        line(loaded(tool: t).isEmpty ? lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament") : loaded(tool: t),
                             priced ? (filamentTotal.map { EnergyLog.money($0, r.currency) } ?? priceMissing) : "…",
                             "circle.hexagongrid.fill", color(tool: t) ?? .secondary)
                    } else {
                        ForEach(usedTools, id: \.self) { i in
                            // Head on top, the filament below — two clear lines
                            // instead of one long wrapped one.
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: "circle.hexagongrid.fill").foregroundColor(color(tool: i) ?? .secondary).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(head(i))
                                    if !loaded(tool: i).isEmpty {
                                        Text(loaded(tool: i)).font(.subheadline).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 8)
                                Text(priced ? (toolCosts[safe: i].flatMap { $0 }.map { EnergyLog.money($0, r.currency) } ?? "?") : "…")
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    HStack {
                        Text(lz(en: "Total", de: "Gesamt", fr: "Total", es: "Total", pt: "Total", it: "Totale", zh: "合计", tr: "Toplam", ru: "Итого", pl: "Razem")).fontWeight(.semibold)
                        Spacer()
                        Text(totalMissing ? "?" : EnergyLog.money(grandTotal, r.currency)).fontWeight(.semibold)
                    }
                }

                Section(lz(en: "Power", de: "Strom", fr: "Électricité", es: "Electricidad", pt: "Energia", it: "Elettricità", zh: "电力", tr: "Güç", ru: "Мощность", pl: "Moc")) {
                    line(lz(en: "Consumption", de: "Verbrauch", fr: "Consommation", es: "Consumo", pt: "Consumo", it: "Consumo", zh: "用电量", tr: "Tüketim", ru: "Потребление", pl: "Zużycie"), String(format: "%.3f kWh", r.kwh))
                    line(lz(en: "Duration", de: "Dauer", fr: "Durée", es: "Duración", pt: "Duração", it: "Durata", zh: "时长", tr: "Süre", ru: "Длительность", pl: "Czas trwania"), EnergyLog.duration(r.seconds))
                    if r.seconds > 0 {
                        line(lz(en: "Average", de: "Durchschnitt", fr: "Moyenne", es: "Promedio", pt: "Média", it: "Media", zh: "平均", tr: "Ortalama", ru: "Среднее", pl: "Średnio"), String(format: "%.0f W", r.wh / (Double(r.seconds) / 3600)))
                    }
                    line(lz(en: "Price per kWh", de: "Preis pro kWh", fr: "Prix par kWh", es: "Precio por kWh", pt: "Preço por kWh", it: "Prezzo per kWh", zh: "每千瓦时价格", tr: "kWh fiyatı", ru: "Цена за кВт·ч", pl: "Cena za kWh"), EnergyLog.money(r.pricePerKWh, r.currency))
                    if r.estimated {
                        Label(lz(en: "Added afterwards — power estimated from earlier prints, filament from the printer's history.",
                                 de: "Nachgetragen — Strom aus früheren Drucken geschätzt, Filament aus der Druckhistorie des Druckers.",
                                 fr: "Ajouté après coup — électricité estimée d'après des impressions précédentes, filament issu de l'historique de l'imprimante.",
                                 es: "Añadido después: electricidad estimada a partir de impresiones anteriores, filamento del historial de la impresora.",
                                 pt: "Adicionado depois — energia estimada com base em impressões anteriores, filamento do histórico da impressora.",
                                 it: "Aggiunto in seguito — energia stimata da stampe precedenti, filamento dalla cronologia della stampante.",
                                 zh: "事后补录——电量根据以往打印估算，耗材来自打印机历史记录。", tr: "Sonradan eklendi — güç önceki baskılardan tahmin edildi, filament yazıcının geçmişinden.", ru: "Добавлено позже — мощность оценена по прошлым печатям, филамент — из истории принтера.", pl: "Dodano później — moc oszacowana na podstawie wcześniejszych wydruków, filament z historii drukarki."), systemImage: "info.circle")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    if r.noReadings {
                        Label(lz(en: "Plug not readable during this print", de: "Steckdose war während des Drucks nicht lesbar", fr: "Prise illisible pendant l'impression", es: "Enchufe ilegible durante la impresión", pt: "Tomada ilegível durante a impressão", it: "Presa non leggibile durante la stampa", zh: "打印期间无法读取插座", tr: "Bu baskı sırasında priz okunamadı", ru: "Розетка не читалась во время этой печати", pl: "Gniazdko było nieczytelne podczas tego druku"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundColor(.orange)
                    }
                }

                Section(lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament")) {
                    if r.filamentG > 0 {
                        line(lz(en: "Used", de: "Verbraucht", fr: "Utilisé", es: "Usado", pt: "Usado", it: "Usato", zh: "用量", tr: "Kullanılan", ru: "Использовано", pl: "Zużyto"), String(format: "%.1f g · %.1f m", r.filamentG, r.filamentMm / 1000))
                        let multi = usedTools.count > 1
                        // One row per head that extruded (single nozzle: just the
                        // filament): what it was, what it used, where the price came from.
                        let tools = r.gramsPerTool
                        ForEach(usedTools, id: \.self) { i in
                                // Readable at full size: head and grams on the
                                // first line, the full filament name below (wraps,
                                // never cut), then each spool as its own block.
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(color(tool: i) ?? Color.secondary.opacity(0.3))
                                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
                                        .frame(width: 12, height: 12)
                                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text(multi ? head(i) : (loaded(tool: i).isEmpty ? head(i) : loaded(tool: i)))
                                                .fixedSize(horizontal: false, vertical: true)
                                            Spacer(minLength: 8)
                                            Text(String(format: "%.1f g", tools[i])).monospacedDigit()
                                        }
                                        HStack(alignment: .firstTextBaseline) {
                                            if multi && !loaded(tool: i).isEmpty {
                                                Text(loaded(tool: i)).foregroundStyle(.secondary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            } else if !split(i) {
                                                // One filament: its name is already on top — the
                                                // price source sits here, no empty line between.
                                                Text(priced ? priceSource(tool: i) : "…").font(.footnote).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 8)
                                            Text(String(format: "%.2f m", r.metres(forTool: i))).foregroundStyle(.secondary).monospacedDigit()
                                        }
                                        .font(.subheadline)
                                        if let parts = self.tools[safe: i]?.parts, parts.count > 1 {
                                            // Spool swapped mid-print: every spool with its share and price.
                                            // In head order (Kopf 3 before Kopf 4).
                                            ForEach(parts.indices.sorted { partHeads(tool: i, spool: parts[$0].spool) ?? "" < partHeads(tool: i, spool: parts[$1].spool) ?? "" }, id: \.self) { k in
                                                let p = parts[k]
                                                // Each spool once: the head it ran on (the name only
                                                // when it differs from the one above), its price,
                                                // and its share in grams and metres.
                                                let heads = partHeads(tool: i, spool: p.spool)
                                                let name = spoolLabel(p.spool)
                                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                                    Circle().fill(spoolColor(p.spool) ?? color(tool: i) ?? Color.secondary.opacity(0.3))
                                                        .frame(width: 8, height: 8)
                                                    VStack(alignment: .leading, spacing: 1) {
                                                        Text(heads ?? name).foregroundStyle(.primary)
                                                        if heads != nil && name != loaded(tool: i) {
                                                            Text(name).fixedSize(horizontal: false, vertical: true)
                                                        }
                                                        Text(partSource(p)).font(.caption)
                                                    }
                                                    Spacer(minLength: 8)
                                                    VStack(alignment: .trailing, spacing: 1) {
                                                        Text(String(format: "%.1f g", tools[i] * p.share)).foregroundStyle(.primary)
                                                        Text(String(format: "%.2f m", r.metres(forTool: i) * p.share)).font(.caption)
                                                    }
                                                    .monospacedDigit()
                                                }
                                                .font(.footnote).foregroundStyle(.secondary)
                                                .padding(.top, 2)
                                            }
                                        } else if multi && !loaded(tool: i).isEmpty {
                                            Text(priced ? priceSource(tool: i) : "…").font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                        }
                    } else {
                        Text(lz(en: "No filament data for this print.", de: "Für diesen Druck liegen keine Filamentdaten vor.", fr: "Pas de données filament pour cette impression.", es: "No hay datos de filamento para esta impresión.", pt: "Sem dados de filamento para esta impressão.", it: "Nessun dato filamento per questa stampa.", zh: "此次打印没有耗材数据。", tr: "Bu baskı için filament verisi yok.", ru: "Нет данных о филаменте для этой печати.", pl: "Brak danych o filamencie dla tego druku."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

            }
            .navigationTitle(lz(en: "Details", de: "Details", fr: "Détails", es: "Detalles", pt: "Detalhes", it: "Dettagli", zh: "详情", tr: "Ayrıntılar", ru: "Подробности", pl: "Szczegóły"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "Concluído", it: "Fine", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() }
                }
            }
        }
        .presentationDetents([.large, .medium])
        .task {
            tools = await FilamentPricing.price(r, source: row.source).tools
            priced = true
            // Spoolman's own name and colour for channels the daemon only
            // described from the printer display.
            if FilamentPricing.useSpoolman {
                for (ch, sid) in r.spools where !(r.channels[safe: ch]?.fromSpoolman ?? false) {
                    if let sp = await FilamentPricing.spool(sid) { spoolChannels[ch] = FilamentChannel(spool: sp) }
                }
            }
        }
    }

    /// "Kopf 3" — the head(s) a spool of this tool ran on; nil when unknown.
    private func partHeads(tool: Int, spool: Int?) -> String? {
        let key = spool ?? 0
        let chs = r.channels(forTool: tool).filter { (r.spoolUsageMm[$0]?[key] ?? 0) > 0 }.sorted()
        guard !chs.isEmpty else { return nil }
        return lz(en: "Head", de: "Kopf", fr: "Tête", es: "Cabezal", pt: "Cabeça", it: "Testa", zh: "喷头", tr: "Kafa", ru: "Головка", pl: "Głowica") + " "
            + chs.map { String($0 + 1) }.joined(separator: " + ")
    }

    /// Spool swapped mid-print: the head lists each spool on its own.
    private func split(_ tool: Int) -> Bool { (tools[safe: tool]?.parts.count ?? 0) > 1 }

    private func spoolLabel(_ id: Int?) -> String {
        guard let id else { return priceMissing }
        if let c = r.spoolInfos[id], !c.label.isEmpty { return c.label }
        if let c = spoolChannels.values.first(where: { $0.spoolId == id }), !c.label.isEmpty { return c.label }
        return "Spoolman #\(id)"
    }
    private func spoolColor(_ id: Int?) -> Color? {
        guard let id else { return nil }
        return (r.spoolInfos[id] ?? spoolChannels.values.first(where: { $0.spoolId == id }))?.swiftUIColor
    }
    private func partSource(_ p: FilamentPricing.ToolPrice.Part) -> String {
        guard let src = p.source, let kg = p.pricePerKg else { return priceMissing }
        return "\(src == "spoolman" ? "Spoolman" : "Slicer") · \(EnergyLog.money(kg, r.currency))/kg"
    }

    /// Where the per-kg price for this tool came from, with the figure.
    private func priceSource(tool: Int) -> String {
        guard let tp = tools[safe: tool], let src = tp.source, let p = tp.pricePerKg else { return priceMissing }
        return "\(src == "spoolman" ? "Spoolman" : "Slicer") · \(EnergyLog.money(p, r.currency))/kg"
    }

    @ViewBuilder
    private func line(_ label: String, _ value: String, _ icon: String? = nil, _ color: Color = .secondary) -> some View {
        HStack {
            if let icon { Image(systemName: icon).foregroundColor(color).frame(width: 24) }
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

/// The slicer's preview image from Moonraker, or a neutral placeholder when
/// the G-code (and with it the thumbnail) is gone.
struct EnergyThumb: View {
    let file: String
    let source: EnergySource
    var size: CGFloat = 48
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "cube").foregroundColor(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size / 6))
        .task(id: file) {
            image = await EnergyLog.thumbnail(file: file, baseURL: source.baseURL, apiKey: source.apiKey)
        }
    }
}

// MARK: - Dashboard tile
/// Icon and text close together, the icon a little smaller.
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10)).imageScale(.small)
                .frame(width: 12, height: 12)
            configuration.title
        }
    }
}

struct EnergyCostTileView: View {
    let baseURL: String
    let apiKey: String
    let printerType: PrinterConfig.PrinterType
    private var dir: String { AutoShutdownInstaller.dir(for: printerType) }
    /// From the printer's own status — the live view goes away the moment the
    /// print ends instead of waiting for the daemon's next status write.
    var isPrinting: Bool = false

    @State private var last: EnergyRecord?
    @State private var lastFilamentCost: Double? = nil
    @State private var live: EnergyLog.LiveStatus?
    @State private var liveFilamentCost: Double? = nil
    @State private var loaded = false
    @State private var showHistory = false
    @State private var tileWidth: CGFloat = 0

    private struct Stat: Identifiable {
        var id: String { icon + value }
        let icon: String; let value: String; let label: String; var warn = false
        /// Shorter label for the narrow tile, where rows are tight.
        var short: String? = nil
    }
    private struct Summary { let total: String; let stats: [Stat]; let caption: String }

    /// What the tile shows: the running print's cost so far, else the last one.
    private var summary: Summary? {
        if isPrinting, let l = live, l.printing, Date().timeIntervalSince1970 - Double(l.at) < 180 {
            var st: [Stat] = []
            if let w = l.watts {
                st.append(Stat(icon: "bolt.fill", value: String(format: "%.0f W", w), label: lz(en: "Power", de: "Leistung", fr: "Puissance", es: "Potencia", pt: "Potência", it: "Potenza", zh: "功率", tr: "Güç", ru: "Мощность", pl: "Moc")))
            } else {
                st.append(Stat(icon: "exclamationmark.triangle.fill", value: "–", label: lz(en: "Plug not readable", de: "Steckdose nicht lesbar", fr: "Prise illisible", es: "Enchufe ilegible", pt: "Tomada ilegível", it: "Presa non leggibile", zh: "无法读取插座", tr: "Priz okunamıyor", ru: "Розетка не читается", pl: "Gniazdko nieczytelne"), warn: true))
            }
            st.append(Stat(icon: "gauge.with.dots.needle.50percent", value: EnergyLog.kWhText(l.wh), label: lz(en: "Energy", de: "Energie", fr: "Énergie", es: "Energía", pt: "Energia", it: "Energia", zh: "电量", tr: "Enerji", ru: "Энергия", pl: "Energia")))
            if l.filamentG > 0 {
                st.append(Stat(icon: "circle.hexagongrid.fill", value: String(format: "%.0f g", l.filamentG), label: lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament")))
            }
            return Summary(total: EnergyLog.money(EnergyLog.cents(l.cost) + EnergyLog.cents(liveFilamentCost ?? 0), l.currency),
                           stats: st,
                           caption: lz(en: "Running print", de: "Laufender Druck", fr: "Impression en cours", es: "Impresión en curso", pt: "Impressão em andamento", it: "Stampa in corso", zh: "打印进行中", tr: "Süren baskı", ru: "Текущая печать", pl: "Trwający druk"))
        }
        guard let r = last else { return nil }
        var st = [Stat(icon: "bolt.fill", value: EnergyLog.money(r.cost, r.currency), label: lz(en: "Power", de: "Strom", fr: "Électricité", es: "Electricidad", pt: "Energia", it: "Elettricità", zh: "电费", tr: "Güç", ru: "Мощность", pl: "Moc"))]
        if r.filamentG > 0 {
            st.append(Stat(icon: "circle.hexagongrid.fill", value: String(format: "%.0f g", r.filamentG), label: lz(en: "Filament", de: "Filament", fr: "Filament", es: "Filamento", pt: "Filamento", it: "Filamento", zh: "耗材", tr: "Filament", ru: "Филамент", pl: "Filament")))
            st.append(Stat(icon: "eurosign.circle.fill", value: lastFilamentCost.map { EnergyLog.money($0, r.currency) } ?? "?", label: lz(en: "Filament cost", de: "Filamentkosten", fr: "Coût filament", es: "Coste filamento", pt: "Custo filamento", it: "Costo filamento", zh: "耗材费用", tr: "Filament maliyeti", ru: "Стоимость филамента", pl: "Koszt filamentu"),
                          short: lz(en: "Cost", de: "Kosten", fr: "Coût", es: "Coste", pt: "Custo", it: "Costo", zh: "费用", tr: "Maliyet", ru: "Стоимость", pl: "Koszt")))
        }
        return Summary(total: EnergyLog.money(EnergyLog.cents(r.cost) + EnergyLog.cents(lastFilamentCost ?? 0), r.currency),
                       stats: st, caption: r.file.replacingOccurrences(of: ".gcode", with: "")
                        + (r.estimated ? " · " + lz(en: "estimated", de: "geschätzt", fr: "estimé", es: "estimado", pt: "estimado", it: "stimato", zh: "估算", tr: "tahmini", ru: "оценка", pl: "szacunkowo") : ""))
    }
    private var veryWide: Bool { tileWidth > 560 }

    /// One figure: symbol, value, label — every symbol in the same box, so
    /// the values of all figures sit on one line whatever the symbol's shape.
    private func statColumn(_ st: Stat, valueSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: st.icon).font(.system(size: 13, weight: .semibold))
                .foregroundColor(st.warn ? .orange : .accentColor)
                .frame(width: 18, height: 18, alignment: .leading)
            Text(st.value).font(.system(size: valueSize, weight: .bold, design: .rounded))
                .foregroundColor(st.warn ? .orange : .primary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(st.label).font(.caption2).foregroundColor(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    // The tile's inputs never change, so SwiftUI would keep its old body on a
    // language switch; reading the key makes it re-render at once.
    @AppStorage("app_language") private var appLanguage: String = "en"

    var body: some View {
        Button { showHistory = true } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.thinMaterial)
                RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.22), lineWidth: 1)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "bolt.fill").foregroundColor(.yellow).font(.caption)
                        Text(lz(en: "Last Print Cost", de: "Kosten letzter Druck", fr: "Coût dernière impression", es: "Coste última impresión", pt: "Custo da última impressão", it: "Costo ultima stampa", zh: "上次打印费用", tr: "Son baskı maliyeti", ru: "Стоимость последней печати", pl: "Koszt ostatniego druku"))
                            .font(.caption).fontWeight(.semibold)
                            .foregroundColor(.secondary).textCase(.uppercase).tracking(1)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                    }

                    if let sm = summary {
                        if tileWidth > 380 {
                            // Full width: the total on the left, its parts as
                            // small figures on the right — no empty half.
                            HStack(alignment: .center, spacing: 16) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(sm.total)
                                        .font(.system(size: 34, weight: .bold, design: .rounded))
                                        .foregroundColor(.primary)
                                        .minimumScaleFactor(0.5).lineLimit(1)
                                    Text(sm.caption).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                                }
                                .frame(maxWidth: veryWide ? tileWidth * 0.36 : .infinity, alignment: .leading)
                                if veryWide {
                                    // Landscape, full width: the figures spread
                                    // over the rest instead of a gap in the middle.
                                    HStack(alignment: .top, spacing: 14) {
                                        ForEach(sm.stats) { st in
                                            statColumn(st, valueSize: 17).frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                } else {
                                    HStack(alignment: .top, spacing: 14) {
                                        ForEach(sm.stats) { st in statColumn(st, valueSize: 15) }
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        } else if tileWidth > 215 {
                            // Medium (a phone upright, a third in landscape):
                            // total and parts on ONE line when every figure fits
                            // at full size — otherwise the total on top and the
                            // parts below. Never shrunk or cut.
                            ViewThatFits(in: .horizontal) {
                                VStack(alignment: .leading, spacing: 6) {
                                    // Spacers between: the figures spread over
                                    // the full width (ViewThatFits only counts
                                    // their minimum, so nothing gets squeezed).
                                    HStack(alignment: .center, spacing: 0) {
                                        Text(sm.total)
                                            .font(.system(size: 30, weight: .bold, design: .rounded))
                                            .foregroundColor(.primary).lineLimit(1)
                                            .fixedSize()
                                        ForEach(sm.stats) { st in
                                            Spacer(minLength: 14)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Image(systemName: st.icon).font(.system(size: 13, weight: .semibold))
                                                    .foregroundColor(st.warn ? .orange : .accentColor)
                                                    .frame(width: 18, height: 18, alignment: .leading)
                                                Text(st.value).font(.system(size: 15, weight: .bold, design: .rounded))
                                                    .foregroundColor(st.warn ? .orange : .primary).lineLimit(1)
                                                Text(st.short ?? st.label).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                                            }
                                            .fixedSize()
                                        }
                                    }
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(sm.total)
                                        .font(.system(size: 30, weight: .bold, design: .rounded))
                                        .foregroundColor(.primary)
                                        .minimumScaleFactor(0.5).lineLimit(1)
                                    HStack(alignment: .top, spacing: 8) {
                                        ForEach(sm.stats) { st in
                                            statColumn(st, valueSize: 14).frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            // The file name may be long: under both, cut if need be.
                            Text(sm.caption).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                        } else {
                            // Narrow (half width on a phone): the total, then
                            // one row per figure — symbol, value, label — all
                            // in the same columns, so they line up.
                            VStack(alignment: .leading, spacing: 8) {
                                Text(sm.total)
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                    .foregroundColor(.primary)
                                    .minimumScaleFactor(0.5).lineLimit(1)
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(sm.stats) { st in
                                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                                            Image(systemName: st.icon)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundColor(st.warn ? .orange : .accentColor)
                                                .frame(width: 14)
                                            Text(st.value)
                                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                                .foregroundColor(st.warn ? .orange : .primary)
                                                .lineLimit(1).minimumScaleFactor(0.7)
                                                .layoutPriority(1)
                                            Spacer(minLength: 4)
                                            Text(st.short ?? st.label).font(.caption2).foregroundColor(.secondary)
                                                .lineLimit(1).minimumScaleFactor(0.85)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            Text(sm.caption).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                        }
                    } else {
                        Text(loaded
                             ? lz(en: "No data yet", de: "Noch keine Daten", fr: "Pas encore de données", es: "Aún sin datos", pt: "Ainda sem dados", it: "Ancora nessun dato", zh: "暂无数据", tr: "Henüz veri yok", ru: "Пока нет данных", pl: "Brak danych")
                             : "…")
                            .font(.system(size: 15, weight: .medium)).foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileWidth = $0 }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showHistory, onDismiss: { Task { await load() } }) {
            EnergyHistoryView(sources: [EnergySource(baseURL: baseURL, apiKey: apiKey, dir: dir)])
        }
        .task(id: "\(baseURL)|\(isPrinting)") {
            // Both files are tiny, so polling every few seconds while the tile
            // is on screen is cheap — and the finished print shows up right away.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func load() async {
        // Status file first: tiny, and since the daemon mirrors the newest
        // print into it the (possibly multi-MB) history is only fetched when
        // an older daemon left no such entry.
        let status = await EnergyLog.liveStatus(baseURL: baseURL, apiKey: apiKey, dir: dir)
        var newest = status?.last
        // A print the app added afterwards may be newer than the script's last.
        // (Only the app's small file — not the whole history every 5 s.)
        let appFile = await EnergyLog.loadAppFile(baseURL: baseURL, apiKey: apiKey, dir: dir)
        let added = appFile.added.filter { !appFile.deleted.contains($0["started"] as? Int ?? -1) }
            .compactMap { d -> EnergyRecord? in
                guard let data = try? JSONSerialization.data(withJSONObject: d) else { return nil }
                return try? JSONDecoder().decode(EnergyRecord.self, from: data)
            }
            .max { $0.started < $1.started }
        if let a = added, a.started > (newest?.started ?? 0) { newest = a }
        if newest == nil {
            newest = await EnergyLog.load(baseURL: baseURL, apiKey: apiKey, dir: dir)
                .max { $0.started < $1.started }
        }
        var lastCost: Double? = nil, liveCost: Double? = nil
        if let r = newest {
            lastCost = await FilamentPricing.price(r, source: EnergySource(baseURL: baseURL, apiKey: apiKey, dir: dir)).total
        }
        if let l = status, l.printing {
            let parts = await FilamentPricing.costPerTool(grams: l.gramsPerTool, spools: l.spools, map: l.extruderMap, slicerPrices: l.slicerPricesKg)
            liveCost = FilamentPricing.total(of: parts.map(\.cost), grams: l.gramsPerTool)
        }
        await MainActor.run {
            last = newest; live = status; loaded = true
            lastFilamentCost = lastCost; liveFilamentCost = liveCost
        }
    }
}
