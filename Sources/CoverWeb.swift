import SwiftUI
import WebKit

/// Búsqueda de carátulas en el navegador (Google Imágenes). Al tocar una imagen grande se descarga,
/// se recorta a cuadrado y se guarda como carátula de la canción.
struct CoverWebSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.dismiss) private var dismiss
    let track: Track
    let term: String
    var onDone: () -> Void = {}

    @StateObject private var web = CoverWebModel()
    @State private var saving = false
    @State private var message: String? = nil

    private var url: URL? {
        var c = URLComponents(string: "https://www.google.com/search")
        c?.queryItems = [
            URLQueryItem(name: "q", value: term + " portada"),
            URLQueryItem(name: "tbm", value: "isch")
        ]
        return c?.url
    }

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            VStack(spacing: 10) {
                HStack {
                    RoundIconButton(systemName: "chevron.left", size: 44) { web.view.goBack() }
                    Spacer()
                    Text("Buscar en el navegador")
                        .font(.inter(18, .bold)).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.horizontal, 16).padding(.top, 14)

                Text(message ?? "Toca una imagen y, cuando se vea grande, tócala otra vez para usarla.")
                    .font(.inter(14)).foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22)

                CoverWebView(model: web) { src in
                    Task { await use(src) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 10)
                .overlay {
                    if saving {
                        ZStack {
                            Color.black.opacity(0.5)
                            ProgressView().tint(.white)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 10)
                    }
                }

                Button { web.pickVisible() } label: {
                    Text("Usar la imagen que se ve")
                        .font(.inter(17, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(themes.theme.bright, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.horizontal, 22).padding(.bottom, 10)
                .disabled(saving)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .onAppear { if let url { web.view.load(URLRequest(url: url)) } }
    }

    private func use(_ src: String) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var data: Data? = nil
        if src.hasPrefix("data:"), let comma = src.firstIndex(of: ",") {
            data = Data(base64Encoded: String(src[src.index(after: comma)...]),
                        options: .ignoreUnknownCharacters)
        } else if let u = URL(string: src) {
            var req = URLRequest(url: u)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
                         forHTTPHeaderField: "User-Agent")
            data = try? await URLSession.shared.data(for: req).0
        }
        guard let data, let img = UIImage(data: data), let out = Self.square(img) else {
            message = "No pude descargar esa imagen. Prueba con otra."
            return
        }
        ArtworkCache.shared.setCustomCover(out, for: track)
        if let current = library.tracks.first(where: { $0.id == track.id }),
           let updated = library.update(current.id, title: current.title, artist: current.artist,
                                        album: current.album, year: current.year, customCover: true) {
            player.refresh(updated)
        }
        onDone()
        dismiss()
    }

    /// Recorta al centro en cuadrado y limita a 1000×1000 (JPEG).
    static func square(_ image: UIImage) -> Data? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        let side = min(w, h)
        guard side > 0,
              let cropped = cg.cropping(to: CGRect(x: (w - side) / 2, y: (h - side) / 2,
                                                   width: side, height: side)) else { return nil }
        let target = CGFloat(min(side, 1000))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: target, height: target), format: format)
        let result = renderer.image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: 0, width: target, height: target))
        }
        return result.jpegData(compressionQuality: 0.9)
    }
}

@MainActor
final class CoverWebModel: ObservableObject {
    let view: WKWebView
    fileprivate var handler: ((String) -> Void)?

    init() {
        let config = WKWebViewConfiguration()
        let js = """
        function jyvenPost(img) {
          if (!img) return;
          var src = img.currentSrc || img.src || '';
          if (!src) return;
          window.webkit.messageHandlers.jyven.postMessage({src: src, w: img.naturalWidth || 0, h: img.naturalHeight || 0});
        }
        document.addEventListener('click', function(e) {
          var el = e.target;
          if (el && el.tagName === 'IMG' && (el.naturalWidth || 0) >= 300) { jyvenPost(el); }
        }, true);
        window.jyvenPickVisible = function() {
          var best = null, area = 0;
          var imgs = document.images;
          for (var i = 0; i < imgs.length; i++) {
            var r = imgs[i].getBoundingClientRect();
            if (r.bottom < 0 || r.top > window.innerHeight || r.width < 80) continue;
            var a = (imgs[i].naturalWidth || 0) * (imgs[i].naturalHeight || 0);
            if (a > area) { area = a; best = imgs[i]; }
          }
          jyvenPost(best);
        };
        """
        config.userContentController.addUserScript(
            WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        view.allowsBackForwardNavigationGestures = true
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
    }

    func pickVisible() {
        view.evaluateJavaScript("window.jyvenPickVisible && window.jyvenPickVisible();", completionHandler: nil)
    }
}

struct CoverWebView: UIViewRepresentable {
    let model: CoverWebModel
    let onPick: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    func makeUIView(context: Context) -> WKWebView {
        model.view.configuration.userContentController.removeScriptMessageHandler(forName: "jyven")
        model.view.configuration.userContentController.add(context.coordinator, name: "jyven")
        return model.view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onPick = onPick
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onPick: (String) -> Void
        init(_ onPick: @escaping (String) -> Void) { self.onPick = onPick }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let src = body["src"] as? String else { return }
            onPick(src)
        }
    }
}
