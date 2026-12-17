#if os(macOS)
import SwiftUI

struct MacWhatsNewView: View {
    @Environment(\.macSheetWidth) private var sheetWidth
    @Environment(\.dismiss) private var dismiss

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    static func notes(for version: String) -> [String] {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let release = text.split(separator: "\n")
            .drop(while: { !$0.hasPrefix("## [\(version)]") }).dropFirst()
            .prefix(while: { !$0.hasPrefix("## ") })
        let notes = release.drop(while: { $0 != "### macOS" }).dropFirst()
            .prefix(while: { !$0.hasPrefix("### ") })
        return notes.filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Что нового").font(.title.bold())
                Text("Волна \(Self.version)").foregroundStyle(.secondary)
            }

            let notes = Self.notes(for: Self.version)
            if notes.isEmpty {
                Link("Описание релизов", destination: URL(string: "https://github.com/griffoon/volna/releases")!)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(notes, id: \.self) { text in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 6))
                                    .foregroundStyle(Brand.acid)
                                    .accessibilityHidden(true)
                                Text(text)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }

            HStack {
                Spacer()
                Button("Готово") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: min(sheetWidth, 520))
    }
}
#endif
