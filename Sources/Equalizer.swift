import SwiftUI
import AVFoundation
import MediaToolbox

// MARK: - Ajustes compartidos con el procesador de audio

/// Valores del ecualizador que lee el hilo de audio (protegidos con un candado).
final class EQSettings: @unchecked Sendable {
    static let shared = EQSettings()
    static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    private let lock = NSLock()
    private var _version = 0
    private var _enabled = false
    private var _gains = [Float](repeating: 0, count: 10)

    func set(enabled: Bool, gains: [Float]) {
        lock.lock()
        _enabled = enabled
        _gains = gains
        _version += 1
        lock.unlock()
    }

    var version: Int {
        lock.lock(); defer { lock.unlock() }
        return _version
    }

    func snapshot() -> (version: Int, enabled: Bool, gains: [Float]) {
        lock.lock(); defer { lock.unlock() }
        return (_version, _enabled, _gains)
    }
}

// MARK: - Procesador de audio (10 bandas)

/// Filtros "peaking" en cascada, uno por banda. Se usa dentro del procesador de audio de AVPlayer.
final class EQProcessor {
    var sampleRate: Double = 44100
    var interleaved = false
    var isFloat = true
    /// Ganancia para igualar el volumen entre canciones (1 = sin cambio).
    var gain: Double = 1

    private var version = -1
    private var enabled = false
    private var preamp: Double = 1
    private let coef = UnsafeMutablePointer<Double>.allocate(capacity: 50)   // b0 b1 b2 a1 a2 por banda
    private let state = UnsafeMutablePointer<Double>.allocate(capacity: 8 * 20)
    private let active = UnsafeMutablePointer<Bool>.allocate(capacity: 10)

    init() {
        coef.initialize(repeating: 0, count: 50)
        state.initialize(repeating: 0, count: 160)
        active.initialize(repeating: false, count: 10)
    }

    deinit {
        coef.deallocate()
        state.deallocate()
        active.deallocate()
    }

    func reset() {
        state.update(repeating: 0, count: 160)
        version = -1
    }

    private func refresh() {
        let current = EQSettings.shared.version
        guard current != version else { return }
        let snap = EQSettings.shared.snapshot()
        version = snap.version
        var maxBoost: Float = 0
        var any = false
        for i in 0..<10 {
            let g = Double(snap.gains[i])
            let f = EQSettings.frequencies[i]
            let on = snap.enabled && abs(g) > 0.05 && f < sampleRate * 0.45
            active[i] = on
            guard on else { continue }
            any = true
            maxBoost = max(maxBoost, snap.gains[i])
            // Filtro de campana (fórmulas de Robert Bristow-Johnson), Q = 1.2
            let a = pow(10, g / 40)
            let w0 = 2 * Double.pi * f / sampleRate
            let alpha = sin(w0) / (2 * 1.2)
            let cosw = cos(w0)
            let a0 = 1 + alpha / a
            let c = coef + i * 5
            c[0] = (1 + alpha * a) / a0
            c[1] = (-2 * cosw) / a0
            c[2] = (1 - alpha * a) / a0
            c[3] = (-2 * cosw) / a0
            c[4] = (1 - alpha / a) / a0
        }
        enabled = any
        // Se baja un poco el volumen general cuando se suben frecuencias, para evitar distorsión.
        preamp = any ? pow(10, Double(-maxBoost) * 0.7 / 20) : 1
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        refresh()
        let g = Loudness.isOn ? gain : 1.0
        guard enabled || g != 1.0, isFloat, frames > 0 else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        if interleaved {
            guard let b = buffers.first, let data = b.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = Int(b.mNumberChannels)
            for c in 0..<min(channels, 8) {
                run(data + c, stride: channels, frames: frames, channel: c, gain: g)
            }
        } else {
            for (c, b) in buffers.enumerated() where c < 8 {
                guard let data = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                run(data, stride: 1, frames: frames, channel: c, gain: g)
            }
        }
    }

    private func run(_ p: UnsafeMutablePointer<Float>, stride: Int, frames: Int, channel: Int, gain: Double) {
        let base = state + channel * 20
        for n in 0..<frames {
            var x = Double(p[n * stride])
            for b in 0..<10 where active[b] {
                let c = coef + b * 5
                let z = base + b * 2
                let y = c[0] * x + z[0]
                z[0] = c[1] * x - c[3] * y + z[1]
                z[1] = c[2] * x - c[4] * y
                x = y
            }
            x *= preamp * gain
            p[n * stride] = Float(max(-1, min(1, x)))
        }
    }
}

/// Crea el "tap" de audio. Está fuera de cualquier clase para que los bloques no dependan del hilo principal.
func makeEQTap(_ processor: EQProcessor) -> MTAudioProcessingTap? {
    var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(processor).toOpaque()),
        init: { _, clientInfo, storageOut in
            storageOut.pointee = clientInfo
        },
        finalize: { tap in
            Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
        },
        prepare: { tap, _, description in
            let proc = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            let d = description.pointee
            proc.sampleRate = d.mSampleRate > 0 ? d.mSampleRate : 44100
            proc.interleaved = (d.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
            proc.isFloat = (d.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && d.mBitsPerChannel == 32
            proc.reset()
        },
        unprepare: { _ in },
        process: { tap, frames, _, list, framesOut, flagsOut in
            let status = MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, nil, framesOut)
            guard status == noErr else { return }
            let proc = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            proc.process(list, frames: framesOut.pointee)
        }
    )
    var tapRef: MTAudioProcessingTap?
    let status = MTAudioProcessingTapCreate(
        kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapRef)
    guard status == noErr, let tapRef else {
        Unmanaged.passUnretained(processor).release()
        return nil
    }
    return tapRef
}

enum EQTap {
    /// Conecta el ecualizador a una canción que se va a reproducir.
    @MainActor
    static func attach(to item: AVPlayerItem) {
        Task {
            let proc = EQProcessor()
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
                  let tap = makeEQTap(proc) else { return }
            if let url = (item.asset as? AVURLAsset)?.url, url.isFileURL {
                Task { proc.gain = await Loudness.gain(for: url) }
            }
            let params = AVMutableAudioMixInputParameters(track: track)
            params.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [params]
            item.audioMix = mix
        }
    }
}

// MARK: - Presets y estado

struct EQPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: String
    let gains: [Float]

    static let all: [EQPreset] = [
        EQPreset(id: "flat", name: "Plano", icon: "equal", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPreset(id: "bass", name: "Más graves", icon: "speaker.wave.3.fill", gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        EQPreset(id: "bassx", name: "Graves fuertes", icon: "waveform.path", gains: [9, 8, 6, 3, 1, 0, 0, 0, 0, 0]),
        EQPreset(id: "voice", name: "Voz clara", icon: "mic.fill", gains: [-3, -2, -1, 0, 2, 4, 4, 3, 1, 0]),
        EQPreset(id: "treble", name: "Más agudos", icon: "sparkles", gains: [-1, -1, 0, 0, 0, 1, 3, 5, 6, 6]),
        EQPreset(id: "reggaeton", name: "Reggaetón", icon: "flame.fill", gains: [6, 5, 3, 1, -1, -1, 1, 0, 2, 3]),
        EQPreset(id: "pop", name: "Pop", icon: "star.fill", gains: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        EQPreset(id: "rock", name: "Rock", icon: "guitars.fill", gains: [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        EQPreset(id: "electronic", name: "Electrónica", icon: "bolt.fill", gains: [5, 4, 1, 0, -2, 2, 1, 2, 5, 5]),
        EQPreset(id: "vshape", name: "Graves y agudos", icon: "chart.line.uptrend.xyaxis", gains: [6, 4, 2, 0, -2, -2, 0, 2, 4, 6]),
        EQPreset(id: "classical", name: "Clásica", icon: "pianokeys", gains: [0, 0, 0, 0, 0, 0, -2, -2, -2, -4]),
        EQPreset(id: "jazz", name: "Jazz", icon: "music.note", gains: [4, 3, 1, 2, -2, -2, 0, 1, 3, 4]),
        EQPreset(id: "acoustic", name: "Acústico", icon: "music.quarternote.3", gains: [3, 3, 2, 1, 1, 0, 1, 2, 3, 3]),
        EQPreset(id: "night", name: "Noche", icon: "moon.fill", gains: [2, 1, 0, 0, 0, 0, -1, -2, -3, -4])
    ]
}

@MainActor
final class EQStore: ObservableObject {
    @Published var enabled: Bool {
        didSet { persist() }
    }
    @Published private(set) var gains: [Float]
    @Published private(set) var presetID: String

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "eqEnabled") as? Bool ?? true
        let saved = (d.array(forKey: "eqGains") as? [Double])?.map { Float($0) }
        gains = (saved?.count == 10 ? saved : nil) ?? [Float](repeating: 0, count: 10)
        presetID = d.string(forKey: "eqPreset") ?? "flat"
        EQSettings.shared.set(enabled: enabled, gains: gains)
    }

    var presetName: String {
        EQPreset.all.first { $0.id == presetID }?.name ?? "Personalizado"
    }

    var isFlat: Bool { gains.allSatisfy { abs($0) < 0.05 } }

    func apply(_ preset: EQPreset) {
        gains = preset.gains
        presetID = preset.id
        persist()
    }

    func setGain(_ band: Int, _ value: Float) {
        guard gains.indices.contains(band) else { return }
        let v = max(-12, min(12, (value * 2).rounded() / 2))
        guard v != gains[band] else { return }
        gains[band] = v
        presetID = EQPreset.all.first { $0.gains == gains }?.id ?? "custom"
        persist()
    }

    func reset() {
        apply(EQPreset.all[0])
    }

    private func persist() {
        let d = UserDefaults.standard
        d.set(enabled, forKey: "eqEnabled")
        d.set(gains.map { Double($0) }, forKey: "eqGains")
        d.set(presetID, forKey: "eqPreset")
        EQSettings.shared.set(enabled: enabled, gains: gains)
    }
}

// MARK: - Pantalla

struct EqualizerView: View {
    @EnvironmentObject var eq: EQStore
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Ecualizador")
                        .font(.inter(30, .bold)).tracking(-1)
                        .foregroundStyle(.white)
                    Spacer()
                    Toggle("", isOn: $eq.enabled)
                        .labelsHidden()
                        .toggleStyle(JSwitchStyle())
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                presets

                EQGraph()
                    .frame(height: 320)
                    .opacity(eq.enabled ? 1 : 0.35)
                    .allowsHitTesting(eq.enabled)

                Text(eq.enabled
                     ? "Arrastra los puntos para subir o bajar cada frecuencia. Los graves están a la izquierda y los agudos a la derecha."
                     : "El ecualizador está apagado. Actívalo con el interruptor de arriba.")
                    .font(.inter(14)).foregroundStyle(Palette.secondaryText)
                    .lineSpacing(3)

                Spacer(minLength: 0)

                Button { withAnimation(.easeOut(duration: 0.25)) { eq.reset() } } label: {
                    Text("Restablecer")
                        .font(.inter(18, .bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Color.white.opacity(eq.isFlat ? 0.08 : 0.2), in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .disabled(eq.isFlat)
                .padding(.bottom, 10)
            }
            .padding(.horizontal, 22)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(EQPreset.all) { p in
                    let on = eq.presetID == p.id
                    Button {
                        withAnimation(.easeOut(duration: 0.25)) { eq.apply(p) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: p.icon).font(.system(size: 14, weight: .semibold))
                            Text(p.name).font(.inter(16, .semibold))
                        }
                        .foregroundStyle(on ? Color.black : Color.white)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(on ? themes.theme.accent : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                }
                if eq.presetID == "custom" {
                    Text("Personalizado")
                        .font(.inter(16, .semibold)).foregroundStyle(Color.black)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(themes.theme.accent, in: Capsule())
                }
            }
        }
    }
}

/// Gráfico de 10 bandas: se arrastra con el dedo para subir o bajar cada frecuencia.
struct EQGraph: View {
    @EnvironmentObject var eq: EQStore
    @EnvironmentObject var themes: ThemeStore
    @State private var active: Int?

    private let labels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        GeometryReader { geo in
            graph(size: geo.size)
        }
    }

    private func curve(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard pts.count > 1 else { return path }
        path.move(to: pts[0])
        for i in 0..<(pts.count - 1) {
            let p0 = i > 0 ? pts[i - 1] : pts[i]
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let p3 = i + 2 < pts.count ? pts[i + 2] : p2
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    private func graph(size: CGSize) -> some View {
        let left: CGFloat = 38, right: CGFloat = 8, top: CGFloat = 30, bottom: CGFloat = 28
        let plotW = size.width - left - right
        let plotH = size.height - top - bottom
        let step = plotW / 10

        func xFor(_ i: Int) -> CGFloat { left + step * (CGFloat(i) + 0.5) }
        func yFor(_ g: Float) -> CGFloat { top + CGFloat((12 - g) / 24) * plotH }
        func gainFor(_ y: CGFloat) -> Float { Float(12 - (y - top) / plotH * 24) }
        func nearest(_ x: CGFloat) -> Int {
            max(0, min(9, Int(((x - left) / step).rounded(.down))))
        }

        let handles = (0..<10).map { CGPoint(x: xFor($0), y: yFor(eq.gains[$0])) }
        var line = [CGPoint(x: left, y: handles[0].y)]
        line.append(contentsOf: handles)
        line.append(CGPoint(x: left + plotW, y: handles[9].y))
        let stroke = curve(line)
        var fill = stroke
        fill.addLine(to: CGPoint(x: left + plotW, y: top + plotH))
        fill.addLine(to: CGPoint(x: left, y: top + plotH))
        fill.closeSubpath()
        let tint = themes.theme.bright

        return ZStack(alignment: .topLeading) {
            // Cuadrícula y escala en dB.
            ForEach([12, 6, 0, -6, -12], id: \.self) { db in
                let yy = yFor(Float(db))
                Path { p in
                    p.move(to: CGPoint(x: left, y: yy))
                    p.addLine(to: CGPoint(x: left + plotW, y: yy))
                }
                .stroke(Color.white.opacity(db == 0 ? 0.35 : 0.12),
                        style: StrokeStyle(lineWidth: 1, dash: db == 0 ? [] : [3, 4]))
                Text(db > 0 ? "+\(db)" : "\(db)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.secondaryText)
                    .position(x: left - 18, y: yy)
            }
            // Líneas verticales y nombres de las bandas.
            ForEach(0..<10, id: \.self) { i in
                Path { p in
                    p.move(to: CGPoint(x: xFor(i), y: top))
                    p.addLine(to: CGPoint(x: xFor(i), y: top + plotH))
                }
                .stroke(Color.white.opacity(active == i ? 0.25 : 0.07), lineWidth: 1)
                Text(labels[i])
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active == i ? Color.white : Palette.secondaryText)
                    .position(x: xFor(i), y: top + plotH + 16)
            }

            fill.fill(LinearGradient(colors: [tint.opacity(0.4), tint.opacity(0.02)],
                                     startPoint: .top, endPoint: .bottom))
            stroke.stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

            // Puntos que se arrastran.
            ForEach(0..<10, id: \.self) { i in
                Circle()
                    .fill(active == i ? tint : Color.white)
                    .frame(width: active == i ? 26 : 20, height: active == i ? 26 : 20)
                    .overlay(Circle().stroke(tint, lineWidth: 3))
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    .position(handles[i])
            }

            if let a = active {
                let g = eq.gains[a]
                Text(String(format: "%+.1f dB", g))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(tint, in: Capsule())
                    .position(x: min(max(handles[a].x, left + 34), left + plotW - 34),
                              y: max(12, handles[a].y - 30))
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if active == nil { active = nearest(v.startLocation.x) }
                    if let a = active { eq.setGain(a, gainFor(v.location.y)) }
                }
                .onEnded { _ in active = nil }
        )
        .animation(.easeOut(duration: 0.12), value: eq.gains)
    }
}
