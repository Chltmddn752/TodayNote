import Foundation
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TodayNoteWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayNoteWidget()
    }
}

// MARK: - 데이터

struct TodoWidgetItem: Identifiable {
    let id: String
    let title: String
    let time: String
    let catName: String
    let catColor: Color
    let isRoutine: Bool
}

struct TodayNoteEntry: TimelineEntry {
    let date: Date
    let dateISO: String
    let headerDate: String
    let items: [TodoWidgetItem]
    let totalCount: Int
    let doneCount: Int
}

struct TodayNoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayNoteEntry {
        let iso = TodayNoteDate.todayISO()
        return TodayNoteEntry(
            date: Date(),
            dateISO: iso,
            headerDate: TodayNoteDate.displayDate(iso),
            items: [
                TodoWidgetItem(id: "p1", title: "로그함수 프린트 2", time: "", catName: "수학", catColor: Color(hex: "#dd5b00"), isRoutine: false),
                TodoWidgetItem(id: "p2", title: "영단어 10분 복습", time: "", catName: "영어", catColor: Color(hex: "#62aef0"), isRoutine: true)
            ],
            totalCount: 5,
            doneCount: 3
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayNoteEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : makeEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayNoteEntry>) -> Void) {
        let entry = makeEntry()
        let next = TodayNoteDate.nextMidnight()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func makeEntry() -> TodayNoteEntry {
        let data = SharedStore.load()
        let iso = TodayNoteDate.todayISO()
        let all = data.items(on: iso)
        let remaining = all.filter { !$0.done }
        let items = remaining.map { item -> TodoWidgetItem in
            let cat = data.category(item.catId)
            return TodoWidgetItem(
                id: item.id,
                title: item.title,
                time: item.time,
                catName: cat?.name ?? "",
                catColor: Color(hex: cat?.color ?? "#4ea1f7"),
                isRoutine: item.isRoutine
            )
        }
        return TodayNoteEntry(
            date: Date(),
            dateISO: iso,
            headerDate: TodayNoteDate.displayDate(iso),
            items: items,
            totalCount: all.count,
            doneCount: all.count - remaining.count
        )
    }
}

// MARK: - 위젯

struct TodayNoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayNoteWidget", provider: TodayNoteProvider()) { entry in
            TodayNoteWidgetView(entry: entry)
        }
        .configurationDisplayName("오늘의 노트")
        .description("오늘 남은 할 일을 위젯에서 탭해 바로 완료하고 지울 수 있어요.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

private enum WColor {
    static let bg = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.09, green: 0.09, blue: 0.086, alpha: 1) : .white })
    static let soft = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.141, green: 0.141, blue: 0.133, alpha: 1) : UIColor(red: 0.961, green: 0.957, blue: 0.949, alpha: 1) })
    static let ink = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.953, green: 0.949, blue: 0.937, alpha: 1) : UIColor(red: 0.078, green: 0.078, blue: 0.075, alpha: 1) })
    static let muted = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.63, alpha: 1) : UIColor(white: 0.42, alpha: 1) })
    static let faint = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.64, alpha: 1) })
    static let primary = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.306, green: 0.631, blue: 0.969, alpha: 1) : UIColor(red: 0.0, green: 0.459, blue: 0.871, alpha: 1) })
}

struct TodayNoteWidgetView: View {
    let entry: TodayNoteEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        case .systemLarge:
            largeView
        case .accessoryRectangular:
            accessoryView
        default:
            smallView
        }
    }

    // MARK: 공용 조각

    /// 탭하면 CompleteTodoIntent가 실행되어 완료 처리 + 위젯 새로 그리기 → 목록에서 사라진다.
    private func row(_ item: TodoWidgetItem, fontSize: CGFloat = 13.5, vertical: CGFloat = 3.5) -> some View {
        Button(intent: CompleteTodoIntent(todoId: item.id, date: entry.dateISO, isRoutine: item.isRoutine)) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(WColor.faint, lineWidth: 1.6)
                    .frame(width: 17, height: 17)
                Circle()
                    .fill(item.catColor)
                    .frame(width: 6, height: 6)
                Text(item.title)
                    .font(.system(size: fontSize, weight: .medium, design: .rounded))
                    .foregroundStyle(WColor.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !item.time.isEmpty {
                    Text(item.time)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(WColor.muted)
                }
            }
            .padding(.vertical, vertical)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 5) {
            Text("오늘의 노트")
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .foregroundStyle(WColor.ink)
            Text(entry.headerDate)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(WColor.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("\(entry.items.count)개")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(WColor.primary)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(WColor.primary.opacity(0.12), in: Capsule())
        }
    }

    private var doneState: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(WColor.primary.opacity(0.14)).frame(width: 36, height: 36)
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(WColor.primary)
            }
            Text("오늘 할 일 완료")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(WColor.ink)
            if entry.totalCount > 0 {
                Text("\(entry.totalCount)개 모두 끝냈어요")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(WColor.muted)
            }
        }
    }

    // MARK: 작은 / 중간 / 큰

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("오늘 할 일")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(WColor.ink)
                Spacer(minLength: 0)
                if !entry.items.isEmpty {
                    Text("\(entry.items.count)개")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(WColor.primary)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(WColor.primary.opacity(0.12), in: Capsule())
                }
            }
            .padding(.bottom, 6)

            if entry.items.isEmpty {
                Spacer(minLength: 0)
                doneState
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.items.prefix(3))) { item in
                        row(item, fontSize: 12.5, vertical: 3)
                    }
                }
                Spacer(minLength: 0)
                if entry.items.count > 3 {
                    Text("+\(entry.items.count - 3)개 더")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(WColor.faint)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .containerBackground(for: .widget) { WColor.bg }
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 6)
            if entry.items.isEmpty {
                Spacer(minLength: 0)
                doneState
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.items.prefix(4))) { item in
                        row(item)
                    }
                }
                Spacer(minLength: 0)
                if entry.items.count > 4 {
                    Text("+\(entry.items.count - 4)개 더")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(WColor.faint)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .containerBackground(for: .widget) { WColor.bg }
    }

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 8)
            if entry.items.isEmpty {
                Spacer(minLength: 0)
                doneState
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.items.prefix(8))) { item in
                        row(item)
                    }
                }
                Spacer(minLength: 0)
                if entry.items.count > 8 {
                    Text("+\(entry.items.count - 8)개 더")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(WColor.faint)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .containerBackground(for: .widget) { WColor.bg }
    }

    // MARK: 잠금화면

    private var accessoryView: some View {
        VStack(alignment: .leading, spacing: 1) {
            if entry.items.isEmpty {
                Text("오늘 할 일 완료")
                    .font(.headline)
                    .lineLimit(1)
                Text("모두 끝냈어요")
                    .font(.caption)
                    .opacity(0.8)
            } else {
                Text("오늘 할 일 \(entry.items.count)개")
                    .font(.headline)
                    .lineLimit(1)
                ForEach(Array(entry.items.prefix(2))) { item in
                    Button(intent: CompleteTodoIntent(todoId: item.id, date: entry.dateISO, isRoutine: item.isRoutine)) {
                        HStack(spacing: 4) {
                            Image(systemName: "circle")
                                .font(.system(size: 9, weight: .semibold))
                            Text(item.title)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }
}
