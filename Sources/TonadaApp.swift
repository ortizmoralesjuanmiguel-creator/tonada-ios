import SwiftUI

@main
struct TonadaApp: App {
    @StateObject private var telegram = TelegramService()
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerService()
    @StateObject private var playlists = PlaylistStore()
    @StateObject private var lyrics = LyricsStore()
    @StateObject private var searchModel = SearchModel()
    @StateObject private var themes = ThemeStore()
    @StateObject private var stats = ListenStats()
    @StateObject private var eq = EQStore()
    @StateObject private var selection = SelectionModel()
    @StateObject private var providers = ProviderStore(
        activeBot: UserDefaults.standard.string(forKey: "botUsername") ?? "")

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("lowPower") private var lowPower = false
    @AppStorage("autoLowPower") private var autoLowPower = true
    @State private var systemLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage("fontChoice") private var fontChoice = FontChoice.inter.rawValue

    var body: some Scene {
        WindowGroup {
            MainTabs()
                .id(fontChoice)
                .environmentObject(telegram)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(player.clock)
                .environmentObject(playlists)
                .environmentObject(lyrics)
                .environmentObject(searchModel)
                .environmentObject(themes)
                .environmentObject(stats)
                .environmentObject(eq)
                .environmentObject(selection)
                .environmentObject(providers)
                .tint(themes.theme.bright)
                .overlay(alignment: .top) { OfflineBanner() }
                .overlay(alignment: .top) { ToastHost() }
                .onChange(of: scenePhase) { phase in
                    player.setBackground(phase != .active)
                    if phase != .active { stats.save() }
                    if phase == .active { AutoTheme.apply(themes) }
                }
                .preferredColorScheme(.dark)
                // Modo ahorro de batería: sin animaciones.
                .transaction { t in
                    if lowPower || (autoLowPower && systemLowPower) { t.animation = nil }
                }
                .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
                    AutoTheme.apply(themes)
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                    systemLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
                .task {
                    AutoTheme.apply(themes)
                    telegram.start()
                    player.libraryProvider = { [library] in library.tracks }
                    player.restore(from: library.tracks)
                    player.onListen = { [stats] track, secs in stats.add(secs, track: track) }
                    await library.autoAlbums()
                }
                .alert("Aviso", isPresented: Binding(
                    get: { telegram.errorText != nil },
                    set: { if !$0 { telegram.errorText = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(telegram.errorText ?? "")
                }
        }
    }
}
