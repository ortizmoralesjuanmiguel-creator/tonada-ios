import SwiftUI
import Network

/// Dice si hay internet. Las descargas esperan solas a que vuelva.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    @Published private(set) var online = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in self?.online = ok }
        }
        monitor.start(queue: DispatchQueue(label: "jyven.network"))
    }
}

/// Aviso arriba cuando no hay conexión.
struct OfflineBanner: View {
    @ObservedObject private var net = NetworkMonitor.shared
    @State private var wasOffline = false

    var body: some View {
        Group {
            if !net.online {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                    Text("Sin conexión · tu música sigue disponible")
                }
                .font(.inter(14, .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 34)
                .background(Color.black.opacity(0.75), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: net.online)
        .onChange(of: net.online) { online in
            if !online {
                wasOffline = true
            } else if wasOffline {
                wasOffline = false
                ToastCenter.show("Conexión restablecida")
            }
        }
    }
}
