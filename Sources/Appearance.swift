import SwiftUI
import PhotosUI

// MARK: - Fuente de letra

enum FontChoice: String, CaseIterable, Identifiable {
    case inter, system, rounded, serif, avenir

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inter: return "Inter"
        case .system: return "Sistema"
        case .rounded: return "Redondeada"
        case .serif: return "Con serifa"
        case .avenir: return "Avenir"
        }
    }

    static var current: FontChoice {
        FontChoice(rawValue: UserDefaults.standard.string(forKey: "fontChoice") ?? "") ?? .inter
    }

    func font(_ size: CGFloat, _ weight: InterWeight) -> Font {
        switch self {
        case .inter:
            return .custom(weight.fontName, size: size)
        case .system:
            return .system(size: size, weight: weight.systemWeight)
        case .rounded:
            return .system(size: size, weight: weight.systemWeight, design: .rounded)
        case .serif:
            return .system(size: size, weight: weight.systemWeight, design: .serif)
        case .avenir:
            return .custom(weight.avenirName, size: size)
        }
    }
}

extension InterWeight {
    var systemWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .extrabold: return .heavy
        }
    }

    var avenirName: String {
        switch self {
        case .regular: return "AvenirNext-Regular"
        case .medium: return "AvenirNext-Medium"
        case .semibold: return "AvenirNext-DemiBold"
        case .bold: return "AvenirNext-Bold"
        case .extrabold: return "AvenirNext-Heavy"
        }
    }
}

// MARK: - Barritas de ecualizador animadas

struct EQBars: View {
    var playing: Bool
    var color: Color = .white
    var height: CGFloat = 16

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !playing || LowPower.isOn)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let k = Double(i)
                    let level = playing ? 0.25 + 0.75 * abs(sin(t * (3.0 + k * 1.1) + k * 1.9)) : 0.25
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(color)
                        .frame(width: 3, height: height * level)
                }
            }
            .frame(width: 18, height: height, alignment: .bottom)
        }
    }
}

// MARK: - Carátula que respira

struct Breathing: ViewModifier {
    var active: Bool

    func body(content: Content) -> some View {
        if active && !LowPower.isOn {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                content.scaleEffect(1 + 0.022 * sin(t * 2 * Double.pi / 3.8))
            }
        } else {
            content
        }
    }
}

// MARK: - Saludo según la hora

enum Greeting {
    static func text(name: String, date: Date = Date()) -> String {
        let h = Calendar.current.component(.hour, from: date)
        let base: String
        switch h {
        case 5..<12: base = "Buenos días"
        case 12..<19: base = "Buenas tardes"
        case 19..<24: base = "Buenas noches"
        default: base = "Hola, noctámbulo"
        }
        if h < 5 { return name.isEmpty ? base : "\(base) (\(name))" }
        return name.isEmpty ? base : "\(base), \(name)"
    }

    /// Frase o pregunta aleatoria según la hora. Cambia cada vez que se abre la app.
    static let seed = Int.random(in: 0..<10_000)

    static func phrase(date: Date = Date()) -> String {
        let h = Calendar.current.component(.hour, from: date)
        let pool: [String]
        switch h {
        case 0..<5:
            pool = ["¿Trasnochando otra vez? Que la música te haga compañía.",
                    "¿No puedes dormir? Algo suave te ayuda.",
                    "A estas horas solo suenan las mejores canciones.",
                    "¿Mañana no madrugas? Eso espero 😄",
                    "¿Qué te tiene despierto a estas horas?"]
        case 5..<9:
            pool = ["¡Qué madrugador! ¿Ya tomaste café?",
                    "¿Dormiste bien? Empieza el día con tu música.",
                    "¿Qué suena para arrancar la mañana?",
                    "¿Desayunaste ya? Una canción acompaña mejor."]
        case 9..<12:
            pool = ["¿Cómo va la mañana?",
                    "¿Qué te apetece escuchar hoy?",
                    "¿Estudiando, trabajando o descansando?",
                    "Una buena canción para seguir la mañana."]
        case 12..<15:
            pool = ["¿Ya almorzaste?",
                    "¿Qué tal va el día hasta ahora?",
                    "Hora ideal para poner algo que te anime.",
                    "¿Música para la comida?"]
        case 15..<19:
            pool = ["¿Cómo va la tarde? ¿Mucho calor?",
                    "¿Qué le ponemos de banda sonora a la tarde?",
                    "¿Tienes algo pendiente? Con música se hace más ligero.",
                    "¿Qué canción te has quedado repitiendo hoy?"]
        case 19..<22:
            pool = ["¿Qué tal estuvo el día?",
                    "¿Ya cenaste?",
                    "¿Algo tranquilo para la noche?",
                    "¿Qué te apetece escuchar para desconectar?"]
        default:
            pool = ["¿Ya es hora de ir a dormir? Una más y a descansar.",
                    "¿Trasnochando? No me lo cuentes todo 😄",
                    "La noche es de tus canciones.",
                    "¿Una canción antes de dormir?"]
        }
        return pool[(seed + h) % pool.count]
    }
}

// MARK: - Racha de días escuchando

@MainActor
final class Streak: ObservableObject {
    static let shared = Streak()
    @Published private(set) var revision = 0
    private var days: [String: Double] = [:]
    private var unsaved = false
    private static let file = Storage.docs.appendingPathComponent("streak.json")
    /// Segundos mínimos en un día para que cuente.
    private let minSeconds: Double = 60

    private static func key(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let d = try? JSONDecoder().decode([String: Double].self, from: data) {
            days = d
        }
    }

    func add(_ seconds: Double) {
        let k = Self.key(Date())
        let before = days[k] ?? 0
        days[k] = before + seconds
        unsaved = true
        if before < minSeconds && days[k]! >= minSeconds {
            save()
            revision += 1
        }
    }

    func save() {
        guard unsaved else { return }
        unsaved = false
        if let data = try? JSONEncoder().encode(days) {
            try? data.write(to: Self.file, options: .atomic)
        }
    }

    private func counted(_ d: Date) -> Bool { (days[Self.key(d)] ?? 0) >= minSeconds }

    /// Días seguidos escuchando música. Si hoy aún no has escuchado, la racha de ayer sigue viva.
    var count: Int {
        let cal = Calendar.current
        var day = Date()
        if !counted(day) {
            guard let y = cal.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = y
        }
        var n = 0
        while counted(day) {
            n += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    var todayDone: Bool { counted(Date()) }
}

struct StreakBadge: View {
    @ObservedObject private var streak = Streak.shared

    var body: some View {
        let n = streak.count
        HStack(spacing: 10) {
            Image(systemName: "flame.fill")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(
                    LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.2), Color(red: 1, green: 0.35, blue: 0.1)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .opacity(n > 0 ? 1 : 0.35)
            VStack(alignment: .leading, spacing: 1) {
                Text(n == 1 ? "1 día seguido" : "\(n) días seguidos")
                    .font(.inter(17, .bold)).foregroundStyle(.white)
                Text(n == 0 ? "Escucha música un minuto y empieza tu racha."
                     : (streak.todayDone ? "¡Hoy ya cuenta!" : "Escucha algo hoy para mantenerla."))
                    .font(.inter(13)).foregroundStyle(Palette.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - Tema automático (día y noche)

enum AutoTheme {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "autoTheme") }

    static func isDay(_ date: Date = Date()) -> Bool {
        let d = UserDefaults.standard
        let start = d.object(forKey: "dayStart") as? Int ?? 7
        let end = d.object(forKey: "nightStart") as? Int ?? 19
        let h = Calendar.current.component(.hour, from: date)
        if start < end { return h >= start && h < end }
        return h >= start || h < end
    }

    static func apply(_ themes: ThemeStore, force: Bool = false) {
        guard enabled else { return }
        let d = UserDefaults.standard
        let day = isDay()
        let period = day ? "day" : "night"
        guard force || d.string(forKey: "autoThemePeriod") != period else { return }
        d.set(period, forKey: "autoThemePeriod")
        let raw = d.string(forKey: day ? "dayTheme" : "nightTheme") ?? (day ? AppTheme.orange.rawValue : AppTheme.indigo.rawValue)
        if let t = AppTheme(rawValue: raw), t != themes.theme {
            withAnimation(.easeInOut(duration: 0.4)) { themes.theme = t }
        }
    }
}

// MARK: - Iconos de la app

enum AppIconChoice: String, CaseIterable, Identifiable {
    case normal = "AppIcon"
    case navidad = "IconNavidad"
    case claro = "IconClaro"
    case oro = "IconOro"
    case neon = "IconNeon"
    case atardecer = "IconAtardecer"
    case relieve = "IconRelieve"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .navidad: return "Navidad"
        case .claro: return "Claro"
        case .oro: return "Oro"
        case .neon: return "Neón"
        case .atardecer: return "Atardecer"
        case .relieve: return "Relieve"
        }
    }

    /// Nombre que se pasa a iOS (nil = el icono principal).
    var alternateName: String? { self == .normal ? nil : rawValue }

    static var current: AppIconChoice {
        let n = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == n } ?? .normal
    }
}

/// Miniatura del icono (imagen aparte en el catálogo; los iconos alternativos no se pueden leer por nombre).
struct AppIconPreview: View {
    let choice: AppIconChoice
    var size: CGFloat = 58

    var body: some View {
        Image("prev_\(choice.rawValue)")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
}

// MARK: - Tarjeta de Ajustes: Apariencia

struct AppearanceCard: View {
    @EnvironmentObject var themes: ThemeStore
    @AppStorage("breathe") private var breathe = true
    @AppStorage("nowTintBg") private var nowTintBg = true
    @AppStorage("eqBars") private var eqBars = true
    @AppStorage("karaoke") private var karaoke = true
    @AppStorage("fontChoice") private var fontChoice = FontChoice.inter.rawValue
    @AppStorage("autoTheme") private var autoTheme = false
    @AppStorage("dayTheme") private var dayTheme = AppTheme.orange.rawValue
    @AppStorage("nightTheme") private var nightTheme = AppTheme.indigo.rawValue
    @AppStorage("dayStart") private var dayStart = 7
    @AppStorage("nightStart") private var nightStart = 19
    @AppStorage("shareStyle") private var shareStyle = ShareStyle.classic.rawValue
    @State private var icon = AppIconChoice.current
    @State private var iconError = false

    private func toggle(_ isOn: Binding<Bool>, _ title: String, _ sub: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.inter(18, .semibold)).foregroundStyle(.white)
                Text(sub).font(.inter(15)).foregroundStyle(Palette.secondaryText)
            }
        }
        .toggleStyle(JSwitchStyle())
        .padding(.vertical, 6)
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.inter(18, .semibold)).foregroundStyle(.white)
    }

    private func themeMenu(_ raw: Binding<String>) -> some View {
        Menu {
            ForEach(AppTheme.allCases) { t in
                Button(t.name) { raw.wrappedValue = t.rawValue }
            }
        } label: {
            HStack(spacing: 6) {
                Text(AppTheme(rawValue: raw.wrappedValue)?.name ?? "Tema")
                    .font(.inter(16, .semibold)).foregroundStyle(.white).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.secondaryText)
            }
            .padding(.horizontal, 14).frame(height: 38)
            .background(Color.white.opacity(0.12), in: Capsule())
        }
    }

    private func hourMenu(_ value: Binding<Int>) -> some View {
        Menu {
            ForEach(0..<24, id: \.self) { h in
                Button(String(format: "%02d:00", h)) { value.wrappedValue = h }
            }
        } label: {
            Text(String(format: "%02d:00", value.wrappedValue))
                .font(.inter(16, .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 38)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
    }

    var body: some View {
        SettingsCard {
            Text("Apariencia").font(.inter(22, .bold)).foregroundStyle(.white).padding(.bottom, 6)

            toggle($breathe, "Carátula que respira",
                   "La carátula crece y se encoge muy suave mientras suena la canción.")
            toggle($nowTintBg, "Fondo con los colores de la carátula",
                   "El reproductor se tiñe con los colores de la carátula. Apagado, usa un fondo neutro.")
            toggle($eqBars, "Ecualizador animado en las listas",
                   "Unas barritas se mueven sobre la carátula de la canción que está sonando.")
            toggle($karaoke, "Letras estilo karaoke",
                   "La línea que suena se va iluminando poco a poco, al ritmo de la canción.")

            Divider().overlay(Color.white.opacity(0.12)).padding(.vertical, 8)

            label("Fuente de letra")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(FontChoice.allCases) { f in
                        Button {
                            guard fontChoice != f.rawValue else { return }
                            Haptics.tap(.light)
                            UserDefaults.standard.set(true, forKey: "reopenSettings")
                            fontChoice = f.rawValue
                        } label: {
                            VStack(spacing: 4) {
                                Text("Aa").font(f.font(26, .bold)).foregroundStyle(.white)
                                Text(f.title).font(f.font(13, .medium)).foregroundStyle(.white)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(width: 88, height: 74)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white, lineWidth: fontChoice == f.rawValue ? 2.5 : 0))
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.vertical, 2)
            }

            Divider().overlay(Color.white.opacity(0.12)).padding(.vertical, 8)

            label("Icono de la app")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(AppIconChoice.allCases) { c in
                        Button {
                            Haptics.tap(.light)
                            UIApplication.shared.setAlternateIconName(c.alternateName) { err in
                                DispatchQueue.main.async {
                                    if err == nil { icon = c } else { iconError = true }
                                }
                            }
                        } label: {
                            VStack(spacing: 6) {
                                AppIconPreview(choice: c)
                                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(Color.white, lineWidth: icon == c ? 2.5 : 0).padding(-3))
                                Text(c.title).font(.inter(12, .medium)).foregroundStyle(.white).lineLimit(1)
                            }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.vertical, 6).padding(.horizontal, 3)
            }
            .alert("No se pudo cambiar el icono", isPresented: $iconError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Si instalaste la app con iLoader, vuelve a intentarlo o reinstala la última versión.")
            }

            Divider().overlay(Color.white.opacity(0.12)).padding(.vertical, 8)

            toggle($autoTheme, "Tema automático",
                   "Cambia de tema solo: uno para el día y otro para la noche.")
                .onChange(of: autoTheme) { on in
                    if on { AutoTheme.apply(themes, force: true) }
                }
            if autoTheme {
                HStack { label("Día"); Spacer(); hourMenu($dayStart); themeMenu($dayTheme) }
                HStack { label("Noche"); Spacer(); hourMenu($nightStart); themeMenu($nightTheme) }
                Text("Cada tema empieza a la hora que elijas.")
                    .font(.inter(13)).foregroundStyle(Palette.secondaryText)
            }

            Divider().overlay(Color.white.opacity(0.12)).padding(.vertical, 8)

            label("Estilo al compartir letras")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ShareStyle.allCases) { s in
                        Button {
                            Haptics.tap(.light)
                            shareStyle = s.rawValue
                        } label: {
                            Text(s.title).font(.inter(15, .semibold)).foregroundStyle(shareStyle == s.rawValue ? .black : .white)
                                .padding(.horizontal, 16).frame(height: 40)
                                .background(shareStyle == s.rawValue ? Color.white : Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
            }
        }
    }
}

// MARK: - Estilos de las imágenes y videos que compartes

enum ShareStyle: String, CaseIterable, Identifiable {
    case classic, centered, dark, color

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Clásico"
        case .centered: return "Centrado"
        case .dark: return "Oscuro"
        case .color: return "Color"
        }
    }

    var centered: Bool { self == .centered }

    static var current: ShareStyle {
        ShareStyle(rawValue: UserDefaults.standard.string(forKey: "shareStyle") ?? "") ?? .classic
    }
}

// MARK: - Chispas al marcar favorita

struct SparkleBurst: View {
    var trigger: Int
    @State private var prog: CGFloat = 0
    @State private var vis: Double = 0

    var body: some View {
        ZStack {
            ForEach(0..<7, id: \.self) { i in
                let a = Double(i) / 7.0 * 2 * Double.pi - Double.pi / 2
                Image(systemName: "sparkle")
                    .font(.system(size: i % 2 == 0 ? 11 : 8, weight: .bold))
                    .foregroundStyle(Color(red: 1, green: 0.85, blue: 0.3))
                    .offset(x: CGFloat(cos(a)) * 30 * prog, y: CGFloat(sin(a)) * 30 * prog)
                    .scaleEffect(0.4 + 0.8 * prog)
            }
        }
        .opacity(vis)
        .allowsHitTesting(false)
        .onChange(of: trigger) { _ in
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { prog = 0; vis = 1 }
            withAnimation(.easeOut(duration: 0.6)) { prog = 1; vis = 0 }
        }
    }
}

// MARK: - Portadas personalizadas de playlists

@MainActor
final class PlaylistCovers: ObservableObject {
    static let shared = PlaylistCovers()

    struct Style: Codable, Equatable {
        var color: Int
        var icon: String
    }

    @Published private(set) var revision = 0
    private var styles: [String: Style] = [:]
    private var images: [String: UIImage] = [:]

    static let palette: [[Color]] = [
        [Color(red: 1.0, green: 0.36, blue: 0.42), Color(red: 0.75, green: 0.1, blue: 0.3)],
        [Color(red: 1.0, green: 0.62, blue: 0.2), Color(red: 0.9, green: 0.3, blue: 0.1)],
        [Color(red: 1.0, green: 0.85, blue: 0.3), Color(red: 0.95, green: 0.6, blue: 0.1)],
        [Color(red: 0.35, green: 0.85, blue: 0.5), Color(red: 0.05, green: 0.5, blue: 0.4)],
        [Color(red: 0.3, green: 0.8, blue: 0.95), Color(red: 0.1, green: 0.4, blue: 0.85)],
        [Color(red: 0.5, green: 0.5, blue: 1.0), Color(red: 0.3, green: 0.15, blue: 0.75)],
        [Color(red: 0.95, green: 0.45, blue: 0.85), Color(red: 0.55, green: 0.15, blue: 0.6)],
        [Color(white: 0.45), Color(white: 0.12)]
    ]

    static let icons = ["music.note", "heart.fill", "star.fill", "flame.fill", "moon.fill", "sun.max.fill",
                        "bolt.fill", "headphones", "guitars.fill", "car.fill", "figure.run", "leaf.fill"]

    private init() {
        if let data = UserDefaults.standard.data(forKey: "plStyles"),
           let d = try? JSONDecoder().decode([String: Style].self, from: data) {
            styles = d
        }
    }

    private func url(_ id: UUID) -> URL { Storage.docs.appendingPathComponent("plcover-\(id.uuidString).jpg") }

    private func saveStyles() {
        if let data = try? JSONEncoder().encode(styles) { UserDefaults.standard.set(data, forKey: "plStyles") }
        revision += 1
    }

    func style(_ id: UUID) -> Style? { styles[id.uuidString] }

    func photo(_ id: UUID) -> UIImage? {
        if let i = images[id.uuidString] { return i }
        guard let d = try? Data(contentsOf: url(id)), let i = UIImage(data: d) else { return nil }
        images[id.uuidString] = i
        return i
    }

    func hasCustom(_ id: UUID) -> Bool { style(id) != nil || photo(id) != nil }

    func setPhoto(_ id: UUID, data: Data) {
        guard let img = UIImage(data: data), let sq = CoverWebSheet.square(img),
              (try? sq.write(to: url(id), options: .atomic)) != nil else { return }
        images[id.uuidString] = UIImage(data: sq)
        styles[id.uuidString] = nil
        saveStyles()
    }

    func setStyle(_ id: UUID, _ s: Style) {
        try? FileManager.default.removeItem(at: url(id))
        images[id.uuidString] = nil
        styles[id.uuidString] = s
        saveStyles()
    }

    func clear(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
        images[id.uuidString] = nil
        styles[id.uuidString] = nil
        saveStyles()
    }
}

/// Portada personalizada (foto, o color con icono). Devuelve nil si la playlist no tiene.
struct CustomPlaylistCover: View {
    let id: UUID
    let size: CGFloat
    var radius: CGFloat = 14
    @ObservedObject private var covers = PlaylistCovers.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if let img = covers.photo(id) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(shape)
        } else if let st = covers.style(id) {
            let cols = PlaylistCovers.palette[min(max(0, st.color), PlaylistCovers.palette.count - 1)]
            ZStack {
                LinearGradient(colors: cols, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: st.icon)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
            }
            .frame(width: size, height: size).clipShape(shape)
        }
    }
}

struct PlaylistCoverEditor: View {
    let id: UUID
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var covers = PlaylistCovers.shared
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var color = 0
    @State private var icon = "music.note"

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Portada").font(.inter(30, .bold)).foregroundStyle(.white)
                        Spacer()
                        Button("Listo") { dismiss() }
                            .font(.inter(17, .bold)).foregroundStyle(themes.theme.bright)
                    }
                    .padding(.top, 24)

                    ZStack {
                        if covers.hasCustom(id) {
                            CustomPlaylistCover(id: id, size: 150, radius: 22)
                        } else {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color.white.opacity(0.08)).frame(width: 150, height: 150)
                            Image(systemName: "photo").font(.system(size: 36)).foregroundStyle(Palette.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Elegir una foto", systemImage: "photo.on.rectangle")
                            .font(.inter(17, .bold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(Color.white, in: Capsule())
                    }
                    .onChange(of: pickerItem) { item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                covers.setPhoto(id, data: data)
                            }
                            pickerItem = nil
                        }
                    }

                    Text("O elige un color y un icono")
                        .font(.inter(18, .semibold)).foregroundStyle(.white).padding(.top, 8)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                        ForEach(0..<PlaylistCovers.palette.count, id: \.self) { i in
                            Button {
                                color = i
                                covers.setStyle(id, .init(color: color, icon: icon))
                            } label: {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(LinearGradient(colors: PlaylistCovers.palette[i],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(height: 52)
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Color.white, lineWidth: color == i ? 3 : 0))
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                        ForEach(PlaylistCovers.icons, id: \.self) { name in
                            Button {
                                icon = name
                                covers.setStyle(id, .init(color: color, icon: icon))
                            } label: {
                                Image(systemName: name)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(icon == name ? .black : .white)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(icon == name ? Color.white : Color.white.opacity(0.1),
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }

                    if covers.hasCustom(id) {
                        Button(role: .destructive) { covers.clear(id) } label: {
                            Text("Quitar portada personalizada")
                                .font(.inter(16, .semibold)).foregroundStyle(Color.red)
                                .frame(maxWidth: .infinity).frame(height: 46)
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .onAppear {
            if let st = covers.style(id) { color = st.color; icon = st.icon }
        }
    }
}

// MARK: - Interruptor visible sobre fondo negro

struct JSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.label
            Spacer(minLength: 8)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? Color(red: 0.19, green: 0.78, blue: 0.35) : Color(white: 0.30))
                    .frame(width: 54, height: 32)
                    .overlay(Capsule().stroke(Color.white.opacity(configuration.isOn ? 0 : 0.35), lineWidth: 1.5))
                Circle()
                    .fill(Color.white)
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .padding(3)
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: configuration.isOn)
            .onTapGesture { configuration.isOn.toggle() }
        }
    }
}

// MARK: - Dónde se ve la estrella de favoritas

struct StarPlacePicker: View {
    @AppStorage("starPlace") private var place = "artist"

    private let options: [(key: String, title: String)] = [
        ("artist", "Junto al artista"), ("cover", "Sobre la carátula"), ("right", "A la derecha")
    ]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(options, id: \.key) { o in
                Button {
                    Haptics.tap(.light)
                    place = o.key
                } label: {
                    VStack(spacing: 8) {
                        preview(o.key)
                        Text(o.title)
                            .font(.inter(12, .semibold)).foregroundStyle(.white)
                            .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity).frame(height: 92)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white, lineWidth: place == o.key ? 2.5 : 0))
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(.top, 4)
    }

    /// Dibujo pequeño de una fila para ver dónde queda la estrella.
    private func preview(_ key: String) -> some View {
        HStack(spacing: 5) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.35)).frame(width: 18, height: 18)
                if key == "cover" {
                    Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow).offset(x: -3, y: -3)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.white.opacity(0.7)).frame(width: 22, height: 3)
                HStack(spacing: 2) {
                    if key == "artist" { Image(systemName: "star.fill").font(.system(size: 6)).foregroundStyle(.yellow) }
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.white.opacity(0.35)).frame(width: 14, height: 3)
                }
            }
            if key == "right" { Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow) }
            Image(systemName: "ellipsis").font(.system(size: 7)).foregroundStyle(.white.opacity(0.6))
        }
        .frame(height: 30)
    }
}
