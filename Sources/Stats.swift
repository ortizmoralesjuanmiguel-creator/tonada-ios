import SwiftUI

// MARK: - Tiempo de escucha

struct StatEntry: Codable {
    var title: String
    var artist: String
    var seconds: Double
}

@MainActor
final class ListenStats: ObservableObject {
    /// Cambia cada pocos segundos para que las pantallas se refresquen sin hacerlo en cada tic.
    @Published private(set) var revision = 0
    private(set) var total: Double = 0
    /// Tiempo escuchado en el mes actual. Al cambiar de mes vuelve a 0.
    private(set) var monthTotal: Double = 0
    private var monthKey = ListenStats.currentMonthKey()
    private(set) var entries: [String: StatEntry] = [:]
    private var unsaved: Double = 0

    private struct Saved: Codable {
        var total: Double
        var entries: [String: StatEntry]
        var monthKey: String?
        var monthTotal: Double?
    }

    static func currentMonthKey() -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// Si ya cambió el mes, el contador mensual empieza otra vez en 0.
    func rollMonthIfNeeded() {
        let now = Self.currentMonthKey()
        if monthKey != now {
            monthKey = now
            monthTotal = 0
            revision += 1
        }
    }

    private static let file = Storage.docs.appendingPathComponent("stats.json")

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            total = saved.total
            entries = saved.entries
            if saved.monthKey == monthKey { monthTotal = saved.monthTotal ?? 0 }
        }
    }

    /// Segundos que has escuchado una canción (para ordenar por más escuchadas).
    func seconds(for id: UUID) -> Double { entries[id.uuidString]?.seconds ?? 0 }

    func add(_ seconds: Double, track: Track) {
        rollMonthIfNeeded()
        total += seconds
        monthTotal += seconds
        Streak.shared.add(seconds)
        let key = track.id.uuidString
        var e = entries[key] ?? StatEntry(title: track.title, artist: track.artist, seconds: 0)
        e.seconds += seconds
        entries[key] = e
        unsaved += seconds
        if unsaved >= 15 { save() }
    }

    func save() {
        Streak.shared.save()
        unsaved = 0
        revision += 1
        if let data = try? JSONEncoder().encode(Saved(total: total, entries: entries, monthKey: monthKey, monthTotal: monthTotal)) {
            try? data.write(to: Self.file, options: .atomic)
        }
    }

    var topSongs: [StatEntry] {
        entries.values.sorted { $0.seconds > $1.seconds }.prefix(10).map { $0 }
    }

    var topArtists: [(name: String, seconds: Double)] {
        var sums: [String: Double] = [:]
        for e in entries.values {
            let name = splitArtists(e.artist).first ?? "Artista desconocido"
            sums[name, default: 0] += e.seconds
        }
        return sums.sorted { $0.value > $1.value }.prefix(10).map { (name: $0.key, seconds: $0.value) }
    }
}

func formatListen(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m >= 60 { return "\(m / 60) h \(m % 60) min" }
    return "\(m) min"
}

/// Número que se cuenta hacia arriba mientras se anima.
struct CountingTime: View, Animatable {
    var minutes: Double
    var animatableData: Double {
        get { minutes }
        set { minutes = newValue }
    }

    var body: some View {
        let total = Int(minutes)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(total / 60)")
                .font(.inter(58, .bold)).tracking(-2).lineLimit(1).minimumScaleFactor(0.5)
            Text("h")
                .font(.inter(22, .bold))
            Rectangle().fill(Color.white.opacity(0.25))
                .frame(width: 1.5, height: 42)
                .padding(.horizontal, 10)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
            Text("\(total % 60)")
                .font(.inter(58, .bold)).tracking(-2).lineLimit(1).minimumScaleFactor(0.5)
            Text("m")
                .font(.inter(22, .bold))
        }
        .foregroundStyle(.white)
        .monospacedDigit()
    }
}

struct StatsScreen: View {
    @EnvironmentObject var stats: ListenStats

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SettingsCard {
                        Text("Este mes")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                        Text(formatListen(stats.monthTotal))
                            .font(.inter(40, .bold)).tracking(-1.5)
                            .foregroundStyle(.white)
                        Text("Desde siempre")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                            .padding(.top, 10)
                        Text(formatListen(stats.total))
                            .font(.inter(40, .bold)).tracking(-1.5)
                            .foregroundStyle(.white)
                    }

                    if stats.entries.isEmpty {
                        Text("Aún no hay datos. Escucha música y aquí verás tus canciones y artistas más escuchados.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                            .lineSpacing(4)
                    } else {
                        SectionTitle(text: "Canciones más escuchadas")
                        VStack(spacing: 0) {
                            ForEach(Array(stats.topSongs.enumerated()), id: \.offset) { i, e in
                                statRow(rank: i + 1, title: e.title, subtitle: e.artist, seconds: e.seconds)
                            }
                        }
                        SectionTitle(text: "Artistas más escuchados")
                        VStack(spacing: 0) {
                            ForEach(Array(stats.topArtists.enumerated()), id: \.offset) { i, a in
                                statRow(rank: i + 1, title: a.name, subtitle: "", seconds: a.seconds)
                            }
                        }
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
        }
        .navigationTitle("Estadísticas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private func statRow(rank: Int, title: String, subtitle: String, seconds: Double) -> some View {
        HStack(spacing: 14) {
            Text("\(rank)")
                .font(.inter(17, .bold))
                .foregroundStyle(Palette.secondaryText)
                .frame(width: 26, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.inter(18, .semibold)).tracking(-0.4)
                    .foregroundStyle(.white).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.inter(15, .medium))
                        .foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(formatListen(seconds))
                .font(.inter(15, .medium))
                .foregroundStyle(Palette.secondaryText)
        }
        .padding(.vertical, 10)
    }
}
