import SwiftUI

/// Aviso que baja desde arriba unos segundos ("Se añadió … a la biblioteca").
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()
    @Published private(set) var text: String? = nil
    private var token = 0

    nonisolated static func show(_ text: String) {
        Task { @MainActor in shared.present(text) }
    }

    func present(_ message: String) {
        token += 1
        let mine = token
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { text = message }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard mine == token else { return }
            withAnimation(.easeIn(duration: 0.25)) { text = nil }
        }
    }
}

struct ToastHost: View {
    @ObservedObject private var center = ToastCenter.shared

    var body: some View {
        VStack {
            if let text = center.text {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.green)
                    Text(text)
                        .font(.inter(15, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }
}
