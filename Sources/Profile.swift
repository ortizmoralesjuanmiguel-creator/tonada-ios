import SwiftUI
import PhotosUI

// MARK: - Perfil

struct ProfileView: View {
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var stats: ListenStats
    let active: Bool

    @State private var shown: Double = 0
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var customAvatar: UIImage? = ProfileView.loadAvatar()

    private static var avatarURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("profile-avatar.jpg")
    }

    private static func loadAvatar() -> UIImage? {
        guard let d = try? Data(contentsOf: avatarURL) else { return nil }
        return UIImage(data: d)
    }

    private var name: String {
        let n = telegram.me?.name ?? ""
        return n.isEmpty ? "Invitado" : n
    }

    private var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    private static func joinedText() -> String {
        let d = UserDefaults.standard
        var t = d.double(forKey: "joinedAt")
        if t == 0 {
            t = Date().timeIntervalSince1970
            d.set(t, forKey: "joinedAt")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "es")
        f.dateFormat = "d MMM yyyy"
        return "unido el " + f.string(from: Date(timeIntervalSince1970: t))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        header
                        listeningCard
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Ajustes")
                                .font(.inter(20, .semibold)).tracking(-0.5)
                                .foregroundStyle(.white)
                            NavigationLink {
                                SettingsView(embedded: true)
                            } label: {
                                HStack(spacing: 18) {
                                    Circle().fill(Color.white.opacity(0.85))
                                        .frame(width: 52, height: 52)
                                        .overlay(Image(systemName: "gearshape")
                                            .font(.system(size: 22))
                                            .foregroundStyle(.black))
                                    Text("Abrir ajustes")
                                        .font(.inter(22, .semibold)).tracking(-0.6)
                                        .foregroundStyle(.white)
                                    Spacer()
                                }
                                .padding(16)
                                .background(Palette.card, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                        .padding(.horizontal, 20)
                        BottomSpacer()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear(perform: replay)
        .onChange(of: stats.revision) { _ in replay() }
        .onChange(of: active) { isOn in
            if isOn { replay() }
        }
    }

    private func replay() {
        // Sin animación de conteo: el tiempo aparece ya con su valor real (antes subía desde 0).
        stats.rollMonthIfNeeded()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { shown = stats.monthTotal / 60 }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(Greeting.text(name: firstName))
                .font(.inter(34, .bold)).tracking(-1.2)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.top, 62)
            identityCard
            StreakBadge()
            if telegram.me == nil {
                Text("Inicia sesión con Telegram en la pestaña Buscar para ver aquí tu nombre y tu foto.")
                    .font(.inter(15)).foregroundStyle(Palette.secondaryText)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    RoundedRectangle(cornerRadius: 40, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .frame(width: w, height: h + 400)
                        .position(x: w / 2, y: (h - 400) / 2)
                    Text("JYVEN")
                        .font(.inter(170, .extrabold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.1)
                        .foregroundStyle(Color.white.opacity(0.06))
                        .frame(width: h * 0.9)
                        .rotationEffect(.degrees(90))
                        .position(x: w - 62, y: h / 2)
                }
            }
        }
    }

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 22) {
                avatar
                VStack(alignment: .leading, spacing: 6) {
                    Text("TARJETA DE IDENTIDAD DE")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Palette.secondaryText)
                    Text(name)
                        .font(.inter(30, .bold)).tracking(-1)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(Self.joinedText())
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 58)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.10))
        .overlay(alignment: .trailing) {
            ZStack {
                Color.black.opacity(0.25)
                Text(name.uppercased())
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .lineLimit(1)
                    .fixedSize()
                    .rotationEffect(.degrees(90))
            }
            .frame(width: 44)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private var avatar: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            avatarImage
        }
        .buttonStyle(.plain)
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data),
                   let out = CoverWebSheet.square(img),
                   (try? out.write(to: Self.avatarURL, options: .atomic)) != nil {
                    customAvatar = UIImage(data: out)
                }
                pickerItem = nil
            }
        }
    }

    @ViewBuilder
    private var avatarImage: some View {
        if let img = customAvatar ?? telegram.me?.photo.flatMap({ UIImage(data: $0) }) {
            Image(uiImage: img)
                .resizable().scaledToFill()
                .frame(width: 92, height: 92)
                .clipShape(Circle())
        } else {
            Circle().fill(Color.white.opacity(0.15))
                .frame(width: 92, height: 92)
                .overlay(
                    Text(String(name.prefix(1)).uppercased())
                        .font(.inter(38, .bold))
                        .foregroundStyle(.white)
                )
        }
    }

    private var listeningCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                CountingTime(minutes: shown)
                    .frame(height: 72)
                Spacer(minLength: 0)
                Text("Escuchado\neste mes")
                    .font(.system(size: 15, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize()
            }
            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
            NavigationLink {
                StatsScreen()
            } label: {
                HStack(spacing: 8) {
                    Text("Ver estadísticas")
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                }
                .font(.inter(18, .semibold))
                .foregroundStyle(Palette.secondaryText)
            }
            .buttonStyle(PressScaleStyle())
        }
        .padding(24)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .padding(.horizontal, 20)
    }
}
