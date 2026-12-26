import SwiftUI
import PhotosUI

/// Editor de los datos de una canción: título, artista, álbum, portada y letra.
struct EditTrackSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var lyrics: LyricsStore
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var year = ""
    @State private var lyricsText = ""
    @State private var originalLyrics = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var newCover: Data?
    @State private var coverPreview: UIImage?
    @State private var loaded = false

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Editar canción")
                            .font(.inter(28, .bold)).tracking(-1)
                            .foregroundStyle(.white)
                        Spacer()
                        RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                    }
                    .padding(.top, 20)

                    // Portada
                    HStack(spacing: 16) {
                        if let img = coverPreview {
                            Image(uiImage: img)
                                .resizable().scaledToFill()
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        } else {
                            ArtworkView(track: track, size: 96, radius: 18)
                        }
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            HStack(spacing: 8) {
                                Image(systemName: "photo")
                                Text("Cambiar portada")
                            }
                            .font(.inter(16, .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).frame(height: 46)
                            .background(Color.white.opacity(0.14), in: Capsule())
                        }
                    }

                    field("Título", text: $title)
                    field("Artista", text: $artist)
                    field("Álbum", text: $album)
                    field("Año", text: $year, keyboard: .numberPad)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Letra")
                            .font(.inter(14, .semibold)).foregroundStyle(Palette.secondaryText)
                        TextEditor(text: $lyricsText)
                            .scrollContentBackground(.hidden)
                            .font(.inter(16))
                            .foregroundStyle(.white)
                            .frame(minHeight: 220)
                            .padding(10)
                            .background(Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        Text("Pega la letra. Si trae tiempos como [01:23.45], se sincroniza con la canción. Déjala vacía para quitarla.")
                            .font(.inter(13)).foregroundStyle(Palette.secondaryText)
                    }

                    Button(action: save) {
                        Text("Guardar")
                            .font(.inter(18, .bold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 56)
                            .background(themes.theme.accent, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .padding(.top, 6)
                    .padding(.bottom, 30)
                }
                .padding(.horizontal, 22)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .onAppear(perform: fill)
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let img = UIImage(data: data) else { return }
                let small = Self.shrink(img, maxSide: 1200)
                coverPreview = small
                newCover = small.jpegData(compressionQuality: 0.9)
            }
        }
    }

    private func fill() {
        guard !loaded else { return }
        loaded = true
        let t = library.tracks.first { $0.id == track.id } ?? track
        title = t.title
        artist = t.artist
        album = t.album ?? ""
        year = t.year.map(String.init) ?? ""
        originalLyrics = lyrics.storedText(for: t)
        lyricsText = originalLyrics
    }

    private func field(_ label: String, text: Binding<String>,
                       keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.inter(14, .semibold)).foregroundStyle(Palette.secondaryText)
            TextField("", text: text)
                .keyboardType(keyboard)
                .font(.inter(17))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 50)
                .background(Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private static func shrink(_ img: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(img.size.width, img.size.height)
        guard longest > maxSide else { return img }
        let k = maxSide / longest
        let size = CGSize(width: img.size.width * k, height: img.size.height * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        guard let updated = library.update(
            track.id,
            title: cleanTitle.isEmpty ? track.title : cleanTitle,
            artist: artist.trimmingCharacters(in: .whitespaces),
            album: album.trimmingCharacters(in: .whitespaces),
            year: Int(year.trimmingCharacters(in: .whitespaces)),
            customCover: newCover != nil
        ) else { dismiss(); return }

        if let data = newCover {
            ArtworkCache.shared.setCustomCover(data, for: updated)
        }
        if lyricsText != originalLyrics {
            lyrics.saveCustom(lyricsText, for: updated)
        }
        player.refresh(updated)
        // Si entra a un álbum que ya existe, toma la carátula de ese álbum.
        let newAlbum = album.trimmingCharacters(in: .whitespaces)
        if newCover == nil, !newAlbum.isEmpty, newAlbum.folded != (track.album ?? "").folded {
            let key = updated.primaryArtist.folded
            let mates = library.tracks.filter {
                $0.id != updated.id && ($0.album ?? "").folded == newAlbum.folded && $0.primaryArtist.folded == key
            }
            Task { @MainActor in
                for t in mates {
                    if let img = await ArtworkCache.shared.image(for: t, size: 900),
                       let data = img.jpegData(compressionQuality: 0.92) {
                        ArtworkCache.shared.setCustomCover(data, for: updated)
                        if let u = library.update(updated.id, title: updated.title, artist: updated.artist,
                                                  album: updated.album, year: updated.year, customCover: true) {
                            player.refresh(u)
                        }
                        break
                    }
                }
            }
        }
        dismiss()
    }
}
