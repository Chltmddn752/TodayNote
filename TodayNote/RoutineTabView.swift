import Foundation
import SwiftUI

struct RoutineTabView: View {
    @Environment(AppState.self) private var app
    @State private var sheet: RoutineSheetTarget?

    private struct RoutineSheetTarget: Identifiable {
        let id = UUID()
        let routine: Routine?
    }

    private var routines: [Routine] {
        app.data.routines.filter { !$0.deleted }.sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("루틴")
                        .font(app.font(18, .bold))
                        .foregroundStyle(TN.ink)
                    Spacer()
                    Button("+ 추가") {
                        sheet = RoutineSheetTarget(routine: nil)
                    }
                    .buttonStyle(TNPrimaryButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 14)

                if routines.isEmpty {
                    Text("반복할 루틴을 추가해 보세요.")
                        .font(app.font(13.5))
                        .foregroundStyle(TN.faint)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 36)
                } else {
                    VStack(spacing: 0) {
                        ForEach(routines) { routine in
                            routineRow(routine)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                Color.clear.frame(height: 24)
            }
        }
        .background(TN.bg)
        .sheet(item: $sheet) { target in
            RoutineEditSheet(routine: target.routine)
        }
    }

    private func routineRow(_ routine: Routine) -> some View {
        let cat = app.data.category(routine.catId)
        let color = Color(hex: cat?.color ?? "#62aef0")
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(routine.title)
                            .font(app.font(14.5, .bold))
                            .foregroundStyle(TN.ink)
                        if !routine.active {
                            Text("쉬는 중")
                                .font(app.font(11, .medium))
                                .foregroundStyle(TN.faint)
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { dow in
                            let on = routine.days.contains(dow)
                            Text(TodayNoteDate.weekdayNames[dow])
                                .font(app.font(11, .semibold))
                                .foregroundStyle(on ? TN.primary : TN.faint)
                                .frame(width: 22, height: 22)
                                .background(on ? TN.primary.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("수정") {
                    sheet = RoutineSheetTarget(routine: routine)
                }
                .buttonStyle(TNGhostButtonStyle())
            }
            .padding(.vertical, 12)
            Rectangle().fill(TN.line).frame(height: 1)
        }
    }
}

struct RoutineEditSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let routine: Routine?

    @State private var title: String
    @State private var catId: String
    @State private var days: Set<Int>
    @State private var active: Bool

    init(routine: Routine?) {
        self.routine = routine
        _title = State(initialValue: routine?.title ?? "")
        _catId = State(initialValue: routine?.catId ?? "")
        _days = State(initialValue: Set(routine?.days ?? [1, 2, 3, 4, 5]))
        _active = State(initialValue: routine?.active ?? true)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TNSheetHeader(title: routine == nil ? "새 루틴" : "루틴 수정", onClose: { dismiss() })

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "이름")
                    TextField("예: 영단어 10분", text: $title)
                        .font(app.font(15))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "목표")
                    categoryChips
                }

                VStack(alignment: .leading, spacing: 8) {
                    TNFieldLabel(text: "요일")
                    HStack(spacing: 6) {
                        ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { dow in
                            let on = days.contains(dow)
                            Button {
                                if on { days.remove(dow) } else { days.insert(dow) }
                                Haptic.light()
                            } label: {
                                Text(TodayNoteDate.weekdayNames[dow])
                                    .font(app.font(12.5, on ? .bold : .medium))
                                    .foregroundStyle(on ? TN.primary : TN.muted)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(on ? TN.primary.opacity(0.12) : TN.bgSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Toggle(isOn: $active) {
                    Text("계속 사용")
                        .font(app.font(13.5, .medium))
                        .foregroundStyle(TN.ink)
                }
                .tint(TN.primary)

                HStack {
                    if let routine {
                        Button("삭제") {
                            app.deleteRoutine(id: routine.id)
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
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || days.isEmpty)
                        .opacity((title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || days.isEmpty) ? 0.5 : 1)
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .background(TN.bg)
        .presentationBackground(TN.bg)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if catId.isEmpty {
                catId = app.data.activeCategories.first?.id ?? ""
            }
        }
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
        guard !trimmed.isEmpty, !days.isEmpty else { return }
        app.saveRoutine(id: routine?.id, title: trimmed, catId: catId, days: Array(days),
                        time: routine?.time ?? "", active: active)
        Haptic.success()
        dismiss()
    }
}
