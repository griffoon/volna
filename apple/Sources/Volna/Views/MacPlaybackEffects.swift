#if os(macOS)
import SwiftUI

struct MacPlaybackEffects: View {
    @Environment(PlayerEngine.self) private var player

    private enum Preset: String, CaseIterable {
        case normal = "Как есть"
        case nightcore = "Найткор"
        case slowed = "Slowed"
        case slowedReverb = "Slowed + reverb"
        case hall = "Зал"

        var settings: (speed: Double, reverb: Double) {
            switch self {
            case .normal: (1, 0)
            case .nightcore: (1.25, 0)
            case .slowed: (0.8, 0)
            case .slowedReverb: (0.8, 0.55)
            case .hall: (1, 0.45)
            }
        }
    }

    private var selectedPreset: Preset? {
        Preset.allCases.first {
            abs($0.settings.speed - player.playbackSpeed) < 0.005 &&
            abs($0.settings.reverb - player.playbackReverb) < 0.005
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Режим", selection: Binding(get: { selectedPreset }, set: { preset in
                guard let preset else { return }
                player.setPlaybackSpeed(preset.settings.speed)
                player.setPlaybackReverb(preset.settings.reverb)
            })) {
                if selectedPreset == nil { Text("Свой").tag(nil as Preset?) }
                ForEach(Preset.allCases, id: \.self) { preset in
                    Text(preset.rawValue).tag(Optional(preset))
                }
            }

            slider("Скорость", value: Binding(get: { player.playbackSpeed }, set: player.setPlaybackSpeed),
                   range: 0.5...2, display: String(format: "×%.2f", player.playbackSpeed))
            slider("Реверберация", value: Binding(get: { player.playbackReverb }, set: player.setPlaybackReverb),
                   range: 0...1, display: "\(Int((player.playbackReverb * 100).rounded()))%")
        }
        .font(.system(size: 12))
        .tint(Brand.acid)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, display: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(display).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.01) { Text(title) }
                .labelsHidden()
        }
    }
}
#endif
