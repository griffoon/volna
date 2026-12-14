#if os(macOS)
import SwiftUI

/// Keys in music-history are local calendar dates, not UTC timestamps.
struct ListeningActivity {
    struct Day {
        let count: Int?
        let hint: String
        let month: String
        let future: Bool

        var level: Int {
            switch count ?? 0 {
            case 0: 0
            case 1...5: 1
            case 6...15: 2
            case 16...30: 3
            default: 4
            }
        }
    }

    static let weeks = 26
    let days: [Day]
    let total: Int

    init(history: [MusicHistory.Day], now: Date = Date()) {
        var counts: [String: Int] = [:]
        for day in history {
            guard let key = day.date else { continue }
            for group in day.groups {
                // Older entries may have an ID but no playable fullModel.
                counts[key, default: 0] += group.tracks.filter { $0.type == "track" }.count
            }
        }
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        let offset = (Self.weeks - 1) * 7 + weekday
        let key = DateFormatter()
        key.locale = Locale(identifier: "en_US_POSIX")
        key.calendar = calendar
        key.dateFormat = "yyyy-MM-dd"
        let label = DateFormatter()
        label.locale = Locale(identifier: "ru_RU")
        label.dateFormat = "d MMMM yyyy"
        let months = ["янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
        days = (0..<(Self.weeks * 7)).map { index in
            let date = calendar.date(byAdding: .day, value: index - offset, to: today)!
            let value = index <= offset ? counts[key.string(from: date)] : nil
            let detail = value.map { "прослушиваний — \($0)" } ?? "нет данных"
            let month = calendar.component(.day, from: date) <= 7
                ? months[calendar.component(.month, from: date) - 1] : ""
            return Day(count: value, hint: "\(label.string(from: date)), \(detail)", month: month, future: index > offset)
        }
        total = days.compactMap(\.count).reduce(0, +)
    }
}

struct ListeningCalendar: View {
    let activity: ListeningActivity

    private func shade(_ level: Int) -> Color {
        level == 0 ? .white.opacity(0.1) : Brand.acid.opacity(Double(level) * 0.25)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Прослушивания за 26 недель").font(Brand.cardTitle)
                Spacer()
                Text(activity.total.formatted()).monospacedDigit().bold()
            }
            .foregroundStyle(.white)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<ListeningActivity.weeks, id: \.self) { week in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { row in
                            let day = activity.days[week * 7 + row]
                            RoundedRectangle(cornerRadius: 3)
                                .fill(day.count == nil ? Color.clear : shade(day.level))
                                .overlay {
                                    if day.count == nil && !day.future {
                                        RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.1))
                                    }
                                }
                                .aspectRatio(1, contentMode: .fit)
                                .contentShape(.rect)
                                .help(day.future ? "" : day.hint)
                                .accessibilityLabel(day.hint)
                                .accessibilityHidden(day.future)
                        }
                    }
                    .overlay(alignment: week == ListeningActivity.weeks - 1 ? .topTrailing : .topLeading) {
                        Text(activity.days[week * 7].month).fixedSize().offset(y: -18)
                    }
                }
            }
            .padding(.top, 18)
            HStack(spacing: 4) {
                Text("Контур — нет данных")
                Spacer()
                Text("Меньше")
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2).fill(shade(level)).frame(width: 9, height: 9)
                }
                Text("Больше")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(maxWidth: 510)
        .padding(14)
        .background(.white.opacity(0.035), in: .rect(cornerRadius: 14))
        .padding(.vertical, 8)
    }
}
#endif
