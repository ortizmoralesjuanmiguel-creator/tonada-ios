import SwiftUI
import AVFoundation
import UIKit

// MARK: - Paleta

enum Palette {
    static let background = Color(red: 0.082, green: 0.043, blue: 0.063)
    static let glow = Color(red: 0.27, green: 0.075, blue: 0.13)
    static let card = Color(red: 0.165, green: 0.102, blue: 0.125)
    static let field = Color(red: 0.17, green: 0.11, blue: 0.135)
    static let bar = Color(red: 0.11, green: 0.075, blue: 0.09)
    static let chip = Color.white.opacity(0.10)
    static let secondaryText = Color.white.opacity(0.55)
}

let accent = Color(red: 1.0, green: 0.58, blue: 0.36)

// MARK: - Tipografía (Inter, licencia OFL)

enum InterWeight {
    case regular, medium, semibold, bold, extrabold

    var fontName: String {
        switch self {
        case .regular: return "Inter24pt-Regular"
        case .medium: return "Inter24pt-Medium"
        case .semibold: return "Inter24pt-SemiBold"
        case .bold: return "Inter24pt-Bold"
        case .extrabold: return "Inter24pt-ExtraBold"
        }
    }
}

extension Font {
    static func inter(_ size: CGFloat, _ weight: InterWeight = .regular) -> Font {
        .custom(weight.fontName, size: size)
    }
}

// MARK: - Fondo

struct Backdrop: View {
    var glow: Bool = false

    var body: some View {
        ZStack(alignment: .top) {
            Palette.background
            if glow {
                LinearGradient(
                    colors: [Palette.glow, Palette.background.opacity(0)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 420)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Carátulas

extension Notification.Name {
    static let coverUpdated = Notification.Name("coverUpdated")
}

@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let cache = NSCache<NSString, UIImage>()
    private var failedOnline = Set<String>()

    /// Orden: carátula incrustada en el archivo, imagen guardada, y por último búsqueda en internet.
    func image(for track: Track) async -> UIImage? {
        let key = track.id.uuidString
        if let hit = cache.object(forKey: key as NSString) { return hit }

        if let img = await embedded(for: track) { return store(img, key: key) }

        if let data = try? Data(contentsOf: track.coverURL), let img = UIImage(data: data) {
            // Las miniaturas de Telegram son pequeñas: intenta mejorarlas con una portada más grande.
            if img.size.width < 320, !failedOnline.contains(key),
               let better = await Self.onlineCover(for: track), let bigger = UIImage(data: better) {
                try? better.write(to: track.coverURL, options: .atomic)
                return store(bigger, key: key)
            }
            failedOnline.insert(key)
            return store(img, key: key)
        }

        if !failedOnline.contains(key), let data = await Self.onlineCover(for: track),
           let img = UIImage(data: data) {
            try? data.write(to: track.coverURL, options: .atomic)
            return store(img, key: key)
        }
        // Mientras buscábamos, otra tarea pudo guardar la carátula (por ejemplo, la de Telegram).
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let data = try? Data(contentsOf: track.coverURL), let img = UIImage(data: data) {
            return store(img, key: key)
        }
        failedOnline.insert(key)
        return nil
    }

    /// Guarda una imagen descargada (por ejemplo, la miniatura de Telegram) como carátula de la canción.
    func saveCover(from url: URL, for track: Track) {
        guard let data = try? Data(contentsOf: url), UIImage(data: data) != nil else { return }
        try? data.write(to: track.coverURL, options: .atomic)
        cache.removeObject(forKey: track.id.uuidString as NSString)
        failedOnline.remove(track.id.uuidString)
        NotificationCenter.default.post(name: .coverUpdated, object: nil)
    }

    private func store(_ img: UIImage, key: String) -> UIImage {
        let small = img.preparingThumbnail(of: CGSize(width: 800, height: 800)) ?? img
        cache.setObject(small, forKey: key as NSString)
        return small
    }

    private func embedded(for track: Track) async -> UIImage? {
        let asset = AVURLAsset(url: track.url)
        guard let items = try? await asset.load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(
                from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
              let data = try? await item.load(.dataValue) else { return nil }
        return UIImage(data: data)
    }

    /// Busca la portada en el catálogo público de iTunes cuando el archivo no trae ninguna.
    private static func onlineCover(for track: Track) async -> Data? {
        let term = [track.artist, track.title].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return nil }
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps?.url else { return nil }

        struct Reply: Decodable {
            struct Item: Decodable { let artworkUrl100: String? }
            let results: [Item]
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let small = reply.results.first?.artworkUrl100 else { return nil }
        let big = small.replacingOccurrences(of: "100x100", with: "600x600")
        guard let imageURL = URL(string: big),
              let (img, _) = try? await URLSession.shared.data(from: imageURL) else { return nil }
        return img
    }
}

struct ArtworkPlaceholder: View {
    let size: CGFloat
    let seed: String

    var body: some View {
        let hue = Double(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360.0
        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(hue: hue, saturation: 0.45, brightness: 0.6),
                         Color(hue: (hue + 0.1).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.32)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "music.note")
                .font(.system(size: size * 0.38))
                .foregroundStyle(.white.opacity(0.8)))
    }
}

/// Carátula del archivo (si la tiene) o un degradado generado a partir del título.
struct ArtworkView: View {
    let track: Track?
    let size: CGFloat
    var radius: CGFloat? = nil
    var seed: String = ""

    @State private var image: UIImage?

    var body: some View {
        let corner = radius ?? size * 0.2
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ArtworkPlaceholder(size: size, seed: track?.title ?? seed)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: track?.id) {
            image = nil
            if let track, let found = await ArtworkCache.shared.image(for: track) {
                image = found
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coverUpdated)) { _ in
            guard let track else { return }
            Task {
                // Solo se reemplaza si hay imagen: una búsqueda antigua que termina tarde no debe borrarla.
                if let found = await ArtworkCache.shared.image(for: track) { image = found }
            }
        }
    }
}

// MARK: - Componentes comunes

struct ScreenTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.inter(40, .bold))
            .tracking(-1.5)
            .foregroundStyle(.white)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.inter(26, .bold))
            .tracking(-0.8)
            .foregroundStyle(.white)
    }
}

struct RoundIconButton: View {
    let systemName: String
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Palette.chip, in: Circle())
        }
        .buttonStyle(.plain)
    }
}

struct Chip: View {
    let text: String
    let selected: Bool

    var body: some View {
        Text(text)
            .font(.inter(16, .semibold))
            .tracking(-0.3)
            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.65))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(selected ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
    }
}

struct ChipBar<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(items, id: \.0) { item in
                    Button { selection = item.0 } label: {
                        Chip(text: item.1, selected: selection == item.0)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(5)
        }
        .background(Color.black.opacity(0.25), in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct FieldBox<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.inter(18, .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 24)
            .frame(height: 58)
            .background(Palette.field, in: Capsule())
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

extension UIImage {
    /// Color medio de la imagen (se reduce a un solo píxel).
    func averageColor() -> UIColor? {
        guard let cg = cgImage else { return nil }
        guard let ctx = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let raw = ctx.data else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let px = raw.assumingMemoryBound(to: UInt8.self)
        return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                       blue: CGFloat(px[2]) / 255, alpha: 1)
    }
}

// MARK: - Icono animado play / pausa

struct PlayPauseShape: Shape {
    /// 0 = triángulo de play, 1 = dos barras de pausa.
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static let playLeft: [CGPoint] = [
        CGPoint(x: 0.08, y: 0), CGPoint(x: 0.5, y: 0.233),
        CGPoint(x: 0.5, y: 0.767), CGPoint(x: 0.08, y: 1)
    ]
    private static let playRight: [CGPoint] = [
        CGPoint(x: 0.5, y: 0.233), CGPoint(x: 0.98, y: 0.5),
        CGPoint(x: 0.98, y: 0.5), CGPoint(x: 0.5, y: 0.767)
    ]
    private static let pauseLeft: [CGPoint] = [
        CGPoint(x: 0.18, y: 0), CGPoint(x: 0.40, y: 0),
        CGPoint(x: 0.40, y: 1), CGPoint(x: 0.18, y: 1)
    ]
    private static let pauseRight: [CGPoint] = [
        CGPoint(x: 0.60, y: 0), CGPoint(x: 0.82, y: 0),
        CGPoint(x: 0.82, y: 1), CGPoint(x: 0.60, y: 1)
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (from, to) in [(Self.playLeft, Self.pauseLeft), (Self.playRight, Self.pauseRight)] {
            let pts: [CGPoint] = zip(from, to).map { a, b in
                CGPoint(
                    x: rect.minX + (a.x + (b.x - a.x) * progress) * rect.width,
                    y: rect.minY + (a.y + (b.y - a.y) * progress) * rect.height
                )
            }
            path.move(to: pts[0])
            for p in pts.dropFirst() { path.addLine(to: p) }
            path.closeSubpath()
        }
        return path
    }
}

struct PlayPauseIcon: View {
    let isPlaying: Bool
    var size: CGFloat = 30

    var body: some View {
        let shape = PlayPauseShape(progress: isPlaying ? 1 : 0)
        ZStack {
            shape.fill()
            shape.stroke(style: StrokeStyle(lineWidth: size * 0.12, lineJoin: .round))
        }
        .frame(width: size * 0.72, height: size * 0.72)
        .frame(width: size, height: size)
        .scaleEffect(isPlaying ? 1 : 0.92)
        .animation(.spring(response: 0.38, dampingFraction: 0.6), value: isPlaying)
    }
}

/// Efecto de "hundirse" al pulsar un botón.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
