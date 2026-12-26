import SwiftUI

/// Huella de una carátula: forma (8×8 en grises) y color medio. Con solo la forma, las carátulas claras y
/// planas se confundían entre sí.
struct CoverSig: Equatable {
    var hash: UInt64
    var r: Int, g: Int, b: Int

    func similar(_ o: CoverSig) -> Bool {
        (hash ^ o.hash).nonzeroBitCount <= 3 && abs(r - o.r) + abs(g - o.g) + abs(b - o.b) < 45
    }

    var text: String { "\(hash),\(r),\(g),\(b)" }

    init(hash: UInt64, r: Int, g: Int, b: Int) { self.hash = hash; self.r = r; self.g = g; self.b = b }

    init?(text: String) {
        let p = text.split(separator: ",").map(String.init)
        guard p.count == 4, let h = UInt64(p[0]), let r = Int(p[1]), let g = Int(p[2]), let b = Int(p[3]) else { return nil }
        self.init(hash: h, r: r, g: g, b: b)
    }
}

/// Huella pequeña de la carátula de cada canción. Sirve para juntar las canciones que tienen
/// la misma carátula aunque no tengan nombre de álbum (como hace Apple Music con los álbumes).
@MainActor
final class CoverSignatures: ObservableObject {
    static let shared = CoverSignatures()

    /// Sube cuando hay huellas nuevas, para que las listas se vuelvan a ordenar.
    @Published private(set) var version = 0
    private(set) var sig: [UUID: CoverSig] = [:]
    private var none: Set<UUID> = []
    private var running = false
    var isRunning: Bool { running }
    private let key = "coverSigs3"

    init() {
        let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        for (k, v) in saved {
            guard let id = UUID(uuidString: k) else { continue }
            if let n = CoverSig(text: v) { sig[id] = n }
        }
        NotificationCenter.default.addObserver(forName: .coverUpdated, object: nil, queue: .main) { [weak self] note in
            guard let s = note.object as? String, let id = UUID(uuidString: s) else { return }
            Task { @MainActor in self?.forget(id) }
        }
    }

    private func forget(_ id: UUID) {
        sig[id] = nil
        none.remove(id)
    }

    private func save() {
        var out: [String: String] = [:]
        for (id, n) in sig { out[id.uuidString] = n.text }
        UserDefaults.standard.set(out, forKey: key)
    }

    /// Calcula en segundo plano las huellas que falten.
    func ensure(_ tracks: [Track]) {
        guard !running, !LowPower.isOn else { return }
        let todo = tracks.filter { sig[$0.id] == nil && !none.contains($0.id) }
        guard !todo.isEmpty else { return }
        running = true
        Task { [weak self] in
            var count = 0
            var start = 0
            while start < todo.count {
                let chunk = Array(todo[start..<min(start + 6, todo.count)])
                start += 6
                var results: [(UUID, CoverSig?)] = []
                await withTaskGroup(of: (UUID, CoverSig?).self) { group in
                    for t in chunk {
                        group.addTask {
                            guard let img = await ArtworkCache.shared.localImage(for: t, maxPixel: 64) else {
                                return (t.id, nil)
                            }
                            return (t.id, CoverSignatures.hash(img))
                        }
                    }
                    for await r in group { results.append(r) }
                }
                guard let self else { return }
                for (id, h) in results {
                    if let h { self.sig[id] = h } else { self.none.insert(id) }
                }
                count += chunk.count
                if count >= 120 { count = 0; self.version += 1 }
            }
            guard let self else { return }
            self.save()
            self.running = false
            self.version += 1
        }
    }

    /// Forma de la imagen (8×8 grises, cada punto más claro o más oscuro que el promedio) y su color medio.
    nonisolated static func hash(_ image: UIImage) -> CoverSig? {
        guard let cg = image.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 64)
        var ok = false
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 8, height: 8, bitsPerComponent: 8,
                                      bytesPerRow: 8, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            ok = true
        }
        guard ok else { return nil }
        let avg = px.reduce(0) { $0 + Int($1) } / 64
        var h: UInt64 = 0
        for (i, v) in px.enumerated() where Int(v) >= avg { h |= (1 as UInt64) << UInt64(i) }

        var rgb = [UInt8](repeating: 0, count: 8 * 8 * 4)
        var okColor = false
        rgb.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 8, height: 8, bitsPerComponent: 8,
                                      bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            okColor = true
        }
        guard okColor else { return nil }
        var r = 0, g = 0, b = 0
        for i in 0..<64 { r += Int(rgb[i * 4]); g += Int(rgb[i * 4 + 1]); b += Int(rgb[i * 4 + 2]) }
        return CoverSig(hash: h, r: r / 64, g: g / 64, b: b / 64)
    }

    private func norm(_ s: String?) -> String {
        (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    /// Orden por artista como en Apple Music: dentro de cada artista, los álbumes completos juntos.
    /// Una canción sin nombre de álbum se junta con las que tienen la misma carátula.
    func artistSorted(_ list: [Track]) -> [Track] {
        var byArtist: [String: [Track]] = [:]
        for t in list {
            byArtist[t.primaryArtist.trimmingCharacters(in: .whitespaces).folded, default: []].append(t)
        }
        let artists = byArtist.keys.sorted { a, b in
            if a.isEmpty != b.isEmpty { return !a.isEmpty }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }

        var out: [Track] = []
        out.reserveCapacity(list.count)
        for artist in artists {
            let ts = byArtist[artist] ?? []
            let n = ts.count
            var parent = Array(0..<n)
            func find(_ x: Int) -> Int {
                var x = x
                while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
                return x
            }
            let albums = ts.map { norm($0.album) }
            for i in 0..<n {
                for j in (i + 1)..<max(n, i + 1) {
                    var same = false
                    if !albums[i].isEmpty && albums[i] == albums[j] {
                        same = true
                    } else if let a = sig[ts[i].id], let b = sig[ts[j].id], a.similar(b) {
                        // Misma carátula = mismo álbum, aunque el nombre del álbum sea distinto.
                        same = true
                    }
                    if same { parent[find(i)] = find(j) }
                }
            }
            var groups: [Int: [Track]] = [:]
            var label: [Int: String] = [:]
            for i in 0..<n {
                let r = find(i)
                groups[r, default: []].append(ts[i])
                let candidate = (ts[i].album ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                    ? ts[i].title : (ts[i].album ?? "")
                if let cur = label[r] {
                    // Si el grupo tiene nombre de álbum, ese manda.
                    let curIsAlbum = !norm(cur).isEmpty && ts.contains { ($0.album ?? "") == cur }
                    let candIsAlbum = !norm(ts[i].album).isEmpty
                    if candIsAlbum && !curIsAlbum { label[r] = candidate }
                    else if candIsAlbum == curIsAlbum,
                            candidate.localizedCaseInsensitiveCompare(cur) == .orderedAscending {
                        label[r] = candidate
                    }
                } else {
                    label[r] = candidate
                }
            }
            let order = groups.keys.sorted {
                (label[$0] ?? "").localizedCaseInsensitiveCompare(label[$1] ?? "") == .orderedAscending
            }
            for r in order {
                out.append(contentsOf: (groups[r] ?? []).sorted {
                    $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                })
            }
        }
        return out
    }
}
