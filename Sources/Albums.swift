import SwiftUI

// MARK: - Lista de álbumes

struct AlbumsScreen: View {
    @EnvironmentObject var library: LibraryStore
    @State private var query = ""
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @State private var confirm = false
    @EnvironmentObject var themes: ThemeStore

    /// Álbumes agrupados por la primera letra de su nombre (en el mismo orden alfabético de siempre).
    private func makeSections(_ list: [Album]) -> [(letter: String, albums: [Album])] {
        var dict: [String: [Album]] = [:]
        var order: [String] = []
        for album in list {
            let s = album.title.trimmingCharacters(in: .whitespacesAndNewlines).folded.uppercased()
            let l: String = (s.first.map { $0.isLetter ? String($0) : "#" }) ?? "#"
            if dict[l] == nil { order.append(l) }
            dict[l, default: []].append(album)
        }
        let letters = order.filter { $0 != "#" }.sorted() + (order.contains("#") ? ["#"] : [])
        return letters.map { ($0, dict[$0] ?? []) }
    }

    @ViewBuilder
    private func albumButton(_ album: Album, side: CGFloat, letter: String? = nil) -> some View {
        if selecting {
            Button {
                if picked.contains(album.key) { picked.remove(album.key) }
                else { picked.insert(album.key) }
            } label: { card(album, side: side, checked: picked.contains(album.key), letter: letter) }
                .buttonStyle(PressScaleStyle())
        } else {
            NavigationLink(value: LibraryDest.album(album.key)) {
                card(album, side: side, checked: false, letter: letter)
            }
            .buttonStyle(PressScaleStyle())
        }
    }

    private var shown: [Album] {
        let q = query.trimmingCharacters(in: .whitespaces).folded
        let all = library.albums
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.folded.contains(q) || $0.artist.folded.contains(q) }
    }

    var body: some View {
        let side = (UIScreen.main.bounds.width - 48 - 16) / 2
        let bigSide = UIScreen.main.bounds.width - 48
        let secs = makeSections(shown)
        ZStack {
            Backdrop()
            ScrollViewReader { proxy in
            ZStack(alignment: .trailing) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    FieldBox {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                            TextField("", text: $query,
                                      prompt: Text("Buscar álbumes").foregroundColor(Palette.secondaryText))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    if library.albums.isEmpty {
                        Text("Aún no se han reconocido álbumes. Se detectan solos a partir de los datos de cada canción; puede tardar un poco si tienes muchas.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                            .lineSpacing(4)
                    }
                    // El primer álbum de cada letra es grande: sirve de marca al bajar.
                    ForEach(secs, id: \.letter) { sec in
                        VStack(alignment: .leading, spacing: 22) {
                            if let first = sec.albums.first {
                                albumButton(first, side: bigSide, letter: sec.letter)
                            }
                            let rest = Array(sec.albums.dropFirst())
                            if !rest.isEmpty {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())],
                                          spacing: 22) {
                                    ForEach(rest) { album in
                                        albumButton(album, side: side)
                                    }
                                }
                            }
                        }
                        .id("alb-\(sec.letter)")
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)

            if !secs.isEmpty {
                IndexBar(letters: secs.map { $0.letter }, color: themes.theme.bright) { l in
                    proxy.scrollTo("alb-\(l)", anchor: .top)
                }
            }
            }
            }
        }
        .navigationTitle("Álbumes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(selecting ? "Listo" : "Seleccionar") {
                    selecting.toggle()
                    picked = []
                }
                .foregroundStyle(.white)
            }
        }
        .overlay(alignment: .bottom) {
            if selecting {
                HStack(spacing: 10) {
                    Button {
                        picked = Set(library.albums.filter { $0.tracks.count == 1 }.map { $0.key })
                    } label: {
                        Text("Elegir de 1 canción")
                            .font(.inter(15, .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 46)
                            .background(Palette.chip, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    Button {
                        if !picked.isEmpty { confirm = true }
                    } label: {
                        Text(picked.isEmpty ? "Quitar álbum" : "Quitar álbum (\(picked.count))")
                            .font(.inter(15, .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).frame(height: 46)
                            .background(Color.red.opacity(picked.isEmpty ? 0.35 : 0.85), in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                .padding(.bottom, 150)
            }
        }
        .confirmationDialog("¿Quitar \(picked.count) álbum(es)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Quitar álbum", role: .destructive) {
                library.removeAlbums(keys: picked)
                picked = []
                selecting = false
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Las canciones no se borran: solo dejan de tener álbum.")
        }
    }

    private func card(_ album: Album, side: CGFloat, checked: Bool, letter: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ArtworkView(track: album.tracks.first, size: side, radius: 22)
                .overlay(alignment: .topLeading) {
                    if let letter {
                        Text(letter)
                            .font(.inter(26, .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 46, minHeight: 46)
                            .background(.black.opacity(0.45), in: Circle())
                            .padding(12)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 28))
                            .foregroundStyle(checked ? Color.white : Color.white.opacity(0.8))
                            .shadow(radius: 3)
                            .padding(10)
                    }
                }
                .opacity(selecting && !checked ? 0.75 : 1)
            Text(album.title)
                .font(.inter(17, .semibold)).tracking(-0.4)
                .foregroundStyle(.white).lineLimit(1)
            Text(album.artist)
                .font(.inter(15, .medium))
                .foregroundStyle(Palette.secondaryText).lineLimit(1)
        }
        .frame(width: side, alignment: .leading)
    }
}

// MARK: - Álbum

struct AlbumDetailScreen: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let key: String

    @State private var tint: Color = Palette.glow
    @State private var query = ""
    @State private var searching = false

    private var album: Album? { library.albums.first { $0.key == key } }

    private func minutesText(_ seconds: Double) -> String {
        let m = max(1, Int((seconds / 60).rounded()))
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    private func subtitle(_ a: Album) -> String {
        var parts: [String] = []
        if let y = a.year { parts.append(String(y)) }
        parts.append(a.tracks.count == 1 ? "1 canción" : "\(a.tracks.count) canciones")
        parts.append(minutesText(a.seconds))
        if let first = a.tracks.first {
            var q = first.format
            if let k = first.kbps { q += " \(k) kbps" }
            parts.append(q)
        }
        return parts.joined(separator: " · ")
    }

    private func guests(_ a: Album) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in a.tracks {
            for n in t.artistParts where !seen.contains(n.folded) {
                seen.insert(n.folded)
                out.append(n)
            }
        }
        return out
    }

    private func playAll(_ a: Album, shuffled: Bool) {
        player.setShuffle(shuffled)
        let list = shuffled ? a.tracks.shuffled() : a.tracks
        if let first = list.first { player.play(first, in: list) }
    }

    var body: some View {
        ZStack {
            if let album {
                content(album)
            } else {
                Backdrop()
            }
        }
        .background {
            ZStack {
                Color.black
                LinearGradient(
                    stops: [
                        .init(color: tint, location: 0),
                        .init(color: tint.opacity(0.7), location: 0.4),
                        .init(color: tint.opacity(0.25), location: 0.75),
                        .init(color: Color.black, location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .ignoresSafeArea()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if let album {
                    Menu {
                        Button { playAll(album, shuffled: false) } label: {
                            Label("Reproducir", systemImage: "play.fill")
                        }
                        Button { playAll(album, shuffled: true) } label: {
                            Label("Aleatorio", systemImage: "shuffle")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
        }
        .task(id: key) { await updateTint() }
    }

    private func updateTint() async {
        guard let t = album?.tracks.first else { return }
        if let img = await ArtworkCache.shared.image(for: t, size: 60), let c = img.coverTint() {
            tint = Color(c)
        } else {
            tint = fallbackTint(for: t)
        }
    }

    private func content(_ a: Album) -> some View {
        let side = UIScreen.main.bounds.width - 48
        let q = query.trimmingCharacters(in: .whitespaces).folded
        let list = q.isEmpty ? a.tracks : a.tracks.filter {
            $0.title.folded.contains(q) || $0.artist.folded.contains(q)
        }
        return ScrollView {
            VStack(spacing: 18) {
                ArtworkView(track: a.tracks.first, size: side, radius: 34)
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .padding(.top, 4)

                VStack(spacing: 8) {
                    Text(a.title)
                        .font(.inter(32, .bold)).tracking(-1.2)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    HStack(spacing: 8) {
                        Circle().fill(Color.white.opacity(0.5))
                            .frame(width: 28, height: 28)
                            .overlay(Text(String(a.artist.prefix(1)).uppercased())
                                .font(.inter(13, .bold)).foregroundStyle(.black))
                        Text(a.artist)
                            .font(.inter(22, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                    }
                    Text(subtitle(a))
                        .font(.inter(15, .medium))
                        .foregroundStyle(Color.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 14) {
                    actionButton("Reproducir", icon: "play.fill") { playAll(a, shuffled: false) }
                    actionButton("Aleatorio", icon: "shuffle") { playAll(a, shuffled: true) }
                }

                Button { withAnimation { searching.toggle(); if !searching { query = "" } } } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 60, height: 60)
                        .background(Color.white.opacity(0.7), in: Circle())
                }
                .buttonStyle(PressScaleStyle())

                if searching {
                    FieldBox {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                            TextField("", text: $query,
                                      prompt: Text("Buscar en el álbum").foregroundColor(Palette.secondaryText))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                }

                VStack(spacing: 0) {
                    ForEach(list) { t in
                        TrackRow(track: t, list: a.tracks, compact: true)
                    }
                }

                HStack {
                    Text(a.tracks.count == 1 ? "1 CANCIÓN" : "\(a.tracks.count) CANCIONES")
                    Spacer()
                    Text("FIN DE LÍNEA").tracking(6)
                    Spacer()
                    Text("\(max(1, Int((a.seconds / 60).rounded()))) MINUTOS")
                }
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.7))
                .padding(.vertical, 12)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1) }

                VStack(alignment: .leading, spacing: 14) {
                    Text("Artistas")
                        .font(.inter(24, .bold)).tracking(-0.7)
                        .foregroundStyle(.white)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(guests(a), id: \.self) { name in
                                NavigationLink(value: LibraryDest.artist(name)) {
                                    VStack(spacing: 8) {
                                        Circle().fill(Color.black.opacity(0.28))
                                            .frame(width: 92, height: 92)
                                            .overlay(Image(systemName: "person.fill")
                                                .font(.system(size: 34))
                                                .foregroundStyle(Color.white.opacity(0.6)))
                                        Text(name)
                                            .font(.inter(16, .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .frame(width: 96)
                                    }
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)

                BottomSpacer()
            }
            .padding(.horizontal, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 20, weight: .bold))
                Text(title).font(.inter(19, .semibold)).tracking(-0.4)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
    }
}
