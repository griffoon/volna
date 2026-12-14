import SwiftUI

struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(Preferences.Key.quality) private var quality = Preferences.Quality.high
    @AppStorage(Preferences.Key.crossfade) private var crossfade = 0.0
    #if os(macOS)
    @AppStorage(FckCensor.preferenceKey) private var fckCensorEnabled = false
    @State private var showsWhatsNew = false
    #endif
    @AppStorage(Theme.coverAccentKey) private var coverAccent = true
    @AppStorage(HapticBass.storageKey) private var hapticBass = false
    @AppStorage(HapticBass.offsetKey) private var hapticOffset = 0.0
    @AppStorage(KickBounce.storageKey) private var coverBounce = true
    @AppStorage(VisualizerEffect.storageKey) private var effectRaw = VisualizerEffect.smoke.rawValue
    @AppStorage("tunnelASCII") private var terminalMode = true
    @Environment(PlayerEngine.self) private var player

    @State private var updateStatus: UpdateStatus = .idle
    @State private var macTab: MacSettingsTab = .sound

    private enum MacSettingsTab: String, CaseIterable, Identifiable {
        case sound = "Звук"
        case equalizer = "Эквалайзер"
        case visualizer = "Визуализатор"
        case about = "О Волне"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .sound: "speaker.wave.2"
            case .equalizer: "slider.horizontal.3"
            case .visualizer: "sparkles"
            case .about: "info.circle"
            }
        }
    }

    private static let repoURL = URL(string: "https://github.com/griffoon/volna")!
    private static let releasesAPI = URL(string: "https://api.github.com/repos/griffoon/volna/releases/latest")!

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.14.1"
    }

    private enum UpdateStatus {
        case idle
        case checking
        case upToDate(String)
        case available(version: String, url: URL)
        case failed(String)
    }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    private var macBody: some View {
        HStack(spacing: 0) {
            // Left settings sidebar (macOS System Settings style)
            VStack(alignment: .leading, spacing: 6) {
                Text("Настройки")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.top, 18)
                    .padding(.bottom, 8)

                ForEach(MacSettingsTab.allCases) { tab in
                    let selected = macTab == tab
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { macTab = tab }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(selected ? Brand.acid : .white.opacity(0.55))
                                .frame(width: 18)
                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : .white.opacity(0.8))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(selected ? Brand.acid.opacity(0.15) : .clear, in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                // Compact account footer in settings sidebar
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.displayName ?? "Яндекс Аккаунт")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack {
                        Text(session.hasPlus ? "Плюс активен" : "Без Плюса")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(session.hasPlus ? Brand.acid : .white.opacity(0.45))
                        Spacer()
                        Button("Выйти") {
                            router.destination = nil
                            dismiss()
                            session.logout()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45))
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(.white.opacity(0.04), in: .rect(cornerRadius: 10))
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 10)
            .frame(width: 196)
            .background(Color(white: 0.06))

            Divider().overlay(.white.opacity(0.08))

            // Right settings content pane with round X close button
            VStack(spacing: 0) {
                HStack {
                    Text(macTab.rawValue)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.1), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                    .help("Закрыть (Esc)")
                }
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 10)

                Group {
                    switch macTab {
                    case .sound: macSoundTab
                    case .equalizer: EqualizerView()
                    case .visualizer: macVisualizerTab
                    case .about: macAboutTab
                    }
                }
                .id(macTab)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(white: 0.085))
        }
        .preferredColorScheme(.dark)
    }

    private var macSoundTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsCard(title: "Воспроизведение") {
                    VStack(spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Качество потока")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("Для Lossless (FLAC) нужна подписка Плюс")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                            Spacer()
                            Picker("", selection: $quality) {
                                ForEach(Preferences.Quality.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        Divider().overlay(.white.opacity(0.08))

                        Toggle("Версии без цензуры (FckCensor)", isOn: $fckCensorEnabled)
                            .onChange(of: fckCensorEnabled) { _, _ in player.refreshReplacementPreference() }

                        Divider().overlay(.white.opacity(0.08))

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Кроссфейд")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(crossfade == 0 ? "Выкл (бесшовно)" : "\(Int(crossfade)) с")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(crossfade == 0 ? .white.opacity(0.5) : Brand.acid)
                                    .monospacedDigit()
                            }
                            Slider(value: $crossfade, in: 0...12, step: 1)
                                .tint(Brand.acid)
                        }
                    }
                }

                settingsCard(title: "Звуковые эффекты") {
                    MacPlaybackEffects()
                }
                settingsCard(title: "Внешний вид") {
                    VStack(spacing: 12) {
                        Toggle("Акцент из обложки трека", isOn: $coverAccent)
                            .toggleStyle(.switch)
                            .tint(Brand.acid)
                            .font(.system(size: 13, weight: .medium))
                            .onChange(of: coverAccent) {
                                Task { await Theme.shared.update(coverURI: player.current?.cover) }
                            }

                        Divider().overlay(.white.opacity(0.08))

                        Toggle("Пульсация обложки в такт", isOn: $coverBounce)
                            .toggleStyle(.switch)
                            .tint(Brand.acid)
                            .font(.system(size: 13, weight: .medium))
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private var macVisualizerTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(VisualizerEffect.allCases) { effect in
                        let selected = effectRaw == effect.rawValue
                        Button {
                            withAnimation(.snappy(duration: 0.18)) { effectRaw = effect.rawValue }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(effect.title)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(selected ? Brand.acid : .white)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Brand.acid)
                                    }
                                }
                                Text(effect.summary)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.5))
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? Brand.acid.opacity(0.12) : .white.opacity(0.04), in: .rect(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(selected ? Brand.acid.opacity(0.65) : .white.opacity(0.08), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if VisualizerEffect(rawValue: effectRaw) == .relief {
                    settingsCard(title: "Режим рельефа") {
                        Toggle("Терминальный режим (0 и 1)", isOn: $terminalMode)
                            .toggleStyle(.switch)
                            .tint(Brand.acid)
                            .font(.system(size: 13, weight: .medium))
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private var macAboutTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsCard(title: "Волна") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Волна v\(appVersion)")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Автор: griffoon, лицензия MIT")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            Spacer()

                            switch updateStatus {
                            case .idle, .upToDate, .failed:
                                Button {
                                    Task { await checkUpdates() }
                                } label: {
                                    Label("Проверить обновления", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .frame(height: 34)
                                        .background(.white.opacity(0.08), in: .capsule)
                                }
                                .buttonStyle(.plain)
                            case .checking:
                                ProgressView().controlSize(.small)
                            case .available(let version, let url):
                                Button {
                                    openURL(url)
                                } label: {
                                    Label("Скачать \(version)", systemImage: "arrow.down.circle.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 14)
                                        .frame(height: 34)
                                        .background(Brand.acid, in: .capsule)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if case .upToDate(let latest) = updateStatus {
                            Text("Установлена актуальная версия (\(latest))")
                                .font(.system(size: 12))
                                .foregroundStyle(Brand.acid)
                        } else if case .failed(let msg) = updateStatus {
                            Text("Не удалось проверить: \(msg)")
                                .font(.system(size: 12))
                                .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45))
                        }

                        Divider().overlay(.white.opacity(0.08))

                        HStack(spacing: 14) {
                            Button {
                                openURL(Self.repoURL)
                            } label: {
                                Label("GitHub: griffoon/volna", systemImage: "arrow.up.right.square")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Brand.acid)
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button("Что нового") { showsWhatsNew = true }
                                .buttonStyle(.plain)
                                .foregroundStyle(Brand.acid)

                            Button {
                                openURL(Self.repoURL.appending(path: "releases"))
                            } label: {
                                Text("Все релизы")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
        .sheet(isPresented: $showsWhatsNew) { MacWhatsNewView() }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 4)
            content()
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.045), in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1))
        }
    }
    #endif

    private var iosBody: some View {
        Form {
            Section {
                Picker("Качество", selection: $quality) {
                    ForEach(Preferences.Quality.allCases) { Text($0.title).tag($0) }
                }
                NavigationLink {
                    EqualizerView()
                } label: {
                    LabeledContent("Эквалайзер и громкость",
                                   value: AudioProcessing.shared.snapshot().eqEnabled ? "вкл" : "выкл")
                }
            } header: {
                Text("Звук")
            } footer: {
                Text("Lossless нужна подписка Плюс. Если трека нет в FLAC, сыграет лучшее доступное.")
            }

            Section {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Кроссфейд")
                        Spacer()
                        Text(crossfade == 0 ? "Выкл, бесшовно" : "\(Int(crossfade)) с")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $crossfade, in: 0...12, step: 1)
                }
            } footer: {
                Text("Следующий трек подгружается заранее, поэтому даже без кроссфейда переход идёт без паузы.")
            }

            Section {
                Picker("Визуализатор", selection: $effectRaw) {
                    ForEach(VisualizerEffect.allCases) { effect in
                        VStack(alignment: .leading) {
                            Text(effect.title)
                            Text(effect.summary).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(effect.rawValue)
                    }
                }
                .pickerStyle(.inline)
                Toggle("Терминальный режим", isOn: $terminalMode)
                    .tint(Brand.acid)
                    .onChange(of: terminalMode) { Haptics.tick() }
            } header: {
                Text("Визуализатор «Волны»")
            }

            Section {
                #if os(iOS)
                Toggle("Тактильный бас", isOn: $hapticBass)
                    .tint(Brand.acid)
                if hapticBass {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Сдвиг вибрации", value: hapticOffset == 0 ? "0 мс" : String(format: "%+.0f мс", hapticOffset))
                        Slider(value: $hapticOffset, in: HapticBass.offsetRange, step: 5)
                            .tint(Brand.acid)
                            .onChange(of: hapticOffset) { Haptics.tick() }
                    }
                }
                #endif
                Toggle("Обложка в такт", isOn: $coverBounce)
                    .tint(Brand.acid)
                Toggle("Акцент из обложки", isOn: $coverAccent)
                    .tint(Brand.acid)
                    .onChange(of: coverAccent) {
                        Task { await Theme.shared.update(coverURI: player.current?.cover) }
                    }
            } header: {
                Text("Вид")
            }

            Section("Аккаунт") {
                if let name = session.displayName {
                    LabeledContent("Аккаунт", value: name)
                }
                LabeledContent("Плюс", value: session.hasPlus ? "Есть" : "Нет")
                Button("Выйти", role: .destructive) {
                    router.destination = nil
                    dismiss()
                    session.logout()
                }
            }

            Section("О приложении") {
                LabeledContent("Версия", value: "v\(appVersion)")
                LabeledContent("Автор", value: "griffoon")
                Link("GitHub: griffoon/volna", destination: Self.repoURL)
            }
        }
        .navigationTitle("Настройки")
        .inlineNavigationBar()
    }

    private func checkUpdates() async {
        updateStatus = .checking
        var req = URLRequest(url: Self.releasesAPI)
        req.setValue("Volna/\(appVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            struct Release: Decodable {
                let tag_name: String
                let html_url: String
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let remote = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if remote.compare(appVersion, options: .numeric) == .orderedDescending,
               let url = URL(string: release.html_url) {
                updateStatus = .available(version: release.tag_name, url: url)
            } else {
                updateStatus = .upToDate(release.tag_name)
            }
        } catch {
            updateStatus = .failed("нет сети или релизов")
        }
    }
}

/// Wrapping row layout for chips.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for (view, size) in row.items {
                view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [(LayoutSubview, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let last = rows[rows.count - 1]
            let nextX = last.items.isEmpty ? size.width : last.width + spacing + size.width
            if !last.items.isEmpty, nextX > width {
                rows.append(Row(items: [(view, size)], width: size.width, height: size.height))
            } else {
                rows[rows.count - 1].items.append((view, size))
                rows[rows.count - 1].width = nextX
                rows[rows.count - 1].height = max(last.height, size.height)
            }
        }
        return rows
    }
}

/// 10-band equalizer applied inside the audio tap; changes are heard immediately.
struct EqualizerView: View {
    @State private var state = AudioProcessing.shared.snapshot()

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    private var macBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Switches card
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Эквалайзер", isOn: Binding(
                        get: { state.eqEnabled },
                        set: { value in Haptics.tick(); apply { $0.eqEnabled = value } }
                    ))
                    .toggleStyle(.switch)
                    .tint(Brand.acid)
                    .font(.system(size: 13, weight: .semibold))

                    Divider().overlay(.white.opacity(0.08))

                    Toggle("Выравнивать громкость", isOn: Binding(
                        get: { state.normalize },
                        set: { value in Haptics.tick(); apply { $0.normalize = value } }
                    ))
                    .toggleStyle(.switch)
                    .tint(Brand.acid)
                    .font(.system(size: 13, weight: .semibold))

                    Text("Выравнивание подтягивает каждый трек к −14 LUFS по данным Яндекса, без перегруза. Действует со следующего трека.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .background(Color.white.opacity(0.045), in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1))

                // Presets
                VStack(alignment: .leading, spacing: 10) {
                    Text("ПРЕСЕТЫ")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 4)

                    ChipFlow(spacing: 8) {
                        ForEach(EQPreset.allCases) { preset in
                            let active = state.gains == preset.gains
                            Button(preset.title.lowercased()) {
                                Haptics.tick()
                                apply { $0.gains = preset.gains; $0.eqEnabled = true }
                            }
                            .font(.system(size: 12, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .black : .white.opacity(0.85))
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                            .background(active ? Brand.acid : .white.opacity(0.07), in: .capsule)
                            .overlay(Capsule().stroke(active ? .clear : .white.opacity(0.12), lineWidth: 1))
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 10-band sliders card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("ПОЛОСЫ (дБ)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer()
                        Button("Сбросить") {
                            apply { $0.gains = EQPreset.flat.gains }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.acid)
                        .buttonStyle(.plain)
                    }

                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(AudioProcessing.frequencies.indices, id: \.self) { band in
                            bandSlider(band)
                        }
                    }
                    .frame(height: 210)
                    .opacity(state.eqEnabled ? 1 : 0.35)
                }
                .padding(16)
                .background(Color.white.opacity(0.045), in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1))
            }
            .padding(20)
        }
        .background(Color(white: 0.055))
        .navigationTitle("Эквалайзер")
    }
    #endif

    private var iosBody: some View {
        List {
            Section {
                Toggle("Эквалайзер", isOn: Binding(
                    get: { state.eqEnabled },
                    set: { value in Haptics.tick(); apply { $0.eqEnabled = value } }
                ))
                .tint(Brand.acid)
                Toggle("Выравнивать громкость", isOn: Binding(
                    get: { state.normalize },
                    set: { value in Haptics.tick(); apply { $0.normalize = value } }
                ))
                .tint(Brand.acid)
            } footer: {
                Text("Выравнивание подтягивает каждый трек к −14 LUFS по данным Яндекса, без перегруза. Действует со следующего трека.")
            }
            .terminalRow()

            Section(header: TerminalLabel(text: "пресеты")) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(EQPreset.allCases) { preset in
                            let active = state.gains == preset.gains
                            Button(preset.title.lowercased()) {
                                Haptics.tick()
                                apply { $0.gains = preset.gains; $0.eqEnabled = true }
                            }
                            .font(Brand.mono(12, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? Brand.acid : .white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .overlay(Capsule().stroke(active ? Brand.acid : .white.opacity(0.25), lineWidth: 1))
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .terminalRow()
            }

            Section(header: TerminalLabel(text: "полосы | дБ")) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(AudioProcessing.frequencies.indices, id: \.self) { band in
                        bandSlider(band)
                    }
                }
                .frame(height: 240)
                .opacity(state.eqEnabled ? 1 : 0.4)
                .terminalRow()
            }
        }
        .terminalPage()
        .navigationTitle("Эквалайзер")
        .inlineNavigationBar()
    }

    private func bandSlider(_ band: Int) -> some View {
        let range = AudioProcessing.gainRange
        return VStack(spacing: 6) {
            Text(String(format: "%+.0f", state.gains[band]))
                .font(Brand.mono(10, weight: .bold))
                .foregroundStyle(state.gains[band] == 0 ? .white.opacity(0.5) : Brand.acid)
                .monospacedDigit()
            GeometryReader { geo in
                Slider(
                    value: Binding(
                        get: { state.gains[band] },
                        set: { value in
                            let snapped = value.rounded()
                            if snapped != state.gains[band] { Haptics.tick() }
                            apply { $0.gains[band] = snapped; $0.eqEnabled = true }
                        }
                    ),
                    in: range
                )
                .tint(Brand.acid)
                .frame(width: geo.size.height)
                .rotationEffect(.degrees(-90))
                .frame(width: geo.size.width, height: geo.size.height)
            }
            Text(Self.label(AudioProcessing.frequencies[band]))
                .font(Brand.mono(9))
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.label(AudioProcessing.frequencies[band])) герц")
        .accessibilityValue("\(Int(state.gains[band])) децибел")
        .accessibilityAdjustableAction { direction in
            let step: Float = direction == .increment ? 1 : -1
            apply { $0.gains[band] = min(max($0.gains[band] + step, range.lowerBound), range.upperBound) }
        }
    }

    private func apply(_ change: (inout AudioProcessing.State) -> Void) {
        AudioProcessing.shared.update(change)
        state = AudioProcessing.shared.snapshot()
    }

    private static func label(_ hz: Float) -> String {
        hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))"
    }
}
