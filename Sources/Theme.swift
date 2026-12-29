import SwiftUI
import AVFoundation
import UIKit
import ImageIO

// MARK: - Paleta

enum Palette {
    static let background = Color.black
    static let glow = Color(red: 0.27, green: 0.075, blue: 0.13)
    static let card = Color.white.opacity(0.09)
    static let field = Color.white.opacity(0.11)
    static let bar = Color.black.opacity(0.55)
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
        FontChoice.current.font(size, weight)
    }
}

// MARK: - Fondo

// MARK: - Temas

enum AppTheme: String, CaseIterable, Identifiable {
    // Ordenados por color (7 por fila en Ajustes): rosas y rojos, cálidos, verdes y azules, morados, y neutros al final.
    case pink, wine, red, coral, orange, brown, gold,
         yellow, olive, lime, green, mint, teal, cyan,
         sky, blue, navy, indigo, violet, purple, magenta,
         slate, black, white,
         sunset, aurora, ocean, candy, lava, forest,
         twilight, tropical, rosegold, galaxy,
         oled, navidad

    var id: String { rawValue }

    var name: String {
        switch self {
        case .purple: return "Morado"
        case .indigo: return "Índigo"
        case .blue: return "Azul"
        case .cyan: return "Celeste"
        case .teal: return "Turquesa"
        case .green: return "Verde"
        case .lime: return "Lima"
        case .yellow: return "Amarillo"
        case .orange: return "Naranja"
        case .red: return "Rojo"
        case .pink: return "Rosa"
        case .brown: return "Marrón"
        case .black: return "Negro"
        case .oled: return "Negro puro (OLED)"
        case .white: return "Blanco"
        case .wine: return "Vino"
        case .coral: return "Coral"
        case .gold: return "Dorado"
        case .mint: return "Menta"
        case .sky: return "Cielo"
        case .navy: return "Azul marino"
        case .violet: return "Violeta"
        case .magenta: return "Magenta"
        case .olive: return "Oliva"
        case .slate: return "Pizarra"
        case .sunset: return "Atardecer"
        case .aurora: return "Aurora"
        case .ocean: return "Océano"
        case .candy: return "Caramelo"
        case .navidad: return "Navidad"
        case .lava: return "Lava"
        case .forest: return "Bosque"
        case .twilight: return "Crepúsculo"
        case .tropical: return "Tropical"
        case .rosegold: return "Oro rosa"
        case .galaxy: return "Galaxia"
        }
    }

    private var rgb: (Double, Double, Double) {
        switch self {
        case .purple: return (0.45, 0.18, 0.68)
        case .indigo: return (0.27, 0.22, 0.72)
        case .blue: return (0.13, 0.32, 0.78)
        case .cyan: return (0.12, 0.58, 0.82)
        case .teal: return (0.08, 0.55, 0.52)
        case .green: return (0.10, 0.52, 0.28)
        case .lime: return (0.50, 0.66, 0.12)
        case .yellow: return (0.80, 0.64, 0.08)
        case .orange: return (0.88, 0.42, 0.08)
        case .red: return (0.74, 0.11, 0.15)
        case .pink: return (0.85, 0.25, 0.55)
        case .brown: return (0.45, 0.28, 0.16)
        case .black: return (0.20, 0.20, 0.22)
        case .oled: return (0, 0, 0)
        case .white: return (0.66, 0.66, 0.70)
        case .wine: return (0.45, 0.07, 0.20)
        case .coral: return (0.92, 0.38, 0.32)
        case .gold: return (0.72, 0.53, 0.10)
        case .mint: return (0.20, 0.70, 0.52)
        case .sky: return (0.30, 0.62, 0.95)
        case .navy: return (0.07, 0.15, 0.42)
        case .violet: return (0.58, 0.28, 0.90)
        case .magenta: return (0.78, 0.10, 0.62)
        case .olive: return (0.40, 0.45, 0.14)
        case .slate: return (0.32, 0.40, 0.50)
        case .sunset: return (0.95, 0.45, 0.20)
        case .aurora: return (0.10, 0.68, 0.52)
        case .ocean: return (0.10, 0.66, 0.86)
        case .candy: return (0.95, 0.40, 0.70)
        case .navidad: return (0.07, 0.38, 0.30)
        case .lava: return (0.95, 0.58, 0.10)
        case .forest: return (0.45, 0.70, 0.20)
        case .twilight: return (0.25, 0.45, 0.95)
        case .tropical: return (0.15, 0.80, 0.60)
        case .rosegold: return (0.95, 0.60, 0.50)
        case .galaxy: return (0.35, 0.20, 0.75)
        }
    }

    /// Color de arriba del degradado (abajo siempre llega a negro).
    var color: Color {
        let c = rgb
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    /// Segundo color del degradado en los temas de dos colores (nil en los demás).
    var secondRGB: (Double, Double, Double)? {
        switch self {
        case .sunset: return (0.62, 0.14, 0.52)
        case .aurora: return (0.42, 0.20, 0.78)
        case .ocean: return (0.08, 0.20, 0.62)
        case .candy: return (0.45, 0.25, 0.85)
        case .navidad: return (0.05, 0.14, 0.32)
        case .lava: return (0.70, 0.08, 0.12)
        case .forest: return (0.05, 0.30, 0.25)
        case .twilight: return (0.50, 0.15, 0.65)
        case .tropical: return (0.10, 0.40, 0.80)
        case .rosegold: return (0.60, 0.25, 0.35)
        case .galaxy: return (0.10, 0.10, 0.35)
        default: return nil
        }
    }

    var secondColor: Color? {
        secondRGB.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
    }

    private func mixed(_ c: (Double, Double, Double), _ k: Double) -> Color {
        Color(red: c.0 * k + (1 - k), green: c.1 * k + (1 - k), blue: c.2 * k + (1 - k))
    }

    private func twoTone(_ k: Double, fallback: Color) -> AnyShapeStyle {
        guard let second = secondRGB else { return AnyShapeStyle(fallback) }
        return AnyShapeStyle(LinearGradient(colors: [mixed(rgb, k), mixed(second, k)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// Tono claro del segundo color (solo temas de dos colores).
    var brightSecond: Color? { secondRGB.map { mixed($0, 0.45) } }

    /// Color de acento (botones, textos, estrellas): degradado claro entre los dos colores en los temas dobles.
    var accent: AnyShapeStyle { twoTone(0.45, fallback: bright) }
    /// Igual para los iconos de Inicio y Ajustes.
    var iconAccent: AnyShapeStyle { twoTone(0.30, fallback: iconColor) }
    var cardIconAccent: AnyShapeStyle { twoTone(0.30, fallback: cardIconColor) }

    /// Versión clara del color del tema, para botones y textos de acento (se leen bien sobre fondo oscuro).
    var bright: Color {
        switch self {
        case .black, .oled, .white: return .white
        default:
            let c = rgb
            return Color(red: c.0 * 0.45 + 0.55, green: c.1 * 0.45 + 0.55, blue: c.2 * 0.45 + 0.55)
        }
    }

    /// Color de los iconos de Inicio y Ajustes: un tono muy claro del color del tema (fijo, no se elige).
    /// En blanco se ve negro para que se lea sobre el fondo claro.
    var iconColor: Color {
        switch self {
        case .black, .oled: return .white
        case .white: return .black
        default:
            let c = rgb
            return Color(red: c.0 * 0.30 + 0.70, green: c.1 * 0.30 + 0.70, blue: c.2 * 0.30 + 0.70)
        }
    }

    /// Igual que `iconColor`, pero para iconos sobre tarjetas oscuras (en blanco queda blanco).
    var cardIconColor: Color {
        switch self {
        case .black, .oled, .white: return .white
        default: return iconColor
        }
    }
}

/// Color de las estrellas de favoritas en las listas.
enum StarStyle: String, CaseIterable, Identifiable {
    case theme, white, gold
    var id: String { rawValue }
    var title: String {
        switch self {
        case .theme: return "Color del tema"
        case .white: return "Blanca"
        case .gold: return "Dorada"
        }
    }
}

enum BackdropStyle: String, CaseIterable, Identifiable {
    case gradient, solid, stars
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gradient: return "Degradado"
        case .solid: return "Color completo"
        case .stars: return "Estampado de estrellas"
        }
    }
    var icon: String {
        switch self {
        case .gradient: return "circle.lefthalf.filled"
        case .solid: return "circle.fill"
        case .stars: return "sparkles"
        }
    }
}

final class ThemeStore: ObservableObject {
    @Published var backdropStyle: BackdropStyle {
        didSet { UserDefaults.standard.set(backdropStyle.rawValue, forKey: "backdropStyle") }
    }

    @Published var starStyle: StarStyle {
        didSet { UserDefaults.standard.set(starStyle.rawValue, forKey: "starStyle") }
    }

    /// Color que se usa para las estrellas de favoritas.
    var starColor: Color {
        switch starStyle {
        case .theme: return theme.bright
        case .white: return .white
        case .gold: return Color(red: 1.0, green: 0.80, blue: 0.20)
        }
    }

    /// Relleno de las estrellas: degradado en los temas de dos colores si se eligió "Color del tema".
    var starFill: AnyShapeStyle {
        starStyle == .theme ? theme.accent : AnyShapeStyle(starColor)
    }

    @Published var theme: AppTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "appTheme") }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "appTheme") ?? ""
        theme = AppTheme(rawValue: saved) ?? .red
        starStyle = StarStyle(rawValue: UserDefaults.standard.string(forKey: "starStyle") ?? "") ?? .theme
        backdropStyle = BackdropStyle(rawValue: UserDefaults.standard.string(forKey: "backdropStyle") ?? "") ?? .gradient
    }
}

// MARK: - Fondo

/// Fondo de todas las pantallas: el color del tema arriba y negro abajo.
struct Backdrop: View {
    var glow: Bool = false
    @EnvironmentObject var themes: ThemeStore

    var body: some View {
        ZStack {
            Color.black
            if themes.theme != .oled {
                switch themes.backdropStyle {
                case .gradient:
                    gradientLayer
                case .solid:
                    solidLayer
                case .stars:
                    solidLayer
                    StarField(tint: themes.theme.bright, tint2: themes.theme.brightSecond)
                }
                if themes.theme == .navidad { SnowField() }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: themes.theme)
        .animation(.easeInOut(duration: 0.35), value: themes.backdropStyle)
    }

    @ViewBuilder
    private var gradientLayer: some View {
        if let second = themes.theme.secondColor {
            LinearGradient(
                stops: [
                    .init(color: themes.theme.color, location: 0),
                    .init(color: second.opacity(0.85), location: 0.38),
                    .init(color: second.opacity(0.25), location: 0.7),
                    .init(color: Color.black, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
        } else {
            LinearGradient(
                stops: [
                    .init(color: themes.theme.color, location: 0),
                    .init(color: themes.theme.color.opacity(0.55), location: 0.3),
                    .init(color: themes.theme.color.opacity(0.18), location: 0.6),
                    .init(color: Color.black, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    /// Color completo: todo el fondo del color del tema (más oscuro para que se lea el texto).
    @ViewBuilder
    private var solidLayer: some View {
        if let second = themes.theme.secondColor {
            LinearGradient(colors: [themes.theme.color.opacity(0.9), second.opacity(0.9)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            themes.theme.color.opacity(0.85)
        }
    }
}

/// Nieve para el tema de Navidad: copos de seis puntas de distintos tamaños, siempre en las mismas posiciones.
struct SnowField: View {
    var body: some View {
        Canvas { ctx, size in
            let cell: CGFloat = 52
            let cols = Int(size.width / cell) + 2
            let rows = Int(size.height / cell) + 2
            func rnd(_ seed: Double, _ k: Double) -> CGFloat {
                CGFloat(abs(sin(seed * k) * 43758.5453).truncatingRemainder(dividingBy: 1))
            }
            for r in 0..<rows {
                for c in 0..<cols {
                    let seed = Double(r * 233 + c * 509 + 5)
                    if rnd(seed, 51.7) < 0.25 { continue }
                    let x = (CGFloat(c) + rnd(seed, 12.9898)) * cell
                    let y = (CGFloat(r) + rnd(seed, 78.233)) * cell
                    let k = rnd(seed, 39.346)
                    let turn = Double(rnd(seed, 93.989)) * .pi / 3
                    let radius = 3.5 + 8 * k * k
                    var path = Path()
                    for i in 0..<6 {
                        let ang = Double(i) * .pi / 3 + turn
                        let dx = CGFloat(cos(ang)), dy = CGFloat(sin(ang))
                        path.move(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x + dx * radius, y: y + dy * radius))
                        // Dos ramitas en cada punta.
                        let bx = x + dx * radius * 0.58, by = y + dy * radius * 0.58
                        for side in [-1.0, 1.0] {
                            let a2 = ang + side * .pi / 3
                            path.move(to: CGPoint(x: bx, y: by))
                            path.addLine(to: CGPoint(x: bx + CGFloat(cos(a2)) * radius * 0.36,
                                                     y: by + CGFloat(sin(a2)) * radius * 0.36))
                        }
                    }
                    let style = StrokeStyle(lineWidth: max(0.8, radius * 0.13), lineCap: .round)
                    ctx.stroke(path, with: .color(Color.white.opacity(0.4 + 0.45 * Double(k))), style: style)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Estampado de estrellas pequeñas e irregulares (distintos tamaños y giros), siempre en las mismas posiciones.
/// Van en una versión clara del color del tema y casi transparentes, para no confundirse con la estrella de favoritas.
struct StarField: View {
    let tint: Color
    var tint2: Color? = nil

    var body: some View {
        Canvas { ctx, size in
            let cell: CGFloat = 30
            let cols = Int(size.width / cell) + 2
            let rows = Int(size.height / cell) + 2
            func rnd(_ seed: Double, _ k: Double) -> CGFloat {
                CGFloat(abs(sin(seed * k) * 43758.5453).truncatingRemainder(dividingBy: 1))
            }
            for r in 0..<rows {
                for c in 0..<cols {
                    let seed = Double(r * 197 + c * 421 + 11)
                    let px = rnd(seed, 12.9898), py = rnd(seed, 78.233)
                    let size01 = rnd(seed, 39.346), rot = rnd(seed, 93.989), pick = rnd(seed, 17.31)
                    if rnd(seed, 51.7) < 0.18 { continue }
                    let x = (CGFloat(c) + px) * cell
                    let y = (CGFloat(r) + py) * cell
                    // Muchas muy pequeñas y pocas algo mayores.
                    let radius = 1.6 + 4.2 * size01 * size01
                    let turn = Double(rot) * .pi * 2
                    var path = Path()
                    for i in 0..<10 {
                        let ang = Double(i) * .pi / 5 - .pi / 2 + turn
                        let rad = i % 2 == 0 ? radius : radius * 0.42
                        let p = CGPoint(x: x + CGFloat(cos(ang)) * rad, y: y + CGFloat(sin(ang)) * rad)
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    path.closeSubpath()
                    let color = (tint2 != nil && pick > 0.5) ? tint2! : tint
                    ctx.fill(path, with: .color(color.opacity(0.22 + 0.2 * Double(size01))))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Carátulas

extension Notification.Name {
    static let coverUpdated = Notification.Name("coverUpdated")
}

/// Deja pasar solo unas pocas tareas a la vez (para no saturar la red con búsquedas de portadas).
actor WorkGate {
    private var free: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ n: Int) { free = n }
    func enter() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiters.append($0) } }
    }
    func leave() {
        if waiters.isEmpty { free += 1 } else { waiters.removeFirst().resume() }
    }
}

/// Carga y guarda carátulas. Todo el trabajo pesado se hace fuera del hilo principal.
final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var failedOnline: Set<String>
    private let gate = WorkGate(2)

    init() {
        failedOnline = Set(UserDefaults.standard.stringArray(forKey: "coverFailed") ?? [])
        cache.countLimit = 400
    }

    private func isFailed(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return failedOnline.contains(key)
    }

    private func setFailed(_ key: String, _ value: Bool) {
        lock.lock()
        if value { failedOnline.insert(key) } else { failedOnline.remove(key) }
        let list = Array(failedOnline)
        lock.unlock()
        UserDefaults.standard.set(list, forKey: "coverFailed")
    }

    /// Orden: carátula incrustada en el archivo, imagen guardada y, por último, búsqueda en internet.
    /// `size` es el tamaño en puntos donde se va a mostrar (las listas usan imágenes pequeñas).
    func image(for track: Track, size: CGFloat = 400) async -> UIImage? {
        let maxPixel = size <= 110 ? 240 : 900
        let key = "\(track.id.uuidString)-\(maxPixel)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let baseKey = track.id.uuidString

        if track.customCover != true, let img = await embedded(for: track, maxPixel: maxPixel) {
            return store(img, key: key)
        }

        if let img = Self.readFile(track.coverURL, maxPixel: maxPixel) {
            // Las miniaturas de Telegram son pequeñas: se intenta mejorarlas con una portada más grande.
            if img.size.width < 120, !isFailed(baseKey), let data = await onlineCover(for: track),
               let bigger = Self.downsample(data, maxPixel: maxPixel) {
                try? data.write(to: track.coverURL, options: .atomic)
                return store(bigger, key: key)
            }
            return store(img, key: key)
        }

        if !isFailed(baseKey) {
            if let data = await onlineCover(for: track), let img = Self.downsample(data, maxPixel: maxPixel) {
                try? data.write(to: track.coverURL, options: .atomic)
                return store(img, key: key)
            }
            // Mientras buscábamos, otra tarea pudo guardar la carátula (por ejemplo, la de Telegram).
            if let img = Self.readFile(track.coverURL, maxPixel: maxPixel) { return store(img, key: key) }
            if !Task.isCancelled { setFailed(baseKey, true) }
        }
        return nil
    }

    /// Guarda una imagen descargada (por ejemplo, la miniatura de Telegram) como carátula de la canción.
    func saveCover(from url: URL, for track: Track) {
        guard let data = try? Data(contentsOf: url), UIImage(data: data) != nil else { return }
        try? data.write(to: track.coverURL, options: .atomic)
        for px in [240, 900] { cache.removeObject(forKey: "\(track.id.uuidString)-\(px)" as NSString) }
        setFailed(track.id.uuidString, false)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .coverUpdated, object: track.id.uuidString)
        }
    }

    /// Carátula elegida por el usuario: manda sobre la incrustada en el archivo.
    func setCustomCover(_ data: Data, for track: Track) {
        try? data.write(to: track.coverURL, options: .atomic)
        for px in [240, 900] { cache.removeObject(forKey: "\(track.id.uuidString)-\(px)" as NSString) }
        setFailed(track.id.uuidString, false)
        AnimatedArtMaker.purge(track.id)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .coverUpdated, object: track.id.uuidString)
        }
    }

    /// Vuelve a buscar la carátula (por ejemplo, cuando acaba de llegar el archivo completo).
    func refresh(_ track: Track) {
        for px in [240, 900] { cache.removeObject(forKey: "\(track.id.uuidString)-\(px)" as NSString) }
        setFailed(track.id.uuidString, false)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .coverUpdated, object: track.id.uuidString)
        }
    }

    /// Para la herramienta de portadas: 0 = ya tenía, 1 = encontrada en internet, 2 = no se encontró.
    func ensureCover(for track: Track) async -> Int {
        if track.customCover != true, await embedded(for: track, maxPixel: 240) != nil { return 0 }
        if FileManager.default.fileExists(atPath: track.coverURL.path) { return 0 }
        setFailed(track.id.uuidString, false)
        guard let data = await onlineCover(for: track),
              Self.downsample(data, maxPixel: 240) != nil else { return 2 }
        try? data.write(to: track.coverURL, options: .atomic)
        for px in [240, 900] { cache.removeObject(forKey: "\(track.id.uuidString)-\(px)" as NSString) }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .coverUpdated, object: track.id.uuidString)
        }
        return 1
    }

    private func store(_ img: UIImage, key: String) -> UIImage {
        cache.setObject(img, forKey: key as NSString)
        return img
    }

    // MARK: Lectura de imágenes (sin bloquear la pantalla)

    private static func readFile(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return downsample(data, maxPixel: maxPixel)
    }

    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let srcOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Carátula que ya está en el iPhone (incrustada o guardada), sin buscar nada en internet.
    func localImage(for track: Track, maxPixel: Int = 64) async -> UIImage? {
        if track.customCover != true, let img = await embedded(for: track, maxPixel: maxPixel) { return img }
        return Self.readFile(track.coverURL, maxPixel: maxPixel)
    }

    private func embedded(for track: Track, maxPixel: Int) async -> UIImage? {
        let asset = AVURLAsset(url: track.url)
        guard let items = try? await asset.load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(
                from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
              let data = try? await item.load(.dataValue) else { return nil }
        return Self.downsample(data, maxPixel: maxPixel)
    }

    /// Busca la portada en el catálogo público de iTunes cuando el archivo no trae ninguna.
    private func onlineCover(for track: Track) async -> Data? {
        if LowPower.isOn { return nil }
        let term = [track.artist, track.title].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return nil }
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps?.url else { return nil }

        await gate.enter()
        defer { Task { await gate.leave() } }
        if Task.isCancelled { return nil }

        struct Reply: Decodable {
            struct Item: Decodable { let artworkUrl100: String? }
            let results: [Item]
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let small = reply.results.first?.artworkUrl100 else { return nil }
        let big = small.replacingOccurrences(of: "100x100", with: "600x600")
        guard let imageURL = URL(string: big) else { return nil }
        var imgRequest = URLRequest(url: imageURL)
        imgRequest.timeoutInterval = 10
        guard let (img, _) = try? await URLSession.shared.data(for: imgRequest) else { return nil }
        return img
    }
}

struct ArtworkPlaceholder: View {
    let size: CGFloat
    let seed: String
    /// En ArtworkView va en falso: la silueta la recorta él, igual que con una carátula real.
    var rounded: Bool = true

    var body: some View {
        let hue = Double(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360.0
        Rectangle()
            .fill(LinearGradient(
                colors: [Color(hue: hue, saturation: 0.45, brightness: 0.6),
                         Color(hue: (hue + 0.1).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.32)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "music.note")
                .font(.system(size: size * 0.38))
                .foregroundStyle(.white.opacity(0.8)))
            .clipShape(RoundedRectangle(cornerRadius: rounded ? size * 0.2 : 0, style: .continuous))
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
                ArtworkPlaceholder(size: size, seed: track?.title ?? seed, rounded: false)
            }
        }
        .frame(width: size, height: size)
        .overlay { DownloadRing(trackID: track?.id, size: size) }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: track?.id) {
            guard let track else { image = nil; return }
            if let found = await ArtworkCache.shared.image(for: track, size: size) {
                image = found
            } else {
                image = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coverUpdated)) { note in
            // Solo se actualiza la carátula que cambió.
            guard let track, (note.object as? String) == track.id.uuidString else { return }
            Task {
                // Solo se reemplaza si hay imagen: una búsqueda antigua que termina tarde no debe borrarla.
                if let found = await ArtworkCache.shared.image(for: track, size: size) { image = found }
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
        .buttonStyle(PressScaleStyle())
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
                    .buttonStyle(PressScaleStyle())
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

extension UIImage {
    /// Color de fondo para el reproductor: el color más vistoso de la carátula.
    /// Si la carátula es negra o gris, devuelve un negro o gris parecido.
    func coverTint() -> UIColor? {
        guard let cg = cgImage else { return nil }
        let n = 28
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }

        var binW = [CGFloat](repeating: 0, count: 12)
        var binR = [CGFloat](repeating: 0, count: 12)
        var binG = [CGFloat](repeating: 0, count: 12)
        var binB = [CGFloat](repeating: 0, count: 12)
        var sumS: CGFloat = 0, sumV: CGFloat = 0
        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0
        let count = CGFloat(n * n)

        for i in 0..<(n * n) {
            let r = CGFloat(px[i * 4]) / 255
            let g = CGFloat(px[i * 4 + 1]) / 255
            let b = CGFloat(px[i * 4 + 2]) / 255
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            sumS += s; sumV += v
            tr += r; tg += g; tb += b
            let w = s * s * v + 0.0001
            let bin = min(11, Int(h * 12))
            binW[bin] += w; binR[bin] += r * w; binG[bin] += g * w; binB[bin] += b * w
        }

        let avgS = sumS / count
        let avgV = sumV / count

        // Carátula casi sin color: negro, gris o blanco.
        if avgS < 0.14 {
            let level = min(0.5, avgV * 0.85)
            return UIColor(white: level, alpha: 1)
        }

        guard let best = binW.indices.max(by: { binW[$0] < binW[$1] }), binW[best] > 0.01 else {
            return UIColor(red: tr / count, green: tg / count, blue: tb / count, alpha: 1)
        }
        let dom = UIColor(red: binR[best] / binW[best], green: binG[best] / binW[best],
                          blue: binB[best] / binW[best], alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        dom.getHue(&h, saturation: &s, brightness: &v, alpha: &a)

        // Más intenso: saturación alta; el brillo sigue a la carátula (oscura = fondo oscuro).
        let sat = min(1, max(s, 0.45) * 1.2)
        let bright = min(0.9, max(0.2, avgV * 0.45 + v * 0.55))
        return UIColor(hue: h, saturation: sat, brightness: bright, alpha: 1)
    }
}

/// Color de respaldo para canciones sin carátula (siempre el mismo para la misma canción).
func fallbackTint(for track: Track) -> Color {
    var hash = 0
    for u in (track.title + track.artist).unicodeScalars { hash = (hash &* 31 &+ Int(u.value)) % 360 }
    return Color(UIColor(hue: CGFloat(hash) / 360, saturation: 0.65, brightness: 0.55, alpha: 1))
}

// MARK: - Icono animado play / pausa

struct PlayPauseShape: Shape {
    /// 0 = triángulo de play, 1 = dos barras de pausa.
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    // El triángulo se forma con dos piezas que se solapan un poco (sin costura).
    // La punta tiene dos puntos muy juntos para que ninguna pieza se colapse del todo.
    private static let playLeft: [CGPoint] = [
        CGPoint(x: 0.08, y: 0), CGPoint(x: 0.52, y: 0.247),
        CGPoint(x: 0.52, y: 0.753), CGPoint(x: 0.08, y: 1)
    ]
    private static let playRight: [CGPoint] = [
        CGPoint(x: 0.50, y: 0.236), CGPoint(x: 0.97, y: 0.48),
        CGPoint(x: 0.97, y: 0.52), CGPoint(x: 0.50, y: 0.764)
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
            shape.stroke(style: StrokeStyle(lineWidth: size * 0.1, lineJoin: .round))
        }
        // La forma cambia suave y sin rebote (el rebote deformaba el triángulo).
        .animation(.easeInOut(duration: 0.26), value: isPlaying)
        .frame(width: size * 0.7, height: size * 0.7)
        .frame(width: size, height: size)
        // Un pequeño "pop" aparte, que no toca la forma.
        .scaleEffect(isPlaying ? 1 : 0.92)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isPlaying)
    }
}

/// Efecto de "hundirse" al pulsar un botón.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}
