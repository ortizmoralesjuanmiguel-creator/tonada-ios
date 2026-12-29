import SwiftUI
import UIKit
import AVFoundation

// MARK: - Datos

struct YTVideo: Identifiable, Hashable {
    let id: String          // identificador del video
    let title: String
    let channel: String
    let duration: Double    // segundos
    var thumbURL: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }

    var durationText: String {
        let t = Int(duration)
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
            : String(format: "%d:%02d", t / 60, t % 60)
    }
}

enum YTError: LocalizedError {
    case search, noAudio, download
    var errorDescription: String? {
        switch self {
        case .search: return "No pude buscar en YouTube. Revisa tu conexión e inténtalo de nuevo."
        case .noAudio: return "YouTube no me dio el audio de ese video. Prueba con otro."
        case .download: return "La descarga falló. Inténtalo de nuevo."
        }
    }
}

// MARK: - Servicio (búsqueda y descarga)

enum YouTubeService {
    /// Los videos de más de 15 minutos no se muestran.
    static let maxDuration: Double = 15 * 60

    private static let webContext: [String: Any] = [
        "client": ["clientName": "WEB", "clientVersion": "2.20250925.01.00", "hl": "es", "gl": "US"]
    ]

    // MARK: Búsqueda

    /// Devuelve los videos (≤ 15 min) y el token para pedir la página siguiente.
    static func search(_ text: String, continuation: String? = nil) async throws -> (videos: [YTVideo], next: String?) {
        var body: [String: Any] = ["context": webContext]
        if let continuation {
            body["continuation"] = continuation
        } else {
            body["query"] = text
            body["params"] = "EgIQAQ%3D%3D"   // solo videos
        }
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false") else { throw YTError.search }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) else { throw YTError.search }

        var videos: [YTVideo] = []
        var token: String?
        walk(json) { dict in
            if let renderer = dict["videoRenderer"] as? [String: Any], let v = parse(renderer) { videos.append(v) }
            if token == nil,
               let cmd = (dict["continuationCommand"] as? [String: Any])?["token"] as? String { token = cmd }
        }
        var seen = Set<String>()
        videos = videos.filter { seen.insert($0.id).inserted }
        return (videos, token)
    }

    /// Recorre todo el JSON buscando diccionarios.
    private static func walk(_ node: Any, _ visit: ([String: Any]) -> Void) {
        if let d = node as? [String: Any] {
            visit(d)
            for (_, v) in d { walk(v, visit) }
        } else if let a = node as? [Any] {
            for v in a { walk(v, visit) }
        }
    }

    private static func parse(_ r: [String: Any]) -> YTVideo? {
        guard let id = r["videoId"] as? String else { return nil }
        // Sin duración = directo o estreno: se descartan.
        guard let lengthText = (r["lengthText"] as? [String: Any])?["simpleText"] as? String,
              let seconds = seconds(from: lengthText), seconds > 0, seconds <= maxDuration else { return nil }
        let title = ((r["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        let channel = ((r["ownerText"] as? [String: Any])?["runs"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        guard !title.isEmpty else { return nil }
        return YTVideo(id: id, title: title, channel: channel, duration: seconds)
    }

    private static func seconds(from text: String) -> Double? {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty, parts.count == text.split(separator: ":").count else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    // MARK: Título y artista

    /// De "Artista - Canción (Official Video)" saca artista y canción.
    static func names(for video: YTVideo) -> (title: String, artist: String, fromTitle: Bool) {
        var t = video.title
        let junk = "(official|oficial|video|v[ií]deo|lyric|lyrics|letra|audio|visualizer|visualiser|hd|4k|hq|m/v|mv|clip|explicit|remaster)"
        for pattern in ["\\([^)]*\(junk)[^)]*\\)", "\\[[^\\]]*\(junk)[^\\]]*\\]"] {
            t = t.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        for sep in [" - ", " – ", " — ", " | "] {
            if let r = t.range(of: sep) {
                let a = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let b = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !a.isEmpty, !b.isEmpty { return (b, a, true) }
            }
        }
        var channel = video.channel
        for suffix in [" - Topic", "VEVO", "Vevo", " Official", " Oficial"] where channel.hasSuffix(suffix) {
            channel = String(channel.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        return (t.isEmpty ? video.title : t, channel, false)
    }

    // MARK: Audio

    private struct ClientProfile {
        let name: String
        let number: Int
        let version: String
        let userAgent: String
        let extra: [String: Any]
    }

    private static let profiles: [ClientProfile] = [
        ClientProfile(
            name: "ANDROID_VR", number: 28, version: "1.60.19",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            extra: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "osName": "Android",
                    "osVersion": "12L", "androidSdkVersion": 32]),
        ClientProfile(
            name: "IOS", number: 5, version: "20.10.4",
            userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]),
        ClientProfile(
            name: "ANDROID", number: 3, version: "20.10.38",
            userAgent: "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip",
            extra: ["osName": "Android", "osVersion": "11", "androidSdkVersion": 30])
    ]

    struct AudioStream {
        let url: URL
        let length: Int?
        let userAgent: String
    }

    /// Pide a YouTube la dirección directa del audio (AAC/m4a).
    static func audioStream(for id: String) async throws -> AudioStream {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { throw YTError.noAudio }
        for p in profiles {
            var client: [String: Any] = ["clientName": p.name, "clientVersion": p.version, "hl": "es", "gl": "US"]
            for (k, v) in p.extra { client[k] = v }
            let body: [String: Any] = ["videoId": id, "context": ["client": client],
                                       "contentCheckOk": true, "racyCheckOk": true]
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(p.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(String(p.number), forHTTPHeaderField: "X-YouTube-Client-Name")
            req.setValue(p.version, forHTTPHeaderField: "X-YouTube-Client-Version")
            req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)

            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let streaming = json["streamingData"] as? [String: Any],
                  let formats = streaming["adaptiveFormats"] as? [[String: Any]] else { continue }

            let audio = formats.filter {
                (($0["mimeType"] as? String) ?? "").hasPrefix("audio/mp4") && $0["url"] is String
            }
            // Se prefiere el m4a normal de 128 kbps (itag 140); si no, el de mayor calidad.
            let best = audio.first { ($0["itag"] as? Int) == 140 }
                ?? audio.max { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }
            guard let f = best, let s = f["url"] as? String, let url = URL(string: s) else { continue }
            let length = (f["contentLength"] as? String).flatMap { Int($0) }
            return AudioStream(url: url, length: length, userAgent: p.userAgent)
        }
        throw YTError.noAudio
    }

    /// Descarga el audio en trozos pequeños (YouTube corta las descargas largas de una vez).
    static func download(_ stream: AudioStream, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: dest) else { throw YTError.download }
        defer { try? handle.close() }

        let chunk = 1_000_000
        var offset = 0
        while true {
            if Task.isCancelled { throw YTError.download }
            var req = URLRequest(url: stream.url)
            req.timeoutInterval = 30
            req.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
            let end = offset + chunk - 1
            req.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            // Cada trozo se intenta hasta 4 veces; sin internet se espera a que vuelva.
            var got: (Data, HTTPURLResponse)?
            for attempt in 0..<4 {
                while await !NetworkMonitor.shared.online {
                    if Task.isCancelled { throw YTError.download }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                if let (d, r) = try? await URLSession.shared.data(for: req),
                   let h = r as? HTTPURLResponse, h.statusCode == 200 || h.statusCode == 206, !d.isEmpty {
                    got = (d, h)
                    break
                }
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
            }
            guard let (data, http) = got else { throw YTError.download }
            try? handle.write(contentsOf: data)
            offset += data.count

            var total = stream.length
            if total == nil,
               let range = http.value(forHTTPHeaderField: "Content-Range"),
               let last = range.split(separator: "/").last, let t = Int(last) { total = t }
            if let total {
                progress(min(1, Double(offset) / Double(total)))
                if offset >= total { break }
            } else if http.statusCode == 200 || data.count < chunk {
                break
            }
        }
    }

    // MARK: Carátula

    struct CoverInfo {
        var image: Data?
        var album: String?
        var year: Int?
    }

    /// Primero busca la carátula en internet (iTunes); si no hay, usa la miniatura del propio video.
    static func cover(for video: YTVideo, title: String, artist: String, fromTitle: Bool) async -> CoverInfo {
        var info = CoverInfo()
        if let hit = await itunes(title: title, artist: artist, checkArtist: fromTitle) {
            info.album = hit.album
            info.year = hit.year
            info.image = hit.image
        }
        if info.image == nil { info.image = await thumbnail(for: video.id) }
        return info
    }

    private static func itunes(title: String, artist: String, checkArtist: Bool) async
        -> (image: Data, album: String?, year: Int?)? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: [artist, title].filter { !$0.isEmpty }.joined(separator: " ")),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = comps?.url else { return nil }
        struct Reply: Decodable {
            struct Item: Decodable {
                let trackName: String?
                let artistName: String?
                let collectionName: String?
                let releaseDate: String?
                let artworkUrl100: String?
            }
            let results: [Item]
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        let wantTitle = title.folded
        let wantArtist = artist.folded
        let hit = reply.results.first { item in
            guard let n = item.trackName?.folded, !n.isEmpty, item.artworkUrl100 != nil else { return false }
            guard n == wantTitle || n.contains(wantTitle) || wantTitle.contains(n) else { return false }
            if checkArtist, !wantArtist.isEmpty, let a = item.artistName?.folded {
                return a.contains(wantArtist) || wantArtist.contains(a)
            }
            return true
        }
        guard let item = hit, let small = item.artworkUrl100,
              let imageURL = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")) else { return nil }
        var imgReq = URLRequest(url: imageURL)
        imgReq.timeoutInterval = 10
        guard let (img, _) = try? await URLSession.shared.data(for: imgReq),
              let jpeg = square(img) else { return nil }
        return (jpeg, item.collectionName, item.releaseDate.flatMap { Int($0.prefix(4)) })
    }

    /// Miniatura de YouTube recortada en cuadrado, desde el centro.
    private static func thumbnail(for id: String) async -> Data? {
        for name in ["maxresdefault", "sddefault", "mqdefault"] {
            guard let url = URL(string: "https://i.ytimg.com/vi/\(id)/\(name).jpg") else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let jpeg = square(data) else { continue }
            return jpeg
        }
        return nil
    }

    /// Recorta al cuadrado (centro) y devuelve JPEG de 1000 px como máximo.
    static func square(_ data: Data) -> Data? {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        // Las miniaturas 4:3 traen franjas negras arriba y abajo: se recorta el centro de verdad.
        var side = min(w, h)
        if abs(Double(w) / Double(h) - 4.0 / 3.0) < 0.02 { side = Int(Double(h) * 0.75) }
        let rect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        guard let cropped = cg.cropping(to: rect) else { return nil }
        let px = min(side, 1000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: px, height: px), format: format)
        let out = renderer.image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: 0, width: px, height: px))
        }
        return out.jpegData(compressionQuality: 0.9)
    }
}

// MARK: - Modelo

@MainActor
final class YouTubeModel: ObservableObject {
    @Published var results: [YTVideo] = []
    @Published var searching = false
    @Published var loadingMore = false
    @Published var searched = false
    @Published var failed = false
    @Published var busy: Set<String> = []
    @Published var progress: [String: Double] = [:]
    @Published var saved: Set<String> = []
    private var next: String?
    private var lastQuery = ""

    func search(_ raw: String) async {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searching = true
        failed = false
        searched = true
        results = []
        next = nil
        lastQuery = text
        defer { searching = false }
        do {
            var found: [YTVideo] = []
            var token: String?
            var first = true
            // Si los filtros dejan pocos resultados, se piden más páginas (hasta 3).
            for _ in 0..<3 {
                let page = try await YouTubeService.search(text, continuation: first ? nil : token)
                first = false
                found += page.videos
                token = page.next
                if found.count >= 8 || token == nil { break }
            }
            results = found
            next = token
        } catch {
            failed = true
        }
    }

    func loadMore() async {
        guard !loadingMore, !searching, let token = next else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await YouTubeService.search(lastQuery, continuation: token) else { return }
        let known = Set(results.map { $0.id })
        results += page.videos.filter { !known.contains($0.id) }
        next = page.next
    }

    func isSaved(_ v: YTVideo, library: LibraryStore) -> Bool {
        let n = YouTubeService.names(for: v)
        return saved.contains(v.id) || library.existing(title: n.title, artist: n.artist, duration: v.duration) != nil
    }

    func save(_ video: YTVideo, play: Bool, library: LibraryStore, player: PlayerService) async {
        guard !busy.contains(video.id) else { return }
        let n = YouTubeService.names(for: video)

        if let existing = library.existing(title: n.title, artist: n.artist, duration: video.duration) {
            saved.insert(video.id)
            if play { player.play(existing, in: library.tracks) }
            return
        }

        busy.insert(video.id)
        progress[video.id] = 0
        defer { busy.remove(video.id); progress[video.id] = nil }

        do {
            let stream = try await YouTubeService.audioStream(for: video.id)
            let target = library.freshMusicFile(
                base: n.artist.isEmpty ? n.title : "\(n.artist) - \(n.title)", ext: "m4a")
            let id = video.id
            do {
                try await YouTubeService.download(stream, to: target.url) { value in
                    Task { @MainActor in self.progress[id] = value }
                }
            } catch {
                try? FileManager.default.removeItem(at: target.url)
                throw error
            }
            // Duración real del archivo (la del video puede traer segundos de más).
            let real = (try? await AVURLAsset(url: target.url).load(.duration).seconds) ?? video.duration
            let duration = real.isFinite && real > 0 ? real : video.duration

            let cover = await YouTubeService.cover(for: video, title: n.title, artist: n.artist, fromTitle: n.fromTitle)
            let track = library.register(fileName: target.name, title: n.title, artist: n.artist,
                                         duration: duration, cover: cover.image,
                                         album: cover.album, year: cover.year)
            ToastCenter.show("Se añadió «\(track.title)» a la biblioteca")
            saved.insert(video.id)
            if play { player.play(track, in: library.tracks) }
        } catch {
            ToastCenter.show((error as? LocalizedError)?.errorDescription ?? "No pude descargar esa canción.")
        }
    }
}

// MARK: - Pantalla

struct YouTubeSearchView: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var providers: ProviderStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @StateObject private var model = YouTubeModel()
    @State private var query = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ScreenTitle(text: "Buscar").padding(.top, 14)

                FieldBox {
                    HStack(spacing: 10) {
                        TextField("", text: $query,
                                  prompt: Text("Canción o artista en YouTube…").foregroundColor(Palette.secondaryText))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit(send)
                        if !query.isEmpty {
                            Button {
                                query = ""
                                model.results = []
                                model.searched = false
                                model.failed = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(Palette.secondaryText)
                            }
                            .buttonStyle(PressScaleStyle())
                            Button(action: send) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundStyle(themes.theme.accent)
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                }

                NavigationLink {
                    ProvidersView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.rectangle.fill")
                        Text(providers.label(ProviderStore.youtubeID)).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    }
                    .font(.inter(16, .semibold)).tracking(-0.3)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(height: 46)
                    .background(Palette.field, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())

                content

                BottomSpacer()
            }
            .padding(.horizontal, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var content: some View {
        if model.searching {
            HStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("Buscando…").font(.inter(17, .medium)).foregroundStyle(Palette.secondaryText)
            }
            .padding(.top, 20)
        } else if model.failed {
            HintCard(title: NetworkMonitor.shared.online ? "No pude buscar" : "Sin conexión",
                     text: NetworkMonitor.shared.online
                        ? "No hubo respuesta de YouTube. Inténtalo otra vez en un momento."
                        : "Conéctate a internet para buscar. Tu música guardada sigue disponible.")
        } else if model.results.isEmpty {
            if model.searched {
                Text("No encontré canciones de menos de 15 minutos.")
                    .font(.inter(17)).foregroundStyle(Palette.secondaryText)
            } else {
                HintCard(title: "Busca en YouTube",
                         text: "Escribe una canción o artista. Toca un resultado para descargarlo y escucharlo. Solo aparecen videos de hasta 15 minutos.")
            }
        } else {
            ForEach(Array(model.results.enumerated()), id: \.element.id) { index, video in
                YouTubeRow(video: video, model: model)
                    .onAppear {
                        if index >= model.results.count - 4 { Task { await model.loadMore() } }
                    }
            }
            if model.loadingMore {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        }
    }

    private func send() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
        Task { await model.search(q) }
    }
}

struct YouTubeRow: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let video: YTVideo
    @ObservedObject var model: YouTubeModel

    var body: some View {
        let busy = model.busy.contains(video.id)
        let saved = model.isSaved(video, library: library)

        HStack(spacing: 8) {
            Button {
                Task { await model.save(video, play: true, library: library, player: player) }
            } label: {
                HStack(spacing: 16) {
                    AsyncImage(url: video.thumbURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            ArtworkPlaceholder(size: 64, seed: video.title)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(video.title)
                            .font(.inter(19, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        Text(video.channel.isEmpty ? video.durationText : "\(video.channel) · \(video.durationText)")
                            .font(.inter(16, .medium)).tracking(-0.3)
                            .foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())

            Button {
                Task { await model.save(video, play: false, library: library, player: player) }
            } label: {
                ZStack {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: saved ? "checkmark.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 26))
                            .foregroundStyle(saved ? AnyShapeStyle(themes.theme.accent) : AnyShapeStyle(Palette.secondaryText))
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(PressScaleStyle())
            .disabled(busy || saved)
        }
    }
}
