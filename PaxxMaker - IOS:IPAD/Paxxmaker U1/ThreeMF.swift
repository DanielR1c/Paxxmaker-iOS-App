import Foundation
import Compression
import simd

// MARK: - 3MF as a plain model
//
// Not every 3MF is a slicer project. CAD programs (and many uploads on
// Printables) export 3MF that only hold the shape — no settings, no plates.
// Those go onto the plate like an STL. Real projects (Orca, Bambu Studio,
// Snapmaker Orca: Metadata/project_settings.config) keep going to
// PaxxMaker-Connect as projects. PrusaSlicer projects carry no such file, so
// their shape lands on the plate too (their painting is not taken over).

/// Just enough ZIP to read a 3MF: stored and deflated entries.
nonisolated enum ZipReader {
    struct Entry { let method: UInt16; let compressed: Int; let size: Int; let local: Int }

    static func entries(_ d: Data) -> [String: Entry] {
        let n = d.count
        guard n >= 22 else { return [:] }
        func u16(_ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        // End of central directory: last 22 bytes plus up to 64 KB comment.
        var eocd = -1
        var i = n - 22
        let stop = max(0, n - 22 - 65_535)
        while i >= stop {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return [:] }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [String: Entry] = [:]
        for _ in 0..<count {
            guard p + 46 <= n, u32(p) == 0x0201_4b50 else { break }
            let nameLen = u16(p + 28), extra = u16(p + 30), comment = u16(p + 32)
            guard p + 46 + nameLen <= n else { break }
            let name = String(decoding: d[(d.startIndex + p + 46)..<(d.startIndex + p + 46 + nameLen)], as: UTF8.self)
            out[name] = Entry(method: UInt16(u16(p + 10)), compressed: u32(p + 20), size: u32(p + 24), local: u32(p + 42))
            p += 46 + nameLen + extra + comment
        }
        return out
    }

    static func read(_ name: String, in d: Data, entries: [String: Entry]? = nil) -> Data? {
        let all = entries ?? self.entries(d)
        // Names in 3MF relations start with "/"; the archive has none.
        guard let e = all[name] ?? all[String(name.drop(while: { $0 == "/" }))] else { return nil }
        func u16(_ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
        guard e.local + 30 <= d.count else { return nil }
        let start = e.local + 30 + u16(e.local + 26) + u16(e.local + 28)
        guard start + e.compressed <= d.count else { return nil }
        let raw = d[(d.startIndex + start)..<(d.startIndex + start + e.compressed)]
        switch e.method {
        case 0: return Data(raw)
        case 8:
            guard e.size > 0 else { return Data() }
            var out = Data(count: e.size)
            let written = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, e.compressed,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            return written == e.size ? out : nil
        default: return nil
        }
    }
}

nonisolated enum ThreeMF {
    /// A slicer project PaxxMaker-Connect can slice as it is.
    static func isProject(_ data: Data) -> Bool {
        ZipReader.entries(data)["Metadata/project_settings.config"] != nil
    }

    /// Every object the file builds, as one mesh in millimetres.
    static func mesh(from data: Data, name: String) throws -> TriMesh {
        let entries = ZipReader.entries(data)
        guard !entries.isEmpty, let root = ZipReader.read("3D/3dmodel.model", in: data, entries: entries)
        else { throw ModelFileError.unreadable }
        // Progress: the model parts' unpacked size, ~45 bytes per vertex or triangle.
        let total = entries.filter { $0.key.hasSuffix(".model") }.reduce(0) { $0 + $1.value.size }
        let counter = ElementCounter(expected: max(1, total / 45))
        var files: [String: ModelFile] = [:]
        func file(_ path: String) -> ModelFile? {
            if let f = files[path] { return f }
            guard let d = path == "" ? root : ZipReader.read(path, in: data, entries: entries) else { return nil }
            let f = ModelFile.parse(d, counter: counter)
            files[path] = f
            return f
        }
        guard let main = file("") else { throw ModelFileError.unreadable }
        var mesh = TriMesh()
        mesh.name = name
        var guardDepth = 0
        func emit(_ id: String, in path: String, _ m: simd_float4x4) {
            guardDepth += 1; defer { guardDepth -= 1 }
            guard guardDepth < 16, let f = file(path), let o = f.objects[id] else { return }
            let s = f.unitScale
            for t in o.triangles where t.0 < o.vertices.count && t.1 < o.vertices.count && t.2 < o.vertices.count {
                for v in [o.vertices[t.0], o.vertices[t.1], o.vertices[t.2]] {
                    let w = m * SIMD4(v * s, 1)
                    mesh.vertices.append(SIMD3(w.x, w.y, w.z))
                }
            }
            for c in o.components { emit(c.id, in: c.path ?? path, m * c.transform) }
        }
        for item in main.build { emit(item.id, in: item.path ?? "", item.transform) }
        guard mesh.triangleCount > 0 else { throw ModelFileError.empty }
        return mesh
    }

    /// One model part of the archive (3D/3dmodel.model or 3D/Objects/…).
    final class ModelFile: NSObject, XMLParserDelegate {
        struct Component { let id: String; let path: String?; let transform: simd_float4x4 }
        struct Object { var vertices: [SIMD3<Float>] = []; var triangles: [(Int, Int, Int)] = []; var components: [Component] = [] }
        var objects: [String: Object] = [:]
        var build: [Component] = []
        var unitScale: Float = 1
        private var current: String?
        fileprivate var counter: ElementCounter?

        fileprivate static func parse(_ d: Data, counter: ElementCounter? = nil) -> ModelFile {
            let f = ModelFile()
            f.counter = counter
            let p = XMLParser(data: d)
            p.delegate = f
            p.parse()
            return f
        }

        /// 3MF writes "m00 m01 m02 m10 m11 m12 m20 m21 m22 m30 m31 m32" for
        /// row vectors (p' = p · M); here as a column-vector matrix.
        static func matrix(_ s: String?) -> simd_float4x4 {
            let v = (s ?? "").split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).compactMap { Float($0) }
            guard v.count == 12 else { return matrix_identity_float4x4 }
            return simd_float4x4(columns: (SIMD4(v[0], v[1], v[2], 0), SIMD4(v[3], v[4], v[5], 0),
                                           SIMD4(v[6], v[7], v[8], 0), SIMD4(v[9], v[10], v[11], 1)))
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes a: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            func attr(_ k: String) -> String? { a[k] ?? a.first { $0.key.hasSuffix(":" + k) }?.value }
            switch name {
            case "model":
                switch (a["unit"] ?? "millimeter").lowercased() {
                case "micron": unitScale = 0.001
                case "centimeter": unitScale = 10
                case "inch": unitScale = 25.4
                case "foot": unitScale = 304.8
                case "meter": unitScale = 1000
                default: unitScale = 1
                }
            case "object":
                current = a["id"]
                if let id = current, objects[id] == nil { objects[id] = Object() }
            case "vertex":
                counter?.step()
                guard let id = current, let x = Float(a["x"] ?? ""), let y = Float(a["y"] ?? ""), let z = Float(a["z"] ?? "") else { return }
                objects[id]?.vertices.append(SIMD3(x, y, z))
            case "triangle":
                counter?.step()
                guard let id = current, let v1 = Int(a["v1"] ?? ""), let v2 = Int(a["v2"] ?? ""), let v3 = Int(a["v3"] ?? "") else { return }
                objects[id]?.triangles.append((v1, v2, v3))
            case "component":
                guard let id = current, let ref = a["objectid"] else { return }
                objects[id]?.components.append(Component(id: ref, path: attr("path"), transform: Self.matrix(a["transform"])))
            case "item":
                guard let ref = a["objectid"] else { return }
                build.append(Component(id: ref, path: attr("path"), transform: Self.matrix(a["transform"])))
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if (elementName.split(separator: ":").last.map(String.init) ?? elementName) == "object" { current = nil }
        }
    }
}

/// Counts parsed vertices and triangles against an estimate for the badge.
nonisolated final class ElementCounter {
    private let expected: Int
    private var seen = 0
    private var ticker = ProgressTicker()
    init(expected: Int) { self.expected = expected }
    func step() {
        seen += 1
        if seen & 0x3FFF == 0 { ticker.tick(Double(seen) / Double(expected)) }
    }
}
