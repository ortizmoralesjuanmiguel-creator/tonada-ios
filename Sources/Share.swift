import SwiftUI
import Photos
import CoreImage
import AVFoundation
import UIKit

// MARK: - Datos

struct ShareLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let time: Double?
    let end: Double?
}

struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ShareCard {
    let title: String
    let artist: String
    let cover: UIImage
    let lines: [String]
    let starts: [Double]     // segundos desde el inicio del trozo (vacío si la letra no tiene tiempos)
    let ends: [Double]
    let duration: Double
    var style: ShareStyle = ShareStyle.current
}

final class CancelFlag: @unchecked Sendable {
    var value = false
}

// MARK: - Dibujo de la tarjeta y creación del vídeo

enum ShareRenderer {
    struct Layout {
        let font: UIFont
        let heights: [CGFloat]
        let gap: CGFloat
        let top: CGFloat
        let maxW: CGFloat
    }

    private static func font(_ size: CGFloat) -> UIFont {
        UIFont(name: "Inter24pt-Bold", size: size) ?? UIFont.systemFont(ofSize: size, weight: .bold)
    }

    private static func paragraph(_ mode: NSLineBreakMode, center: Bool = false) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = mode
        if center { p.alignment = .center }
        return p
    }

    private static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Fondo con desenfoque gaussiano real (sin cuadros): la carátula a pantalla completa, muy borrosa y oscurecida.
    private static func blurredBackground(cover: UIImage) -> CGImage? {
        guard let cg = cover.cgImage else { return nil }
        let W: CGFloat = 540, H: CGFloat = 960
        let cw = CGFloat(cg.width), ch = CGFloat(cg.height)
        guard cw > 0, ch > 0 else { return nil }
        let scale = max(W / cw, H / ch)
        let dw = cw * scale, dh = ch * scale
        let moved = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (W - dw) / 2, y: (H - dh) / 2))
        let blurred = moved.clampedToExtent()
            .applyingGaussianBlur(sigma: 34)
            .cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let blurCG = context.createCGImage(blurred, from: CGRect(x: 0, y: 0, width: W, height: H)),
              let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
        ctx.draw(blurCG, in: CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        return ctx.makeImage()
    }

    /// Fondo difuminado con los colores de la carátula.
    static func background(cover: UIImage, style: ShareStyle = .classic) -> CGImage? {
        if style == .dark || style == .color, let flat = flatBackground(cover: cover, style: style) { return flat }
        if let smooth = blurredBackground(cover: cover) { return smooth }
        let w = 36, h = 64
        guard let cg = cover.cgImage,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
        let cw = CGFloat(cg.width), ch = CGFloat(cg.height)
        let scale = max(CGFloat(w) / cw, CGFloat(h) / ch)
        let dw = cw * scale, dh = ch * scale
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: (CGFloat(w) - dw) / 2, y: (CGFloat(h) - dh) / 2, width: dw, height: dh))
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard var img = ctx.makeImage() else { return nil }
        // Se agranda de 2 en 2 veces: de golpe se veían los píxeles como cuadros; así queda un difuminado suave.
        for _ in 0..<4 {
            let nw = img.width * 2, nh = img.height * 2
            guard let c2 = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { break }
            c2.interpolationQuality = .high
            c2.draw(img, in: CGRect(x: 0, y: 0, width: nw, height: nh))
            if let next = c2.makeImage() { img = next } else { break }
        }
        return img
    }

    /// Fondos lisos: casi negro, o el color más vistoso de la carátula que se apaga hacia negro.
    private static func flatBackground(cover: UIImage, style: ShareStyle) -> CGImage? {
        let W = 540, H = 960
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
        let top: UIColor
        if style == .color, let c = cover.coverTint() {
            top = c
        } else {
            top = UIColor(white: 0.16, alpha: 1)
        }
        let colors = [top.cgColor, UIColor.black.cgColor] as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return nil }
        // CoreGraphics tiene el origen abajo: el color queda arriba.
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: CGFloat(H)), end: CGPoint(x: 0, y: CGFloat(H) * 0.1), options: [.drawsAfterEndLocation])
        return ctx.makeImage()
    }

    static func layout(_ card: ShareCard, W: CGFloat) -> Layout {
        let s = W / 720
        let maxW = W - 112 * s
        let areaTop = 330 * s
        let areaH = 700 * s
        var size = 64 * s
        let para = paragraph(.byWordWrapping, center: card.style.centered)
        while true {
            let f = font(size)
            var hs: [CGFloat] = []
            for t in card.lines {
                let r = (t as NSString).boundingRect(
                    with: CGSize(width: maxW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: f, .paragraphStyle: para], context: nil)
                hs.append(ceil(r.height))
            }
            let gap = size * 0.5
            let total = hs.reduce(0, +) + gap * CGFloat(max(0, hs.count - 1))
            if total <= areaH || size <= 28 * s {
                return Layout(font: f, heights: hs, gap: gap,
                              top: areaTop + max(0, (areaH - total) / 2), maxW: maxW)
            }
            size -= 2 * s
        }
    }

    /// Dibuja un fotograma. `t` es el segundo dentro del trozo; con nil se ve toda la letra encendida.
    static func lineAlpha(_ card: ShareCard, _ i: Int, _ t: Double?) -> CGFloat {
        guard let t, i < card.starts.count else { return 1 }
        let a = card.starts[i], b = card.ends[i]
        if t < a { return 0.32 }
        if t < b { return 0.32 + 0.68 * CGFloat(min(1, (t - a) / 0.3)) }
        return 0.6
    }

    static func draw(_ card: ShareCard, bg: CGImage, layout: Layout, t: Double?,
                     into ctx: CGContext, W: CGFloat, H: CGFloat,
                     withLines: Bool = true, withBar: Bool = true) {
        let s = W / 720
        ctx.saveGState()
        ctx.translateBy(x: 0, y: H)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)

        ctx.interpolationQuality = .high
        UIImage(cgImage: bg).draw(in: CGRect(x: 0, y: 0, width: W, height: H))
        let colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.5).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H * 0.55), end: CGPoint(x: 0, y: H), options: [])
        }

        // Cabecera: carátula, título y artista.
        let coverRect = CGRect(x: 56 * s, y: 150 * s, width: 110 * s, height: 110 * s)
        ctx.saveGState()
        UIBezierPath(roundedRect: coverRect, cornerRadius: 22 * s).addClip()
        card.cover.draw(in: coverRect)
        ctx.restoreGState()

        let tail = paragraph(.byTruncatingTail)
        let textX = 190 * s
        let textW = W - textX - 56 * s
        (card.title as NSString).draw(
            in: CGRect(x: textX, y: 166 * s, width: textW, height: 46 * s),
            withAttributes: [.font: font(36 * s), .foregroundColor: UIColor.white, .paragraphStyle: tail])
        (card.artist as NSString).draw(
            in: CGRect(x: textX, y: 214 * s, width: textW, height: 40 * s),
            withAttributes: [.font: font(28 * s),
                             .foregroundColor: UIColor.white.withAlphaComponent(0.7), .paragraphStyle: tail])

        // Letra.
        let wrap = paragraph(.byWordWrapping, center: card.style.centered)
        var y = layout.top
        for (i, text) in card.lines.enumerated() {
            if withLines {
                (text as NSString).draw(
                    in: CGRect(x: 56 * s, y: y, width: layout.maxW, height: layout.heights[i]),
                    withAttributes: [.font: layout.font,
                                     .foregroundColor: UIColor.white.withAlphaComponent(lineAlpha(card, i, t)),
                                     .paragraphStyle: wrap])
            }
            y += layout.heights[i] + layout.gap
        }

        // Pie: marca y barra de progreso.
        ("♪  JYVEN" as NSString).draw(
            at: CGPoint(x: 56 * s, y: H - 150 * s),
            withAttributes: [.font: font(30 * s), .foregroundColor: UIColor.white.withAlphaComponent(0.75)])
        if withBar, let t, card.duration > 0 {
            let barY = H - 90 * s
            let full = W - 112 * s
            UIColor.white.withAlphaComponent(0.2).setFill()
            UIBezierPath(roundedRect: CGRect(x: 56 * s, y: barY, width: full, height: 6 * s),
                         cornerRadius: 3 * s).fill()
            UIColor.white.setFill()
            let p = CGFloat(min(1, max(0, t / card.duration)))
            UIBezierPath(roundedRect: CGRect(x: 56 * s, y: barY, width: max(6 * s, full * p), height: 6 * s),
                         cornerRadius: 3 * s).fill()
        }

        UIGraphicsPopContext()
        ctx.restoreGState()
    }

    /// Imagen de la tarjeta (con toda la letra encendida).
    static func image(_ card: ShareCard, width: Int) -> UIImage? {
        let w = width, h = width * 16 / 9
        guard let bg = background(cover: card.cover, style: card.style),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
        let lay = layout(card, W: CGFloat(w))
        draw(card, bg: bg, layout: lay, t: nil, into: ctx, W: CGFloat(w), H: CGFloat(h))
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out)
    }

    static func makeImageFile(_ card: ShareCard) -> URL? {
        guard let img = image(card, width: 1080), let data = img.jpegData(compressionQuality: 0.92) else { return nil }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("JYVEN-letra.jpg")
        try? FileManager.default.removeItem(at: url)
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    /// Una línea de letra ya dibujada (blanco sobre transparente), para reutilizarla en cada fotograma.
    private static func renderLine(_ text: String, layout: Layout, scale: CGFloat, center: Bool = false) -> CGImage? {
        let w = Int(ceil(layout.maxW)), h = Int(ceil(layout.heights.max() ?? 0)) + 4
        _ = scale
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        (text as NSString).draw(
            in: CGRect(x: 0, y: 0, width: layout.maxW, height: CGFloat(h)),
            withAttributes: [.font: layout.font, .foregroundColor: UIColor.white,
                             .paragraphStyle: paragraph(.byWordWrapping, center: center)])
        UIGraphicsPopContext()
        return ctx.makeImage()
    }

    /// Crea el vídeo mudo con la letra animada. Lo pesado (fondo, textos) se dibuja una sola vez
    /// y cada fotograma solo junta esas piezas, por eso es muy rápido.
    private static func writeSilent(_ card: ShareCard, flag: CancelFlag,
                                    progress: @escaping @Sendable (Double) -> Void) -> URL? {
        let w = 720, h = 1280, fps = 15
        let W = CGFloat(w), H = CGFloat(h), s = W / 720
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("JYVEN-silent.mp4")
        try? FileManager.default.removeItem(at: url)
        guard let bg = background(cover: card.cover, style: card.style),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let lay = layout(card, W: W)

        // Capa fija: fondo, cabecera y marca.
        guard let baseCtx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
        draw(card, bg: bg, layout: lay, t: nil, into: baseCtx, W: W, H: H, withLines: false, withBar: false)
        guard let base = baseCtx.makeImage() else { return nil }

        // Una imagen por cada línea de la letra y su posición.
        var lineImages: [CGImage] = []
        var lineRects: [CGRect] = []
        var y = lay.top
        for (i, text) in card.lines.enumerated() {
            guard let img = renderLine(text, layout: lay, scale: s, center: card.style.centered) else { return nil }
            lineImages.append(img)
            // Posición en coordenadas de CoreGraphics (origen abajo a la izquierda).
            lineRects.append(CGRect(x: 56 * s, y: H - y - CGFloat(img.height),
                                    width: CGFloat(img.width), height: CGFloat(img.height)))
            y += lay.heights[i] + lay.gap
        }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000,
                                              AVVideoExpectedSourceFrameRateKey: fps]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h
            ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let barFull = W - 112 * s
        let barY = 84 * s          // desde abajo
        let total = max(1, Int(ceil(card.duration * Double(fps))))
        for i in 0..<total {
            if flag.value {
                writer.cancelWriting()
                return nil
            }
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            guard let pool = adaptor.pixelBufferPool else { return nil }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard let buffer = pixelBuffer else { return nil }

            CVPixelBufferLockBaseAddress(buffer, [])
            guard let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else {
                CVPixelBufferUnlockBaseAddress(buffer, [])
                return nil
            }
            let t = Double(i) / Double(fps)
            ctx.interpolationQuality = .low
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: W, height: H))
            for (k, img) in lineImages.enumerated() {
                ctx.setAlpha(lineAlpha(card, k, t))
                ctx.draw(img, in: lineRects[k])
            }
            ctx.setAlpha(1)
            // Barra de progreso.
            let track = CGPath(roundedRect: CGRect(x: 56 * s, y: barY, width: barFull, height: 6 * s),
                               cornerWidth: 3 * s, cornerHeight: 3 * s, transform: nil)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.2).cgColor)
            ctx.addPath(track)
            ctx.fillPath()
            let p = CGFloat(min(1, max(0, t / card.duration)))
            let fill = CGPath(roundedRect: CGRect(x: 56 * s, y: barY, width: max(6 * s, barFull * p), height: 6 * s),
                              cornerWidth: 3 * s, cornerHeight: 3 * s, transform: nil)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.addPath(fill)
            ctx.fillPath()
            CVPixelBufferUnlockBaseAddress(buffer, [])

            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: Int32(fps)))
            if i % 5 == 0 { progress(0.9 * Double(i) / Double(total)) }
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return writer.status == .completed ? url : nil
    }

    /// Recorta el trozo de la canción (sin fundido al final). Es corto y rápido.
    private static func trimAudio(_ audio: URL, startAt: Double, duration: Double) async -> URL? {
        let asset = AVURLAsset(url: audio)
        let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("JYVEN-clip.m4a")
        try? FileManager.default.removeItem(at: out)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        session.outputURL = out
        session.outputFileType = .m4a
        session.timeRange = CMTimeRange(start: CMTime(seconds: startAt, preferredTimescale: 600),
                                        duration: CMTime(seconds: duration, preferredTimescale: 600))
        await session.export()
        return session.status == .completed ? out : nil
    }

    /// Vídeo final: letra animada + el trozo de la canción.
    static func makeVideo(_ card: ShareCard, audio: URL, startAt: Double, flag: CancelFlag,
                          progress: @escaping @Sendable (Double) -> Void) async -> URL? {
        // El vídeo y el audio se preparan a la vez.
        async let clip = trimAudio(audio, startAt: startAt, duration: card.duration)
        let silent = await Task.detached(priority: .userInitiated) {
            writeSilent(card, flag: flag, progress: progress)
        }.value
        let clipURL = await clip
        guard let silent, let clipURL, !flag.value else { return nil }
        progress(0.92)

        let vAsset = AVURLAsset(url: silent)
        let aAsset = AVURLAsset(url: clipURL)
        guard let vSrc = try? await vAsset.loadTracks(withMediaType: .video).first,
              let aSrc = try? await aAsset.loadTracks(withMediaType: .audio).first else { return nil }

        let comp = AVMutableComposition()
        guard let vComp = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aComp = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        let dur = CMTime(seconds: card.duration, preferredTimescale: 600)
        do {
            try vComp.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: vSrc, at: .zero)
            let audioLen = min(dur, (try? await aAsset.load(.duration)) ?? dur)
            try aComp.insertTimeRange(CMTimeRange(start: .zero, duration: audioLen), of: aSrc, at: .zero)
        } catch { return nil }

        let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("JYVEN-video.mp4")
        // Sin recodificar: solo se unen el video y el audio ya preparados.
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality] {
            try? FileManager.default.removeItem(at: out)
            guard let session = AVAssetExportSession(asset: comp, presetName: preset) else { continue }
            session.outputURL = out
            session.outputFileType = .mp4
            await session.export()
            if session.status == .completed && !flag.value {
                try? FileManager.default.removeItem(at: silent)
                try? FileManager.default.removeItem(at: clipURL)
                progress(1)
                return out
            }
        }
        return nil
    }
}

// MARK: - Modelo

@MainActor
final class ShareModel: ObservableObject {
    enum Format { case image, video }

    let track: Track
    let maxWords = 40

    @Published var lines: [ShareLine] = []
    @Published var start: Int?
    @Published var end: Int?
    @Published var onPreview = false
    @Published var format: Format = .video
    @Published var preview: UIImage?
    @Published var working = false
    @Published var progress = 0.0
    @Published var output: ShareFile?
    @Published var failed = false

    private var cover: UIImage?
    private var job: Task<Void, Never>?
    private var flag = CancelFlag()

    init(track: Track) { self.track = track }

    // Letra disponible para elegir.
    func setLines(from lyrics: LyricsStore) {
        var out: [ShareLine] = []
        if !lyrics.lines.isEmpty {
            let all = lyrics.lines
            for (i, l) in all.enumerated() where !l.text.trimmingCharacters(in: .whitespaces).isEmpty {
                let next = i + 1 < all.count ? all[i + 1].time : l.time + 4
                out.append(ShareLine(id: out.count, text: l.text, time: l.time, end: min(next, l.time + 8)))
            }
        } else if let p = lyrics.plain {
            for raw in p.components(separatedBy: .newlines) {
                let t = raw.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { out.append(ShareLine(id: out.count, text: t, time: nil, end: nil)) }
            }
        }
        if out != lines {
            lines = out
            start = nil
            end = nil
        }
    }

    func loadCover() async {
        if let img = await ArtworkCache.shared.image(for: track, size: 900) {
            cover = img
        } else {
            let c = UIColor(fallbackTint(for: track))
            cover = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { r in
                c.setFill()
                r.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            }
        }
    }

    // Selección de un rango de líneas.
    var selected: [ShareLine] {
        guard let s = start, let e = end, lines.indices.contains(s), lines.indices.contains(e), s <= e else { return [] }
        return Array(lines[s...e])
    }

    private func words(_ a: Int, _ b: Int) -> Int {
        guard a <= b, lines.indices.contains(a), lines.indices.contains(b) else { return 0 }
        return lines[a...b].reduce(0) { $0 + $1.text.split(separator: " ").count }
    }

    var wordCount: Int { start.flatMap { s in end.map { words(s, $0) } } ?? 0 }
    var canVideo: Bool { !selected.isEmpty && selected.allSatisfy { $0.time != nil } }

    func tap(_ i: Int) {
        guard let s = start, let e = end else { start = i; end = i; return }
        if i == s && i == e {
            start = nil; end = nil
        } else if i > e {
            if words(s, i) <= maxWords { end = i } else { start = i; end = i }
        } else if i < s {
            if words(i, e) <= maxWords { start = i } else { start = i; end = i }
        } else if i == e {
            end = i - 1
        } else if i == s {
            start = i + 1
        } else {
            end = i
        }
    }

    private func makeCard() -> ShareCard? {
        guard let cover else { return nil }
        let sel = selected
        guard !sel.isEmpty else { return nil }
        var starts: [Double] = [], ends: [Double] = []
        var dur = 0.0
        if canVideo {
            let t0 = sel[0].time ?? 0
            let endAbs = sel.last?.end ?? (t0 + 4)
            dur = min(30, max(3, endAbs - t0))
            if track.duration > 0 { dur = min(dur, max(3, track.duration - t0)) }
            for l in sel {
                starts.append((l.time ?? t0) - t0)
                ends.append(min(dur, (l.end ?? endAbs) - t0))
            }
        }
        return ShareCard(title: track.title, artist: track.artist.isEmpty ? "Artista desconocido" : track.artist,
                         cover: cover, lines: sel.map { $0.text }, starts: starts, ends: ends, duration: dur)
    }

    func goPreview() {
        guard let card = makeCard() else { return }
        if !canVideo { format = .image }
        preview = ShareRenderer.image(card, width: 540)
        onPreview = true
    }

    func export() {
        guard !working, let card = makeCard() else { return }
        working = true
        progress = 0
        failed = false
        flag = CancelFlag()
        let flag = self.flag
        let fmt = format
        let audio = track.url
        let startAt = selected.first?.time ?? 0
        job = Task {
            var url: URL?
            if fmt == .image || card.duration <= 0 {
                url = await Task.detached { ShareRenderer.makeImageFile(card) }.value
            } else {
                url = await ShareRenderer.makeVideo(card, audio: audio, startAt: startAt, flag: flag) { p in
                    Task { @MainActor [weak self] in self?.progress = p }
                }
            }
            working = false
            job = nil
            if flag.value { return }
            if let url {
                let named = Self.rename(url, title: card.title, artist: card.artist)
                output = ShareFile(url: named)
                await Self.saveToPhotos(named)
            } else { failed = true }
        }
    }

    /// Nombre del archivo = nombre de la canción (solo letras, números y signos simples).
    private static func rename(_ url: URL, title: String, artist: String) -> URL {
        let raw = artist.isEmpty ? title : "\(title) - \(artist)"
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " ._-"))
        var name = String(String.UnicodeScalarView(raw.unicodeScalars.filter { allowed.contains($0) }))
            .trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = "JYVEN" }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("share", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name).appendingPathExtension(url.pathExtension)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.copyItem(at: url, to: dest); return dest } catch { return url }
    }

    /// Guarda el video (o la imagen) directamente en la galería con el nombre de la canción.
    private static func saveToPhotos(_ url: URL) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return }
        let isVideo = url.pathExtension.lowercased() == "mp4"
        let ok: Bool = await withCheckedContinuation { cont in
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = url.lastPathComponent
                req.addResource(with: isVideo ? .video : .photo, fileURL: url, options: opts)
            }, completionHandler: { success, _ in cont.resume(returning: success) })
        }
        if ok { ToastCenter.show(isVideo ? "Video guardado en Fotos" : "Imagen guardada en Fotos") }
    }

    func cancel() {
        flag.value = true
        job?.cancel()
        job = nil
        working = false
    }

    var videoSeconds: Int {
        guard let c = makeCard() else { return 0 }
        return Int(c.duration.rounded())
    }
}

// MARK: - Pantallas

struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareLyricsSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var lyrics: LyricsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ShareModel

    init(track: Track) {
        _model = StateObject(wrappedValue: ShareModel(track: track))
    }

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            if model.onPreview {
                previewStep
            } else {
                pickStep
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .task { await model.loadCover() }
        .onAppear { model.setLines(from: lyrics) }
        .onChange(of: lyrics.lines) { _ in model.setLines(from: lyrics) }
        .onChange(of: lyrics.plain) { _ in model.setLines(from: lyrics) }
        .sheet(item: $model.output) { file in
            ActivityView(url: file.url)
        }
        .alert("No se pudo crear el archivo", isPresented: $model.failed) {
            Button("OK", role: .cancel) {}
        }
    }

    // Paso 1: elegir las líneas.
    private var pickStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Compartir")
                .font(.inter(34, .bold)).tracking(-1.2)
                .foregroundStyle(.white)
                .padding(.top, 26)

            HStack(spacing: 14) {
                ArtworkView(track: model.track, size: 52, radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    let n = model.selected.count
                    Text(n == 0 ? "Toca la letra para elegir" : (n == 1 ? "1 línea seleccionada" : "\(n) líneas seleccionadas"))
                        .font(.inter(18, .semibold)).foregroundStyle(.white)
                    Text("\(model.wordCount) de \(model.maxWords) palabras")
                        .font(.inter(14)).foregroundStyle(Palette.secondaryText)
                }
            }
            Capsule().fill(Color.white.opacity(0.12)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        Capsule().fill(themes.theme.accent)
                            .frame(width: g.size.width * CGFloat(min(1, Double(model.wordCount) / Double(model.maxWords))))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: model.wordCount)

            if model.lines.isEmpty {
                Spacer()
                Text(lyrics.loading ? "Cargando la letra…" : "Esta canción no tiene letra disponible para compartir.")
                    .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.lines) { line in
                            let on = isSelected(line.id)
                            Button { model.tap(line.id) } label: {
                                Text(line.text)
                                    .font(.inter(17, .semibold))
                                    .foregroundStyle(on ? Color.black : Color.white.opacity(0.9))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16).padding(.vertical, 14)
                                    .background(on ? themes.theme.accent : AnyShapeStyle(Color.white.opacity(0.07)),
                                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                        }
                    }
                    .padding(.bottom, 8)
                }
            }

            bigButton("Seleccionar", enabled: !model.selected.isEmpty) { model.goPreview() }
            Button("Cancelar") { dismiss() }
                .font(.inter(16, .semibold)).foregroundStyle(Palette.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
        }
        .padding(.horizontal, 22)
    }

    private func isSelected(_ i: Int) -> Bool {
        guard let s = model.start, let e = model.end else { return false }
        return i >= s && i <= e
    }

    // Paso 2: vista previa y formato.
    private var previewStep: some View {
        VStack(spacing: 14) {
            Text("Compartir")
                .font(.inter(30, .bold)).tracking(-1)
                .foregroundStyle(.white)
                .padding(.top, 26)

            if let img = model.preview {
                Image(uiImage: img)
                    .resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .frame(maxHeight: 400)
            }

            Text("Elige el formato antes de subir")
                .font(.inter(14, .medium)).foregroundStyle(Palette.secondaryText)

            HStack(spacing: 12) {
                formatCard("Imagen HD", "Tarjeta con los colores de la carátula y la letra.",
                           selected: model.format == .image) { model.format = .image }
                formatCard("Video con audio",
                           model.canVideo ? "Suena la canción y la letra se ilumina. Dura \(model.videoSeconds) s."
                                          : "Esta letra no tiene tiempos para el video.",
                           selected: model.format == .video, enabled: model.canVideo) { model.format = .video }
            }

            Spacer(minLength: 0)

            if model.working {
                VStack(spacing: 8) {
                    Text("Creando tu \(model.format == .video ? "video" : "imagen")… \(Int(model.progress * 100)) %")
                        .font(.inter(15, .semibold)).foregroundStyle(.white)
                    ProgressView(value: model.progress).tint(.white)
                }
                bigButton("Cancelar", enabled: true) { model.cancel() }
            } else {
                bigButton("Exportar y compartir", enabled: true) { model.export() }
                Button("Volver") { model.onPreview = false }
                    .font(.inter(16, .semibold)).foregroundStyle(Palette.secondaryText)
                    .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 22)
    }

    private func formatCard(_ title: String, _ text: String, selected: Bool, enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.inter(17, .bold)).foregroundStyle(.white)
                Text(text).font(.inter(13)).foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .padding(14)
            .background(Color.white.opacity(selected ? 0.14 : 0.06),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 2))
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(!enabled)
    }

    private func bigButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.inter(18, .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(Color.white.opacity(enabled ? 0.22 : 0.08), in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
    }
}
