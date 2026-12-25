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
    let done: Bool
}

struct TodayNoteEntry: TimelineEntry {
    let date: Date
    let dateISO: String
    let headerDate: String
    /// 오늘 항목 전체(완료 포함). 순서는 앱 목록과 같은 TodayNoteData.items(on:) 순서를 그대로 쓴다.
    let items: [TodoWidgetItem]
    let totalCount: Int
    let doneCount: Int

    var remainingCount: Int { max(0, totalCount - doneCount) }
    var allDone: Bool { totalCount > 0 && remainingCount == 0 }
}

struct TodayNoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayNoteEntry {
        let iso = TodayNoteDate.todayISO()
        return TodayNoteEntry(
            date: Date(),
            dateISO: iso,
            headerDate: TodayNoteDate.displayDate(iso),
            items: [
                TodoWidgetItem(id: "p1", title: "로그함수 프린트 2", time: "", catName: "수학", catColor: Color(hex: "#dd5b00"), isRoutine: false, done: false),
                TodoWidgetItem(id: "p2", title: "영단어 10분 복습", time: "", catName: "영어", catColor: Color(hex: "#62aef0"), isRoutine: true, done: true)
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
        // 완료한 항목도 숨기지 않고 그대로 보여 준다(앱처럼 빗금·체크 표시).
        let items = all.map { item -> TodoWidgetItem in
            let cat = data.category(item.catId)
            return TodoWidgetItem(
                id: item.id,
                title: item.title,
                time: item.time,
                catName: cat?.name ?? "",
                catColor: Color(hex: cat?.color ?? "#4ea1f7"),
                isRoutine: item.isRoutine,
                done: item.done
            )
        }
        return TodayNoteEntry(
            date: Date(),
            dateISO: iso,
            headerDate: TodayNoteDate.displayDate(iso),
            items: items,
            totalCount: all.count,
            doneCount: all.filter { $0.done }.count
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
        .description("오늘 할 일을 위젯에서 탭해 완료·해제할 수 있어요. 완료한 항목은 빗금으로 남아요.")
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

    /// 탭하면 CompleteTodoIntent가 실행되어 완료/완료 해제를 토글하고 위젯을 바로 새로 그린다.
    /// 앱의 체크 줄(TNCheckbox + TodoRowView)과 같은 모양: 완료되면 목표 색 네모에 체크가 채워지고
    /// 제목은 흐린 색 + 빗금, 다시 탭하면 완료가 풀린다.
    private func row(_ item: TodoWidgetItem, fontSize: CGFloat = 13.5, vertical: CGFloat = 3.5) -> some View {
        Button(intent: CompleteTodoIntent(todoId: item.id, date: entry.dateISO, isRoutine: item.isRoutine)) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(item.done ? item.catColor : Color.clear)
                    if item.done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                    } else {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(WColor.faint, lineWidth: 1.6)
                    }
                }
                .frame(width: 17, height: 17)
                Circle()
                    .fill(item.catColor)
                    .opacity(item.done ? 0.35 : 1)
                    .frame(width: 6, height: 6)
                Text(item.title)
                    .font(.system(size: fontSize, weight: item.done ? .regular : .medium, design: .rounded))
                    .foregroundStyle(item.done ? WColor.faint : WColor.ink)
                    .strikethrough(item.done, color: WColor.faint)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !item.time.isEmpty {
                    Text(item.time)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(item.done ? WColor.faint : WColor.muted)
                }
            }
            .padding(.vertical, vertical)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.done ? "\(item.title), 완료 해제" : "\(item.title), 완료")
    }

    /// 상단 캡슐: 남은 개수, 모두 끝나면 체크 아이콘 + "완료".
    @ViewBuilder
    private var countBadge: some View {
        if entry.totalCount > 0 {
            if entry.allDone {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .heavy))
                    Text("완료")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                }
                .foregroundStyle(WColor.primary)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(WColor.primary.opacity(0.12), in: Capsule())
            } else {
                Text(verbatim: "\(entry.remainingCount)개 남음")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(WColor.primary)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(WColor.primary.opacity(0.12), in: Capsule())
            }
        }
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
            countBadge
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(WColor.primary.opacity(0.14)).frame(width: 36, height: 36)
                Image(systemName: "checklist")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(WColor.primary)
            }
            Text("오늘은 할 일이 없어요")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(WColor.ink)
            Text("여유로운 하루 보내세요")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(WColor.muted)
        }
    }

    /// 목록 아래 한 줄: 더 남은 항목이 있으면 "+N개 더", 다 보이고 모두 끝났으면 완료 문구.
    @ViewBuilder
    private func footer(limit: Int) -> some View {
        if entry.items.count > limit {
            Text(verbatim: "+\(entry.items.count - limit)개 더")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(WColor.faint)
        } else if entry.allDone {
            Text(verbatim: "\(entry.totalCount)개 모두 끝냈어요")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(WColor.muted)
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
                countBadge
            }
            .padding(.bottom, 6)

            if entry.totalCount == 0 {
                Spacer(minLength: 0)
                emptyState
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.items.prefix(3))) { item in
                        row(item, fontSize: 12.5, vertical: 3)
                    }
                }
                Spacer(minLength: 0)
                footer(limit: 3)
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
            if entry.totalCount == 0 {
                Spacer(minLength: 0)
                emptyState
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.items.prefix(4))) { item in
                        row(item)
                    }
                }
                Spacer(minLength: 0)
                footer(limit: 4)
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
            if entry.totalCount == 0 {
                Spacer(minLength: 0)
                emptyState
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.items.prefix(8))) { item in
                        row(item)
                    }
                }
                Spacer(minLength: 0)
                footer(limit: 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .containerBackground(for: .widget) { WColor.bg }
    }

    // MARK: 잠금화면

    private var accessoryView: some View {
        VStack(alignment: .leading, spacing: 1) {
            if entry.totalCount == 0 {
                Text("오늘 할 일 없음")
                    .font(.headline)
                    .lineLimit(1)
                Text("여유로운 하루 보내세요")
                    .font(.caption)
                    .opacity(0.8)
                    .lineLimit(1)
            } else {
                HStack(spacing: 4) {
                    if entry.allDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(verbatim: entry.allDone ? "오늘 할 일 완료" : "오늘 할 일 \(entry.remainingCount)개 남음")
                        .font(.headline)
                        .lineLimit(1)
                }
                ForEach(Array(entry.items.prefix(2))) { item in
                    Button(intent: CompleteTodoIntent(todoId: item.id, date: entry.dateISO, isRoutine: item.isRoutine)) {
                        HStack(spacing: 4) {
                            Image(systemName: item.done ? "checkmark.square.fill" : "circle")
                                .font(.system(size: 9, weight: .semibold))
                            Text(item.title)
                                .font(.caption)
                                .strikethrough(item.done)
                                .lineLimit(1)
                        }
                        .opacity(item.done ? 0.55 : 1)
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
