import SwiftUI

let accent = Color(red: 1.0, green: 0.80, blue: 0.20)

@main
struct TonadaApp: App {
    @StateObject private var telegram = TelegramService()
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerService()

    var body: some Scene {
        WindowGroup {
            MainTabs()
                .environmentObject(telegram)
                .environmentObject(library)
                .environmentObject(player)
                .tint(accent)
                .preferredColorScheme(.dark)
                .task { telegram.start() }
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
