import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Yandex OAuth login: open in default browser or copy auth link, then paste either
/// the resulting redirect URL (with `#access_token=...`) or the raw token itself.
struct LoginView: View {
    private static let authURL = URL(
        string: "https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d"
    )!

    #if os(macOS)
    @Environment(\.macSheetWidth) private var sheetWidth
    #endif
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var input = ""
    @State private var copied = false
    @State private var busy = false
    @State private var showWeb = false

    private var extractedToken: String? {
        Self.extractToken(from: input)
    }

    var body: some View {
        ZStack {
            Brand.ink.ignoresSafeArea()

            // Subtle ambient acid glow behind the card — keeps the dark terminal mood.
            RadialGradient(
                colors: [Brand.acid.opacity(0.10), .clear],
                center: .top,
                startRadius: 10,
                endRadius: 460
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 24)

                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "waveform")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Brand.acid)
                                .symbolEffect(.variableColor.iterative, options: .repeating)
                            Text("> volna | auth")
                                .font(Brand.mono(11, weight: .bold))
                                .foregroundStyle(Brand.acid)
                        }

                        Text("ВОЛНА")
                            .font(Brand.display(42))
                            .foregroundStyle(.white)

                        Text("только музыка, ничего лишнего")
                            .font(Brand.mono(12))
                            .foregroundStyle(.white.opacity(0.5))
                    }

                    Divider().overlay(.white.opacity(0.08))

                    // Step 1: Open in default browser or copy link
                    VStack(alignment: .leading, spacing: 10) {
                        Text("01 / АВТОРИЗАЦИЯ В ЯНДЕКС ID")
                            .font(Brand.mono(10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))

                        Button {
                            openURL(Self.authURL)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "safari")
                                    .font(.system(size: 14, weight: .bold))
                                Text("Открыть в браузере")
                                    .font(Brand.mono(13, weight: .bold))
                            }
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(Brand.acid, in: .rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)

                        Button {
                            copyAuthURL()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(copied ? "Ссылка скопирована" : "Скопировать ссылку для авторизации")
                                    .font(Brand.mono(12, weight: .medium))
                            }
                            .foregroundStyle(copied ? Brand.acid : .white.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(.white.opacity(0.06), in: .rect(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(copied ? Brand.acid.opacity(0.5) : .white.opacity(0.12), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // Step 2: Paste redirect URL or raw token
                    VStack(alignment: .leading, spacing: 10) {
                        Text("02 / ВСТАВЬ ССЫЛКУ ПОСЛЕ ВХОДА ИЛИ ТОКЕН")
                            .font(Brand.mono(10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))

                        Text("После входа в браузере скопируй URL из адресной строки (с access_token=…) и вставь сюда:")
                            .font(Brand.mono(11))
                            .foregroundStyle(.white.opacity(0.45))
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            TextField("https://music.yandex.ru/#access_token=…", text: $input)
                                .textFieldStyle(.plain)
                                .font(Brand.mono(12))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 38)
                                .background(.black.opacity(0.45), in: .rect(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(extractedToken != nil ? Brand.acid.opacity(0.6) : .white.opacity(0.14), lineWidth: 1)
                                )
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                                .autocorrectionDisabled()
                                .onSubmit { submit() }

                            Button {
                                pasteFromClipboard()
                            } label: {
                                Image(systemName: "doc.on.clipboard")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .frame(width: 38, height: 38)
                                    .background(.white.opacity(0.07), in: .rect(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.12), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .help("Вставить из буфера")
                        }

                        Button {
                            submit()
                        } label: {
                            HStack(spacing: 8) {
                                if busy {
                                    ProgressView().controlSize(.small).tint(.black)
                                }
                                Text(busy ? "Проверяю токен…" : "Войти")
                                    .font(Brand.mono(13, weight: .bold))
                            }
                            .foregroundStyle(extractedToken != nil ? .black : .white.opacity(0.35))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(
                                extractedToken != nil ? Brand.acid : .white.opacity(0.06),
                                in: .rect(cornerRadius: 8)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(extractedToken == nil || busy)

                        if let error = session.lastError {
                            Text("> err: \(error)")
                                .font(Brand.mono(11))
                                .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    #if os(iOS)
                    HStack {
                        Spacer()
                        Button("Войти во встроенном окне") { showWeb = true }
                            .font(Brand.mono(11))
                            .foregroundStyle(.white.opacity(0.45))
                            .buttonStyle(.plain)
                        Spacer()
                    }
                    #endif
                }
                .padding(28)
                .frame(maxWidth: 440)
                .background(Color.white.opacity(0.035), in: .rect(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(.white.opacity(0.1), lineWidth: 1)
                )
                .padding(.horizontal, 24)

                Spacer(minLength: 24)
            }
        }
        .sheet(isPresented: $showWeb) {
            NavigationStack {
                YandexOAuthWebView { token in
                    showWeb = false
                    Task { await session.login(token: token) }
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Яндекс ID")
                .inlineNavigationBar()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена", systemImage: "xmark") { showWeb = false }
                    }
                }
            }
            #if os(macOS)
            .frame(width: min(sheetWidth, 460), height: 540)
            #endif
        }
    }

    private func copyAuthURL() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.authURL.absoluteString, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = Self.authURL.absoluteString
        #endif
        Haptics.success()
        withAnimation(.snappy) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.snappy) { copied = false }
        }
    }

    private func pasteFromClipboard() {
        #if os(macOS)
        if let text = NSPasteboard.general.string(forType: .string) {
            input = text
        }
        #elseif os(iOS)
        if let text = UIPasteboard.general.string {
            input = text
        }
        #endif
    }

    private func submit() {
        guard let token = extractedToken, !busy else { return }
        busy = true
        Task {
            await session.login(token: token)
            busy = false
        }
    }

    /// Accepts either the full OAuth redirect URL (`...#access_token=y0_...&...`) or a raw token string.
    static func extractToken(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let range = trimmed.range(of: "access_token=") {
            let tail = trimmed[range.upperBound...]
            let token = tail.prefix { $0 != "&" && $0 != "#" && !$0.isWhitespace }
            return token.isEmpty ? nil : String(token)
        }
        // Raw token (no spaces)
        guard !trimmed.contains(where: \.isWhitespace), trimmed.count >= 16 else { return nil }
        return trimmed
    }
}

struct YandexOAuthWebView {
    private static let authURL = URL(
        string: "https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d"
    )!

    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }

    fileprivate func buildWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = coordinator
        view.load(URLRequest(url: Self.authURL))
        return view
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onToken: (String) -> Void
        private var delivered = false

        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let token = Self.token(in: navigationAction.request.url) else { return .allow }
            deliver(token)
            return .cancel
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if let token = Self.token(in: webView.url) { deliver(token) }
        }

        private func deliver(_ token: String) {
            guard !delivered else { return }
            delivered = true
            onToken(token)
        }

        private static func token(in url: URL?) -> String? {
            guard let fragment = url?.fragment, fragment.contains("access_token=") else { return nil }
            var parts = URLComponents()
            parts.query = fragment
            return parts.queryItems?.first(where: { $0.name == "access_token" })?.value
        }
    }
}

#if os(iOS)
extension YandexOAuthWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { buildWebView(coordinator: context.coordinator) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#elseif os(macOS)
extension YandexOAuthWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { buildWebView(coordinator: context.coordinator) }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif
