import SwiftUI

// MARK: - Elegir canciones (con casillas)

/// Lista de la biblioteca con buscador y casillas para elegir varias canciones.
struct TrackPickerList: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @Binding var selection: Set<UUID>
    var exclude: Set<UUID> = []
    @State private var query = ""

    private var shown: [Track] {
        let q = query.trimmingCharacters(in: .whitespaces).folded
        return library.tracks.filter { t in
            if exclude.contains(t.id) { return false }
            if q.isEmpty { return true }
            return t.title.folded.contains(q) || t.artist.folded.contains(q)
        }
    }

    private func toggle(_ id: UUID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    var body: some View {
        let list = shown
        let allChosen = !list.isEmpty && list.allSatisfy { selection.contains($0.id) }
        VStack(spacing: 12) {
            FieldBox {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                    TextField("", text: $query,
                              prompt: Text("Buscar canciones").foregroundColor(Palette.secondaryText))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            HStack {
                Button {
                    if allChosen {
                        for t in list { selection.remove(t.id) }
                    } else {
                        for t in list { selection.insert(t.id) }
                    }
                } label: {
                    Text(allChosen ? "Quitar todas" : "Elegir todas")
                        .font(.inter(15, .semibold))
                        .foregroundStyle(themes.theme.accent)
                }
                Spacer()
                Text("\(selection.count) elegidas")
                    .font(.inter(15, .medium))
                    .foregroundStyle(Palette.secondaryText)
            }
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(list) { t in
                        Button { toggle(t.id) } label: {
                            HStack(spacing: 14) {
                                ArtworkView(track: t, size: 50, radius: 12)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title)
                                        .font(.inter(17, .semibold)).tracking(-0.4)
                                        .foregroundStyle(.white).lineLimit(1)
                                    Text(t.artist.isEmpty ? "Artista desconocido" : t.artist)
                                        .font(.inter(14, .medium))
                                        .foregroundStyle(Palette.secondaryText).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: selection.contains(t.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 26))
                                    .foregroundStyle(selection.contains(t.id) ? themes.theme.accent : AnyShapeStyle(Palette.secondaryText))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
            }
        }
    }
}

// MARK: - Añadir canciones a una playlist

struct PlaylistTracksSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var store: PlaylistStore
    let playlistID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<UUID>()

    private var existing: Set<UUID> {
        Set(store.playlists.first { $0.id == playlistID }?.trackIDs ?? [])
    }

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Añadir canciones")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)
                TrackPickerList(selection: $selection, exclude: existing)
                Button {
                    store.addTracks(Array(selection), to: playlistID)
                    dismiss()
                } label: {
                    Text(selection.isEmpty ? "Elige canciones" : "Añadir \(selection.count)")
                        .font(.inter(17, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(selection.isEmpty ? AnyShapeStyle(Color.white.opacity(0.35)) : themes.theme.accent, in: Capsule())
                }
                .disabled(selection.isEmpty)
                .buttonStyle(PressScaleStyle())
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - Añadir una o varias canciones a una playlist (elegir cuál)

struct AddToPlaylistSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var store: PlaylistStore
    @EnvironmentObject var library: LibraryStore
    let trackIDs: [UUID]
    @Environment(\.dismiss) private var dismiss
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Añadir a playlist")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                Button { newName = ""; showNew = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                        Text("Nueva playlist").font(.inter(17, .bold)).tracking(-0.3)
                        Spacer()
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18).frame(height: 54)
                    .background(themes.theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PressScaleStyle())

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(store.playlists) { pl in
                            Button {
                                store.addTracks(trackIDs, to: pl.id)
                                Haptics.tap()
                                dismiss()
                            } label: {
                                HStack(spacing: 14) {
                                    PlaylistCover(tracks: store.tracks(in: pl, library: library),
                                                  size: 50, radius: 12, playlistID: pl.id)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pl.name)
                                            .font(.inter(18, .semibold)).tracking(-0.4)
                                            .foregroundStyle(.white).lineLimit(1)
                                        Text("\(store.tracks(in: pl, library: library).count) canciones")
                                            .font(.inter(14, .medium))
                                            .foregroundStyle(Palette.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: "plus")
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .padding(.horizontal, 14).frame(height: 70)
                                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                        if store.playlists.isEmpty {
                            Text("Todavía no tienes playlists. Crea la primera con el botón de arriba.")
                                .font(.inter(16)).foregroundStyle(Palette.secondaryText)
                                .padding(.top, 8)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
        }
        .alert("Nueva playlist", isPresented: $showNew) {
            TextField("Nombre", text: $newName)
            Button("Crear") {
                store.create(name: newName, trackIDs: trackIDs)
                dismiss()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Ponle un nombre. Se añadirán las canciones elegidas.")
        }
    }
}
