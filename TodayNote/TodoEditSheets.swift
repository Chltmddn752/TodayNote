import Foundation
import SwiftUI

struct TodoEditSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let todo: TodoItem

    @State private var title: String
    @State private var catId: String
    @State private var dateDate: Date
    @State private var hasTime: Bool
    @State private var timeDate: Date
    @State private var memo: String

    init(todo: TodoItem) {
        self.todo = todo
        _title = State(initialValue: todo.title)
        _catId = State(initialValue: todo.catId)
        _dateDate = State(initialValue: TodayNoteDate.date(fromISO: todo.date))
        _hasTime = State(initialValue: !todo.time.isEmpty)
        _timeDate = State(initialValue: Self.parseTime(todo.time))
        _memo = State(initialValue: todo.memo)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TNSheetHeader(title: "할 일 수정", onClose: { dismiss() })

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "제목")
                    TextField("할 일 제목", text: $title)
                        .font(app.font(15))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "목표")
                    categoryChips
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "날짜")
                    HStack(spacing: 8) {
                        DatePicker("날짜", selection: $dateDate, displayedComponents: .date)
                            .labelsHidden()
                            .environment(\.locale, Locale(identifier: "ko_KR"))
                        Spacer(minLength: 0)
                        Button("내일로 미루기") {
                            dateDate = Calendar.current.date(byAdding: .day, value: 1, to: dateDate) ?? dateDate
                            Haptic.light()
                        }
                        .buttonStyle(TNGhostButtonStyle())
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TNFieldLabel(text: "시간")
                        Spacer()
                        Toggle("", isOn: $hasTime)
                            .labelsHidden()
                            .tint(TN.primary)
                    }
                    if hasTime {
                        DatePicker("시간", selection: $timeDate, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .environment(\.locale, Locale(identifier: "ko_KR"))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "메모")
                    TextField("메모 (예: 12/27(일) 마감)", text: $memo)
                        .font(app.font(14))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                HStack {
                    Button("삭제") {
                        app.deleteTodo(id: todo.id)
                        Haptic.medium()
                        dismiss()
                    }
                    .font(app.font(14, .bold))
                    .foregroundStyle(TN.danger)
                    .padding(.horizontal, 8)
                    .frame(height: 38)

                    Spacer()

                    Button("저장") { save() }
                        .buttonStyle(TNPrimaryButtonStyle())
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .background(TN.bg)
        .presentationBackground(TN.bg)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(app.data.activeCategories) { cat in
                    let selected = cat.id == catId
                    Button {
                        catId = cat.id
                        Haptic.light()
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: cat.color)).frame(width: 7, height: 7)
                            Text(cat.name)
                                .font(app.font(12.5, selected ? .bold : .medium))
                                .foregroundStyle(selected ? TN.ink : TN.muted)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(selected ? TN.bgSoft : Color.clear, in: Capsule())
                        .overlay(Capsule().stroke(selected ? TN.ink.opacity(0.5) : TN.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let iso = TodayNoteDate.isoString(from: dateDate)
        let time = hasTime ? Self.timeString(timeDate) : ""
        app.updateTodo(id: todo.id, title: trimmed, memo: memo, time: time, catId: catId, date: iso)
        Haptic.success()
        dismiss()
    }

    static func parseTime(_ value: String) -> Date {
        let parts = value.split(separator: ":").compactMap { Int($0) }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = parts.count >= 1 ? parts[0] : 9
        comps.minute = parts.count >= 2 ? parts[1] : 0
        return cal.date(from: comps) ?? Date()
    }

    static func timeString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

struct CategoryEditSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let category: TodoCategory?

    @State private var name: String
    @State private var color: String

    init(category: TodoCategory?) {
        self.category = category
        _name = State(initialValue: category?.name ?? "")
        _color = State(initialValue: category?.color ?? "#ff64c8")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TNSheetHeader(title: category == nil ? "새 목표" : "목표 수정", onClose: { dismiss() })

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "이름")
                    TextField("예: 독서, 운동", text: $name)
                        .font(app.font(15))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                VStack(alignment: .leading, spacing: 8) {
                    TNFieldLabel(text: "색상")
                    HStack(spacing: 10) {
                        ForEach(AppState.categoryPalette, id: \.self) { hex in
                            Button {
                                color = hex
                                Haptic.light()
                            } label: {
                                ZStack {
                                    Circle().fill(Color(hex: hex)).frame(width: 30, height: 30)
                                    if color == hex {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .heavy))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }

                HStack {
                    if let category, app.data.activeCategories.count > 1 {
                        Button("삭제") {
                            app.deleteCategory(id: category.id)
                            Haptic.medium()
                            dismiss()
                        }
                        .font(app.font(14, .bold))
                        .foregroundStyle(TN.danger)
                        .padding(.horizontal, 8)
                        .frame(height: 38)
                    }
                    Spacer()
                    Button("저장") { save() }
                        .buttonStyle(TNPrimaryButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .background(TN.bg)
        .presentationBackground(TN.bg)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        app.saveCategory(id: category?.id, name: trimmed, color: color)
        Haptic.success()
        dismiss()
    }
}
