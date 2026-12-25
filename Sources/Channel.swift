import SwiftUI

// MARK: - Modelo: audios de un canal

@MainActor
final class ChannelModel: ObservableObject {
    @Published var items: [TelegramService.ChannelItem] = []
    @Published var loading = false
    @Published var finished = false
    @Published var busy: Set<Int64> = []
    @Published var saved: Set<Int64> = []

    private var next: Int64 = 0
    private var documents = false

    /// Empieza de cero (por ejemplo, al cambiar de canal).
    func reset() {
        items = []
        finished = false
        saved = []
        busy = []
        next = 0
        documents = false
    }

    func loadMore(telegram: TelegramService) async {
        guard !loading, !finished else { return }
        loading = true
        defer { loading = false }
        var tries = 0
        while tries < 4 {
            tries += 1
            guard let page = await telegram.channelPage(from: next, documents: documents) else { return }
            let known = Set(items.map { $0.id })
            items += page.items.filter { !known.contains($0.id) }
            next = page.next
            if next == 0 {
                // Si el canal no tiene audios "de música", se prueba con archivos sueltos (mp3 enviados como documento).
                if !documents && items.isEmpty {
                    documents = true
                    continue
                }
                finished = true
            }
            if !page.items.isEmpty || finished { return }
        }
    }

    func isSaved(_ item: TelegramService.ChannelItem, library: LibraryStore) -> Bool {
        saved.contains(item.id) || library.track(forKey: item.audio.key) != nil
    }

    func save(_ item: TelegramService.ChannelItem, play: Bool,
              telegram: TelegramService, library: LibraryStore, player: PlayerService) async {
        guard !busy.contains(item.id) else { return }
        if let existing = library.track(forKey: item.audio.key) {
            saved.insert(item.id)
            if play { player.play(existing, in: library.tracks) }
            return
        }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do {
            let url = try await telegram.download(item.audio)
            let track = try library.importFile(at: url, audio: item.audio)
            ToastCenter.show("Se añadió «\(track.title)» a la biblioteca")
            telegram.discardCache(item.audio)
            if let cover = await telegram.downloadCover(item.audio) {
                ArtworkCache.shared.saveCover(from: cover, for: track)
            }
            saved.insert(item.id)
            if play { player.play(track, in: library.tracks) }
        } catch {
            telegram.errorText = TelegramService.describe(error)
        }
    }
}

// MARK: - Pantalla de un canal

struct ChannelView: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var providers: ProviderStore
    @StateObject private var model = ChannelModel()

    private var name: String { ProviderStore.clean(telegram.botUsername) }
    private var ready: Bool { telegram.connectedName == name && !name.isEmpty }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ScreenTitle(text: "Canal").padding(.top, 14)

                NavigationLink {
                    ProvidersView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "megaphone.fill")
                        Text(providers.label(name)).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    }
                    .font(.inter(16, .semibold)).tracking(-0.3)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(height: 46)
                    .background(Palette.field, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())

                if !model.items.isEmpty {
                    Text("\(model.items.count) canciones" + (model.finished ? "" : " cargadas"))
                        .font(.inter(15, .medium))
                        .foregroundStyle(Palette.secondaryText)
                }

                ForEach(model.items) { item in
                    ChannelRow(item: item, model: model)
                        .onAppear {
                            if item.id == model.items.last?.id {
                                Task { await model.loadMore(telegram: telegram) }
                            }
                        }
                }

                if model.loading || !ready {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 16)
                } else if model.items.isEmpty && model.finished {
                    HintCard(title: "No encontré canciones",
                             text: "Este canal no tiene archivos de audio, o no es público. Prueba con otro.")
                }

                BottomSpacer()
            }
            .padding(.horizontal, 24)
        }
        .task(id: telegram.connectedName) {
            guard ready else { return }
            model.reset()
            await model.loadMore(telegram: telegram)
        }
    }
}

struct ChannelRow: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let item: TelegramService.ChannelItem
    @ObservedObject var model: ChannelModel

    var body: some View {
        let busy = model.busy.contains(item.id)
        let saved = model.isSaved(item, library: library)

        HStack(spacing: 8) {
            Button {
                Task { await model.save(item, play: true, telegram: telegram, library: library, player: player) }
            } label: {
                HStack(spacing: 16) {
                    InlineThumb(fileId: item.audio.coverFileId, size: 64, seed: item.audio.title)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.audio.title)
                            .font(.inter(19, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        if !item.audio.artist.isEmpty {
                            Text(item.audio.artist)
                                .font(.inter(16, .medium)).tracking(-0.3)
                                .foregroundStyle(Palette.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())

            Button {
                Task { await model.save(item, play: false, telegram: telegram, library: library, player: player) }
            } label: {
                Group {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: saved ? "checkmark" : "arrow.down.to.line")
                            .font(.system(size: 18, weight: .semibold))
                    }
                }
                .foregroundStyle(saved ? themes.theme.accent : AnyShapeStyle(Color.white))
                .frame(width: 52, height: 52)
                .background(Palette.chip, in: Circle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(busy || saved)
        }
    }
}
