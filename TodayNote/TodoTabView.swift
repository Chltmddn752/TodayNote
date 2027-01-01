import Foundation
import SwiftUI

enum TodoSheetTarget: Identifiable {
    case todo(TodoItem)
    case routine(Routine)
    case newCategory
    case category(TodoCategory)

    var id: String {
        switch self {
        case .todo(let t): return "todo-\(t.id)"
        case .routine(let r): return "routine-\(r.id)"
        case .newCategory: return "new-category"
        case .category(let c): return "category-\(c.id)"
        }
    }
}

struct TodoTabView: View {
    @Environment(AppState.self) private var app
    @State private var sheet: TodoSheetTarget?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                calendarSection
                goalsSection
                addGoalLink
                Color.clear.frame(height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TN.bg)
        .sheet(item: $sheet) { target in
            switch target {
            case .todo(let todo):
                TodoEditSheet(todo: todo)
            case .routine(let routine):
                RoutineEditSheet(routine: routine)
            case .newCategory:
                CategoryEditSheet(category: nil)
            case .category(let category):
                CategoryEditSheet(category: category)
            }
        }
    }

    // MARK: 달력

    private var calendarSection: some View {
        VStack(spacing: 8) {
            calendarHeader
            weekdayRow
            calendarGrid
        }
        .padding(.bottom, 14)
    }

    private var calendarHeader: some View {
        let ym = TodayNoteDate.yearMonth(app.selectedDate)
        let selItems = app.data.items(on: app.selectedDate)
        let selDone = selItems.filter { $0.done }.count
        return HStack(alignment: .center, spacing: 6) {
            Text(verbatim: "\(ym.year)년 \(ym.month)월")
                .font(app.font(15, .bold))
                .foregroundStyle(TN.ink)
                .contentTransition(.numericText())
            if !selItems.isEmpty {
                Text(verbatim: "\(selDone)/\(selItems.count)")
                    .font(app.font(12, .medium))
                    .foregroundStyle(TN.faint)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            Button { moveCalendar(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TN.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { moveCalendar(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TN.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    app.calendarMode = app.calendarMode == .month ? .week : .month
                }
                Haptic.light()
            } label: {
                Text(app.calendarMode == .month ? "주" : "월")
                    .font(app.font(12, .semibold))
                    .foregroundStyle(TN.ink2)
                    .frame(width: 30, height: 26)
                    .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func moveCalendar(_ direction: Int) {
        if app.calendarMode == .week {
            app.shiftDate(direction * 7)
        } else {
            app.selectedDate = TodayNoteDate.addMonths(app.selectedDate, direction)
            app.addingCategoryId = nil
        }
        Haptic.light()
    }

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { dow in
                Text(TodayNoteDate.weekdayNames[dow])
                    .font(app.font(11, .medium))
                    .foregroundStyle(dow == 0 ? TN.sun : (dow == 6 ? TN.primary : TN.faint))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 2)
    }

    private struct CalCell: Identifiable {
        let iso: String
        let day: Int
        let dow: Int
        let out: Bool
        var id: String { iso }
    }

    private var calendarGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(cells()) { cell in
                Button {
                    app.selectedDate = cell.iso
                    app.addingCategoryId = nil
                    Haptic.light()
                } label: {
                    VStack(spacing: 3) {
                        calendarSquare(cell.iso)
                        dayNumber(cell)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .opacity(cell.out ? 0.28 : 1)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func cells() -> [CalCell] {
        let sel = app.selectedDate
        let cal = Calendar.current
        if app.calendarMode == .week {
            let start = TodayNoteDate.addDays(sel, -TodayNoteDate.weekdayIndex(sel))
            return (0..<7).map { i in
                let iso = TodayNoteDate.addDays(start, i)
                let ym = TodayNoteDate.yearMonth(iso)
                return CalCell(iso: iso, day: ym.day, dow: TodayNoteDate.weekdayIndex(iso), out: false)
            }
        }
        let ym = TodayNoteDate.yearMonth(sel)
        var comps = DateComponents()
        comps.year = ym.year
        comps.month = ym.month
        comps.day = 1
        let first = cal.date(from: comps) ?? Date()
        let firstWeekday = cal.component(.weekday, from: first) - 1
        let startDate = cal.date(byAdding: .day, value: -firstWeekday, to: first) ?? first
        var list: [CalCell] = []
        for i in 0..<42 {
            let d = cal.date(byAdding: .day, value: i, to: startDate) ?? startDate
            let iso = TodayNoteDate.isoString(from: d)
            let c = cal.dateComponents([.year, .month, .day], from: d)
            list.append(CalCell(iso: iso, day: c.day ?? 1, dow: i % 7, out: c.month != ym.month))
        }
        if list.suffix(7).allSatisfy({ $0.out }) {
            list = Array(list.prefix(35))
        }
        return list
    }

    @ViewBuilder
    private func dayNumber(_ cell: CalCell) -> some View {
        let isSel = cell.iso == app.selectedDate
        let isToday = cell.iso == TodayNoteDate.todayISO()
        Text(verbatim: "\(cell.day)")
            .font(app.font(11, (isSel || isToday) ? .bold : .medium))
            .foregroundStyle(isSel ? TN.bg : (cell.dow == 0 ? TN.sun : (cell.dow == 6 ? TN.primary : (isToday ? TN.ink : TN.muted))))
            .frame(width: 21, height: 21)
            .background(Circle().fill(isSel ? TN.ink : Color.clear))
    }

    @ViewBuilder
    private func calendarSquare(_ iso: String) -> some View {
        let list = app.data.items(on: iso)
        let nonRoutine = list.filter { !$0.isRoutine }
        let doneCount = list.filter { $0.done }.count
        let remaining = list.count - doneCount
        let firstDoneCat = app.data.activeCategories.first { c in
            list.contains { $0.done && $0.catId == c.id }
        }
        let col = firstDoneCat.map { Color(hex: $0.color) } ?? TN.primary
        let allDone = (doneCount > 0 && !nonRoutine.isEmpty && nonRoutine.allSatisfy { $0.done })
            || (doneCount > 0 && nonRoutine.isEmpty && doneCount == list.count)

        ZStack {
            if allDone {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(col)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.white)
            } else if doneCount > 0 {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(col.opacity(0.85))
                Text(verbatim: "\(remaining)")
                    .font(app.font(10.5, .bold))
                    .foregroundStyle(.white)
            } else if !nonRoutine.isEmpty {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(TN.calIdle)
                Text(verbatim: "\(nonRoutine.count)")
                    .font(app.font(10.5, .bold))
                    .foregroundStyle(TN.ink2)
            } else if !list.isEmpty {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(TN.calIdle.opacity(0.42))
                Circle().fill(TN.faint).frame(width: 5, height: 5)
            }
        }
        .frame(width: 24, height: 24)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: list)
    }

    // MARK: 목표 알약 + 체크 줄

    private var goalsSection: some View {
        let query = app.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dayItems = app.data.items(on: app.selectedDate)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(app.data.activeCategories) { cat in
                let items = dayItems.filter { $0.catId == cat.id }.filter { item in
                    let haystack = (item.title + " " + item.memo + " " + item.attachments.map { $0.filename }.joined(separator: " ")).lowercased()
                    return query.isEmpty || haystack.contains(query)
                }
                if query.isEmpty || !items.isEmpty {
                    GoalBlockView(
                        category: cat,
                        items: items,
                        date: app.selectedDate,
                        onEditCategory: { sheet = .category(cat) },
                        onEditItem: { item in
                            if item.isRoutine {
                                if let r = app.data.routines.first(where: { $0.id == item.id }) {
                                    sheet = .routine(r)
                                }
                            } else if let t = app.data.todos.first(where: { $0.id == item.id }) {
                                sheet = .todo(t)
                            }
                        }
                    )
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var addGoalLink: some View {
        Button {
            sheet = .newCategory
        } label: {
            Text("+ 목표 추가")
                .font(app.font(13, .semibold))
                .foregroundStyle(TN.muted)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 목표 블록

private struct GoalBlockView: View {
    @Environment(AppState.self) private var app
    let category: TodoCategory
    let items: [DayItem]
    let date: String
    let onEditCategory: () -> Void
    let onEditItem: (DayItem) -> Void

    @State private var draft = ""
    @FocusState private var inlineFocused: Bool

    private var color: Color { Color(hex: category.color) }
    private var isAdding: Bool { app.addingCategoryId == category.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        app.addingCategoryId = isAdding ? nil : category.id
                    }
                    Haptic.light()
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(category.name)
                            .font(app.font(13, .bold))
                            .foregroundStyle(TN.ink)
                        ZStack {
                            Circle().fill(TN.bg).frame(width: 19, height: 19)
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(TN.ink2)
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 7)
                    .frame(height: 30)
                    .background(TN.bgSoft, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button(action: onEditCategory) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TN.faint)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(category.name) 목표 수정")
            }
            .padding(.bottom, 4)

            ForEach(items) { item in
                TodoRowView(item: item, color: color, date: date, onEdit: { onEditItem(item) })
            }

            if isAdding {
                inlineForm
            }
        }
    }

    private var inlineForm: some View {
        HStack(spacing: 10) {
            TNCheckbox(done: false, color: color, size: 19)
                .frame(width: 24, height: 24)
            TextField("할 일 입력", text: $draft)
                .font(app.font(14.5))
                .foregroundStyle(TN.ink)
                .focused($inlineFocused)
                .submitLabel(.done)
                .onSubmit { submit() }
            Button("추가") { submit() }
                .font(app.font(12.5, .bold))
                .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? TN.faint : TN.primary)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 2)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(TN.line).frame(height: 1)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                inlineFocused = true
            }
        }
    }

    private func submit() {
        guard app.addTodo(catId: category.id, date: date, title: draft) else { return }
        draft = ""
        Haptic.light()
        inlineFocused = true
    }
}

// MARK: - 체크 줄

private struct TodoRowView: View {
    @Environment(AppState.self) private var app
    let item: DayItem
    let color: Color
    let date: String
    let onEdit: () -> Void

    private var subText: String {
        [item.isRoutine ? "루틴" : "", item.time, item.memo]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    Haptic.light()
                    app.toggle(item: item, date: date)
                } label: {
                    TNCheckbox(done: item.done, color: color, size: 19)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? "완료 취소" : "완료")

                Button(action: onEdit) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(app.font(14.5, item.done ? .regular : .medium))
                            .foregroundStyle(item.done ? TN.faint : TN.ink)
                            .strikethrough(item.done, color: TN.faint)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !subText.isEmpty {
                            Text(subText)
                                .font(app.font(12))
                                .foregroundStyle(TN.faint)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onEdit) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TN.faint)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("더보기")
            }

            // 사진은 작은 둥근 썸네일, PDF·기타 파일은 📄 칩으로 할 일 줄 아래에 표시
            if !item.attachments.isEmpty {
                AttachmentStripView(attachments: item.attachments)
                    .padding(.leading, 34)
                    .padding(.trailing, 2)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
    }
}
