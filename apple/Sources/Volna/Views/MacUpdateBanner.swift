#if os(macOS)
import SwiftUI

struct MacUpdateBanner: View {
    let updater: MacUpdater

    var body: some View {
        if let release = updater.offer, updater.showBanner {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Label("Доступна Волна \(release.version)", systemImage: "arrow.down.circle")
                        .font(.headline)
                    Spacer(minLength: 6)
                    if updater.downloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Скачать обновление") { Task { await updater.downloadInstaller() } }
                            .buttonStyle(.borderedProminent)
                        Button("Позже") { updater.dismissOffer() }
                            .buttonStyle(.bordered)
                    }
                }
                if let message = updater.message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.12)))
            .padding(.horizontal, 14)
            .padding(.top, 40)
        }
    }
}
#endif
