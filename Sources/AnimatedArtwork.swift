import Foundation
import AVFoundation
import UIKit

/// Crea un vídeo corto en bucle a partir de la carátula (la imagen queda quieta, sin movimiento).
/// iOS lo usa para mostrar la carátula a pantalla completa en la pantalla de bloqueo.
final class AnimatedArtMaker: @unchecked Sendable {
    static let shared = AnimatedArtMaker()

    private static let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AnimatedArt", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    /// Borra los vídeos guardados de una canción (cuando cambia su carátula).
    static func purge(_ id: UUID) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for f in files where f.hasPrefix(id.uuidString) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
    }

    static func size(tall: Bool) -> (w: Int, h: Int) { tall ? (720, 960) : (720, 720) }

    // Vídeo sin movimiento: todos los fotogramas son iguales (iOS exige un vídeo, pero no se mueve nada).
    private static let loopSeconds = 2.0
    private static let fps = 12

    /// Primer fotograma del vídeo (se usa mientras el vídeo carga).
    func previewImage(cover: UIImage, tall: Bool) -> UIImage? {
        guard let cg = cover.cgImage else { return nil }
        let (w, h) = Self.size(tall: tall)
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        Self.draw(cg, t: 0, tall: tall, into: ctx, w: w, h: h)
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out)
    }

    /// Devuelve la ruta del vídeo (lo crea la primera vez y lo guarda para después).
    func video(for track: Track, cover: UIImage, tall: Bool) async -> URL? {
        let name = "\(track.id.uuidString)-\(tall ? "3x4s" : "1x1s").mp4"
        let url = Self.dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let cg = cover.cgImage else { return nil }
        let (w, h) = Self.size(tall: tall)
        return await Task.detached(priority: .utility) {
            Self.write(cg, to: url, w: w, h: h, tall: tall)
        }.value
    }

    // MARK: - Dibujo

    private static func draw(_ cg: CGImage, t: Double, tall: Bool, into ctx: CGContext, w: Int, h: Int) {
        let W = CGFloat(w), H = CGFloat(h)
        let cw = CGFloat(cg.width), ch = CGFloat(cg.height)
        let phase = 0.0                  // sin movimiento de lado a lado
        let zoom = 1.0                   // sin zoom
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.interpolationQuality = .high

        if !tall {
            let fill = max(W / cw, H / ch) * CGFloat(zoom)
            let dw = cw * fill, dh = ch * fill
            let ox = dw - W, oy = dh - H
            let x = -ox / 2 + (ox / 2) * 0.8 * CGFloat(sin(phase))
            let y = -oy / 2
            ctx.draw(cg, in: CGRect(x: x, y: y, width: dw, height: dh))
            return
        }

        // Vertical: la carátula ocupa el centro, bien nítida, y arriba y abajo se continúa con su
        // reflejo. Así la zona que iOS difumina en los bordes cae sobre el reflejo y no sobre la imagen.
        let fill = max(W / cw, H * 0.82 / ch) * CGFloat(zoom)
        let dw = cw * fill, dh = ch * fill
        let ox = max(0, dw - W)
        let x = -ox / 2 + (ox / 2) * 0.8 * CGFloat(sin(phase))
        let y = (H - dh) / 2
        let rect = CGRect(x: x, y: y, width: dw, height: dh)

        ctx.draw(cg, in: rect)

        // Reflejo superior (en coordenadas de CoreGraphics el borde de arriba es y + alto).
        ctx.saveGState()
        ctx.translateBy(x: 0, y: 2 * (rect.minY + rect.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cg, in: rect)
        ctx.restoreGState()

        // Reflejo inferior.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: 2 * rect.minY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cg, in: rect)
        ctx.restoreGState()
    }

    // MARK: - Vídeo

    private static func write(_ cg: CGImage, to url: URL, w: Int, h: Int, tall: Bool) -> URL? {
        let tmp = url.deletingLastPathComponent()
            .appendingPathComponent("part-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: tmp)
        guard let writer = try? AVAssetWriter(outputURL: tmp, fileType: .mp4) else { return nil }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h
            ]
        )
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let total = Int(loopSeconds) * fps
        for i in 0..<total {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            guard let pool = adaptor.pixelBufferPool else { return nil }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard let buffer = pixelBuffer else { return nil }

            CVPixelBufferLockBaseAddress(buffer, [])
            guard let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else {
                CVPixelBufferUnlockBaseAddress(buffer, [])
                return nil
            }
            draw(cg, t: Double(i) / Double(fps), tall: tall, into: ctx, w: w, h: h)
            CVPixelBufferUnlockBaseAddress(buffer, [])

            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: Int32(fps)))
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { return nil }

        try? FileManager.default.removeItem(at: url)
        do { try FileManager.default.moveItem(at: tmp, to: url) } catch { return nil }
        return url
    }
}

#if compiler(>=6.2)
import MediaPlayer

/// Datos de carátula animada para el centro de control y la pantalla de bloqueo (iOS 26 o más nuevo).
/// Se define fuera de cualquier clase para que iOS pueda llamar a los bloques desde otro hilo.
@available(iOS 26.0, *)
func makeAnimatedInfo(for track: Track, cover: UIImage) -> [String: Any] {
    var info: [String: Any] = [:]
    let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys

    if keys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork),
       let preview = AnimatedArtMaker.shared.previewImage(cover: cover, tall: true) {
        info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = MPMediaItemAnimatedArtwork(
            artworkID: "\(track.id.uuidString)-3x4s",
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in
                await AnimatedArtMaker.shared.video(for: track, cover: cover, tall: true)
            }
        )
    }
    if keys.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork),
       let preview = AnimatedArtMaker.shared.previewImage(cover: cover, tall: false) {
        info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = MPMediaItemAnimatedArtwork(
            artworkID: "\(track.id.uuidString)-1x1s",
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in
                await AnimatedArtMaker.shared.video(for: track, cover: cover, tall: false)
            }
        )
    }
    return info
}
#endif
