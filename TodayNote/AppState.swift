import Foundation
import Observation
import SwiftUI
import UIKit

enum TNCalendarMode: String {
    case month, week
}

enum TNTab: String, CaseIterable {
    case todo, routine, diary, stats

    var title: String {
        switch self {
        case .todo: return "투두"
        case .routine: return "루틴"
        case .diary: return "일기"
        case .stats: return "통계"
        }
    }

    var icon: String {
        switch self {
        case .todo: return "checkmark.square"
        case .routine: return "repeat"
        case .diary: return "book.closed"
        case .stats: return "chart.bar"
        }
    }

    var iconFilled: String {
        switch self {
        case .todo: return "checkmark.square.fill"
        case .routine: return "repeat"
        case .diary: return "book.closed.fill"
        case .stats: return "chart.bar.fill"
        }
    }
}

@MainActor
@Observable
final class AppState {
    static let shared = AppState()
    static let categoryPalette = ["#ff64c8", "#62aef0", "#dd5b00", "#2a9d99", "#9b72cf", "#1aae39", "#8a5a2b"]

    var data: TodayNoteData
    var selectedDate: String
    var calendarMode: TNCalendarMode = .month
    var selectedTab: TNTab = .todo
    var searchOpen = false
    var searchQuery = ""
    var addingCategoryId: String?
    var settingsOpen = false
    var toastMessage: String?
    /// 첨부 파일을 내려받아 여는 동안 전체 화면 위에 뜨는 로딩 안내(파일 이름).
    var previewLoadingTitle: String?

    @ObservationIgnored private var toastTask: Task<Void, Never>?

    private init() {
        data = SharedStore.load()
        selectedDate = TodayNoteDate.todayISO()
    }

    // MARK: 글꼴

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        if data.settings.font == "jua", UIFont(name: "Jua-Regular", size: size) != nil {
            return .custom("Jua-Regular", size: size)
        }
        return .system(size: size, weight: weight, design: .rounded)
    }

    // MARK: 저장

    func reloadFromDisk() {
        let latest = SharedStore.load()
        if latest != data {
            data = latest
        }
    }

    private func apply(_ body: (inout TodayNoteData) -> Void) {
        let updated = SharedStore.update(body)
        data = updated
        SyncService.shared.scheduleSync()
    }

    // MARK: 토스트

    func showToast(_ message: String, duration: Duration = .seconds(1.8)) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: 날짜 / 검색

    func goToday() {
        selectedDate = TodayNoteDate.todayISO()
        addingCategoryId = nil
    }

    func shiftDate(_ days: Int) {
        selectedDate = TodayNoteDate.addDays(selectedDate, days)
        addingCategoryId = nil
    }

    func toggleSearch() {
        searchOpen.toggle()
        if !searchOpen { searchQuery = "" }
    }

    // MARK: 할 일

    func toggle(item: DayItem, date: String) {
        let now = SharedStore.nowMillis()
        let id = item.id
        let isRoutine = item.isRoutine
        apply { d in
            if isRoutine {
                if let idx = d.routineChecks.firstIndex(where: { $0.routineId == id && $0.date == date }) {
                    d.routineChecks[idx].done.toggle()
                    d.routineChecks[idx].updatedAt = now
                } else {
                    d.routineChecks.append(RoutineCheck(id: "\(id)_\(date)", routineId: id, date: date, done: true, updatedAt: now))
                }
            } else if let idx = d.todos.firstIndex(where: { $0.id == id }) {
                d.todos[idx].done.toggle()
                d.todos[idx].updatedAt = now
            }
        }
    }

    @discardableResult
    func addTodo(catId: String, date: String, title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let now = SharedStore.nowMillis()
        let id = "t_\(Int(now))_\(String(UUID().uuidString.prefix(4)).lowercased())"
        apply { d in
            d.todos.append(TodoItem(id: id, catId: catId, date: date, title: trimmed, memo: "", time: "",
                                    done: false, createdAt: now, updatedAt: now, deleted: false))
        }
        return true
    }

    func updateTodo(id: String, title: String, memo: String, time: String, catId: String, date: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let now = SharedStore.nowMillis()
        apply { d in
            guard let idx = d.todos.firstIndex(where: { $0.id == id }) else { return }
            d.todos[idx].title = trimmed
            d.todos[idx].memo = memo
            d.todos[idx].time = time
            d.todos[idx].catId = catId
            d.todos[idx].date = date
            d.todos[idx].updatedAt = now
        }
    }

    func deleteTodo(id: String) {
        let now = SharedStore.nowMillis()
        apply { d in
            guard let idx = d.todos.firstIndex(where: { $0.id == id }) else { return }
            d.todos[idx].deleted = true
            d.todos[idx].updatedAt = now
        }
    }

    // MARK: 첨부 파일

    /// 업로드가 끝난 첨부를 할 일에 붙이고 동기화한다.
    func addAttachment(todoId: String, attachment: TodoAttachment) {
        let now = SharedStore.nowMillis()
        apply { d in
            guard let idx = d.todos.firstIndex(where: { $0.id == todoId }) else { return }
            var list = d.todos[idx].attachments ?? []
            if let existing = list.firstIndex(where: { $0.id == attachment.id }) {
                list[existing] = attachment
            } else {
                list.append(attachment)
            }
            d.todos[idx].attachments = list
            d.todos[idx].updatedAt = now
        }
    }

    /// 할 일에서 첨부를 떼어 내고 동기화한다(서버·로컬 파일 삭제는 AttachmentService가 이어서 한다).
    func removeAttachment(todoId: String, attachmentId: String) {
        let now = SharedStore.nowMillis()
        apply { d in
            guard let idx = d.todos.firstIndex(where: { $0.id == todoId }) else { return }
            var list = d.todos[idx].attachments ?? []
            list.removeAll { $0.id == attachmentId }
            d.todos[idx].attachments = list.isEmpty ? nil : list
            d.todos[idx].updatedAt = now
        }
    }

    /// 완료한 할 일 정리(삭제 표시). 미래 날짜의 완료 항목은 건드리지 않는다.
    func clearDoneTodos() {
        let now = SharedStore.nowMillis()
        let today = TodayNoteDate.todayISO()
        apply { d in
            for i in d.todos.indices where d.todos[i].done && !d.todos[i].deleted && d.todos[i].date <= today {
                d.todos[i].deleted = true
                d.todos[i].updatedAt = now
            }
        }
    }

    // MARK: 목표(카테고리)

    func saveCategory(id: String?, name: String, color: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let now = SharedStore.nowMillis()
        apply { d in
            if let id, let idx = d.categories.firstIndex(where: { $0.id == id }) {
                d.categories[idx].name = trimmed
                d.categories[idx].color = color
                d.categories[idx].updatedAt = now
            } else {
                let order = (d.categories.map { $0.order }.max() ?? -1) + 1
                let newId = "c_\(Int(now))_\(String(UUID().uuidString.prefix(4)).lowercased())"
                d.categories.append(TodoCategory(id: newId, name: trimmed, color: color, order: order, updatedAt: now, deleted: false))
            }
        }
    }

    func deleteCategory(id: String) {
        let now = SharedStore.nowMillis()
        apply { d in
            let remaining = d.categories.filter { !$0.deleted && $0.id != id }.sorted { $0.order < $1.order }
            guard let fallback = remaining.first else { return }
            for i in d.todos.indices where d.todos[i].catId == id && !d.todos[i].deleted {
                d.todos[i].catId = fallback.id
                d.todos[i].updatedAt = now
            }
            for i in d.routines.indices where d.routines[i].catId == id && !d.routines[i].deleted {
                d.routines[i].catId = fallback.id
                d.routines[i].updatedAt = now
            }
            if let idx = d.categories.firstIndex(where: { $0.id == id }) {
                d.categories[idx].deleted = true
                d.categories[idx].updatedAt = now
            }
        }
    }

    // MARK: 루틴

    func saveRoutine(id: String?, title: String, catId: String, days: [Int], time: String, active: Bool) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !days.isEmpty else { return }
        let now = SharedStore.nowMillis()
        apply { d in
            if let id, let idx = d.routines.firstIndex(where: { $0.id == id }) {
                d.routines[idx].title = trimmed
                d.routines[idx].catId = catId
                d.routines[idx].days = days.sorted()
                d.routines[idx].time = time
                d.routines[idx].active = active
                d.routines[idx].updatedAt = now
            } else {
                let newId = "r_\(Int(now))_\(String(UUID().uuidString.prefix(4)).lowercased())"
                d.routines.append(Routine(id: newId, catId: catId, title: trimmed, days: days.sorted(), time: time,
                                          active: active, createdAt: now, updatedAt: now, deleted: false))
            }
        }
    }

    func deleteRoutine(id: String) {
        let now = SharedStore.nowMillis()
        apply { d in
            guard let idx = d.routines.firstIndex(where: { $0.id == id }) else { return }
            d.routines[idx].deleted = true
            d.routines[idx].updatedAt = now
        }
    }

    // MARK: 일기

    func saveDiary(date: String, text: String, mood: String) {
        let now = SharedStore.nowMillis()
        apply { d in
            if let idx = d.diaries.firstIndex(where: { $0.date == date }) {
                d.diaries[idx].text = text
                d.diaries[idx].mood = mood
                d.diaries[idx].updatedAt = now
            } else {
                d.diaries.append(DiaryEntry(id: date, date: date, text: text, mood: mood, updatedAt: now))
            }
        }
    }

    // MARK: 설정

    func setFont(_ font: String) {
        let now = SharedStore.nowMillis()
        apply { d in
            d.settings.font = font
            d.settings.updatedAt = now
        }
    }
}
