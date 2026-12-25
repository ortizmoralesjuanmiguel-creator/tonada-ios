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
        .custom(weight.fontName, size: size)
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
         oled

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
