import Foundation
import SwiftUI

struct DiaryTabView: View {
    @Environment(AppState.self) private var app

    @State private var draft = ""
    @State private var mood = ""
    @State private var loadedDate = ""

    private struct Mood: Identifiable {
        let id: String
        let emoji: String
    }

    private let moods: [Mood] = [
        Mood(id: "great", emoji: "😄"),
        Mood(id: "good", emoji: "🙂"),
        Mood(id: "ok", emoji: "😐"),
        Mood(id: "tired", emoji: "😮‍💨"),
        Mood(id: "bad", emoji: "😔")
    ]

    private var currentEntry: DiaryEntry? {
        app.data.diaries.first(where: { $0.date == app.selectedDate })
    }

    private var recentEntries: [DiaryEntry] {
        app.data.diaries
            .filter { $0.isMeaningful }
            .sorted { $0.date > $1.date }
            .prefix(12)
            .map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 12)
                moodStrip
                    .padding(.bottom, 10)
                editor
                    .padding(.bottom, 8)
                statusRow
                    .padding(.bottom, 18)
                if !recentEntries.isEmpty {
                    Text("최근 기록")
                        .font(app.font(12.5, .semibold))
                        .foregroundStyle(TN.muted)
                        .padding(.bottom, 4)
                    VStack(spacing: 0) {
                        ForEach(recentEntries) { entry in
                            recentRow(entry)
                        }
                    }
                }
                Color.clear.frame(height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TN.bg)
        .onAppear { loadCurrent() }
        .onChange(of: app.selectedDate) { _, _ in loadCurrent() }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text(TodayNoteDate.displayDate(app.selectedDate))
                .font(app.font(18, .bold))
                .foregroundStyle(TN.ink)
                .contentTransition(.numericText())
            Spacer()
            Button { app.shiftDate(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TN.muted)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { app.shiftDate(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TN.muted)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var moodStrip: some View {
        HStack(spacing: 6) {
            ForEach(moods) { item in
                let on = mood == item.id
                Button {
                    mood = on ? "" : item.id
                    Haptic.light()
                    save(silent: true)
                } label: {
                    Text(item.emoji)
                        .font(.system(size: 21))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(on ? TN.bg : TN.bgSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(on ? TN.ink : Color.clear, lineWidth: 1.5)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if draft.isEmpty {
                Text("오늘 있었던 일이나 짧은 메모를 남겨 보세요.")
                    .font(app.font(14))
                    .foregroundStyle(TN.faint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $draft)
                .font(app.font(14.5))
                .foregroundStyle(TN.ink)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .frame(minHeight: 156)
        }
        .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(TN.line, lineWidth: 1))
    }

    private var statusRow: some View {
        HStack {
            Text(currentEntry?.isMeaningful == true ? "저장됨" : "기록 없음")
                .font(app.font(12))
                .foregroundStyle(TN.faint)
            Spacer()
            Button("저장") {
                save(silent: false)
            }
            .buttonStyle(TNPrimaryButtonStyle())
        }
    }

    private func recentRow(_ entry: DiaryEntry) -> some View {
        let emoji = moods.first(where: { $0.id == entry.mood })?.emoji ?? ""
        return VStack(spacing: 0) {
            Button {
                app.selectedDate = entry.date
                app.shiftDate(0)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TodayNoteDate.displayDate(entry.date))
                            .font(app.font(13, .bold))
                            .foregroundStyle(TN.ink)
                        Text(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "(기분 기록)" : entry.text)
                            .font(app.font(13))
                            .foregroundStyle(TN.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !emoji.isEmpty {
                        Text(emoji).font(.system(size: 18))
                    }
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(TN.line).frame(height: 1)
        }
    }

    private func loadCurrent() {
        let entry = app.data.diaries.first(where: { $0.date == app.selectedDate })
        draft = entry?.text ?? ""
        mood = entry?.mood ?? ""
        loadedDate = app.selectedDate
    }

    private func save(silent: Bool) {
        app.saveDiary(date: app.selectedDate, text: draft, mood: mood)
        if !silent {
            Haptic.success()
            app.showToast("일기를 저장했어요")
        }
    }
}
