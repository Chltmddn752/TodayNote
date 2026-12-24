import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 앱·위젯·App Intent이 함께 쓰는 저장소 (App Group UserDefaults + JSON 파일).
enum SharedStore {
    static let dataKey = "todaynote.data.v1"
    static let appGroupDefault = "group.com.seungwoo.todaynote"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? UserDefaults.standard
    }

    static func nowMillis() -> Double {
        (Date().timeIntervalSince1970 * 1000).rounded()
    }

    // MARK: 읽기 / 쓰기

    static func load() -> TodayNoteData {
        if let data = defaults.data(forKey: dataKey),
           let decoded = try? JSONDecoder().decode(TodayNoteData.self, from: data),
           !decoded.categories.isEmpty {
            return decoded
        }
        let seeded = seed()
        save(seeded, touch: false, reloadWidget: false)
        return seeded
    }

    static func save(_ input: TodayNoteData, touch: Bool = true, reloadWidget: Bool = true) {
        var data = input
        if touch { data.updatedAt = nowMillis() }
        if let encoded = try? JSONEncoder().encode(data) {
            defaults.set(encoded, forKey: dataKey)
            // 파일로도 한 벌 남겨 둔다(디버그·복구용).
            try? encoded.write(to: AppGroup.dataURL, options: .atomic)
        }
        if reloadWidget { reloadWidgets() }
    }

    /// 최신 저장값을 읽어 body로 고친 뒤 저장하고 고친 값을 돌려준다.
    /// 위젯이 먼저 완료 처리한 내용을 앱이 덮어쓰지 않도록 항상 디스크에서 다시 읽는다.
    @discardableResult
    static func update(_ body: (inout TodayNoteData) -> Void) -> TodayNoteData {
        var data = load()
        body(&data)
        data.updatedAt = nowMillis()
        save(data, touch: false, reloadWidget: true)
        return data
    }

    /// 동기화로 받아 온 결과를 그대로 반영한다(updatedAt은 서버·병합 결과를 유지).
    static func replace(with data: TodayNoteData) {
        save(data, touch: false, reloadWidget: true)
    }

    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: 위젯에서 완료 처리

    /// 위젯에서 항목을 탭했을 때 호출. 할 일이면 done = true, 루틴이면 그날의 체크를 true로 만든다.
    @discardableResult
    static func completeItem(id: String, date: String, isRoutine: Bool) -> Bool {
        let now = nowMillis()
        var changed = false
        let updated = update { d in
            if isRoutine {
                if let idx = d.routineChecks.firstIndex(where: { $0.routineId == id && $0.date == date }) {
                    if !d.routineChecks[idx].done {
                        d.routineChecks[idx].done = true
                        d.routineChecks[idx].updatedAt = now
                        changed = true
                    }
                } else {
                    d.routineChecks.append(RoutineCheck(id: "\(id)_\(date)", routineId: id, date: date, done: true, updatedAt: now))
                    changed = true
                }
            } else if let idx = d.todos.firstIndex(where: { $0.id == id }) {
                if !d.todos[idx].done {
                    d.todos[idx].done = true
                    d.todos[idx].updatedAt = now
                    changed = true
                }
            }
        }
        _ = updated
        reloadWidgets()
        return changed
    }

    // MARK: 병합 (마지막 수정 시각 기준)

    static func merge(local: TodayNoteData, remote: TodayNoteData) -> TodayNoteData {
        var out = local
        out.schemaVersion = max(local.schemaVersion, remote.schemaVersion)
        out.categories = mergeList(local.categories, remote.categories, id: \.id, updatedAt: \.updatedAt)
        out.todos = mergeList(local.todos, remote.todos, id: \.id, updatedAt: \.updatedAt)
        out.routines = mergeList(local.routines, remote.routines, id: \.id, updatedAt: \.updatedAt)
        out.routineChecks = mergeList(local.routineChecks, remote.routineChecks, id: \.id, updatedAt: \.updatedAt)
        out.diaries = mergeList(local.diaries, remote.diaries, id: \.id, updatedAt: \.updatedAt)
        out.settings = remote.settings.updatedAt > local.settings.updatedAt ? remote.settings : local.settings
        out.updatedAt = max(local.updatedAt, remote.updatedAt)
        return out
    }

    private static func mergeList<T>(_ a: [T], _ b: [T], id: KeyPath<T, String>, updatedAt: KeyPath<T, Double>) -> [T] {
        var map: [String: T] = [:]
        var order: [String] = []
        for item in a {
            let key = item[keyPath: id]
            if map[key] == nil { order.append(key) }
            map[key] = item
        }
        for item in b {
            let key = item[keyPath: id]
            if let existing = map[key] {
                if item[keyPath: updatedAt] > existing[keyPath: updatedAt] { map[key] = item }
            } else {
                order.append(key)
                map[key] = item
            }
        }
        return order.compactMap { map[$0] }
    }

    // MARK: 초기 시드 (미니앱 '오늘의 노트'의 실제 저장값, 최초 1회만)

    static func seed() -> TodayNoteData {
        let base = 1_798_119_613_084.0

        let categories: [TodoCategory] = [
            TodoCategory(id: "ko", name: "국어", color: "#ff64c8", order: 0, updatedAt: base, deleted: false),
            TodoCategory(id: "en", name: "영어", color: "#62aef0", order: 1, updatedAt: base, deleted: false),
            TodoCategory(id: "ma", name: "수학", color: "#dd5b00", order: 2, updatedAt: base, deleted: false),
            TodoCategory(id: "sc", name: "과학", color: "#2a9d99", order: 3, updatedAt: base, deleted: false),
            TodoCategory(id: "rv", name: "복습 · 생활", color: "#9b72cf", order: 4, updatedAt: base, deleted: false),
            TodoCategory(id: "c_my1mi9t0_vfw0", name: "나", color: "#1aae39", order: 5, updatedAt: base + 290, deleted: false)
        ]

        // (id, catId, date, title, memo, time, done) — 사용자 테스트 입력(나낭/ㅌ어ㅓㅌ/너엉)은 제외
        let rows: [(String, String, String, String, String, String, Bool)] = [
            ("ko_lit_1", "ko", "2026-12-23", "문학 책 ~5장 읽기", "12/25(금) 마감", "", false),
            ("ko_gr_1", "ko", "2026-12-23", "문법책[1] p18~21, 24~25, 28~39 (18쪽)", "12/25(금) 마감", "", false),
            ("en_voca_5", "en", "2026-12-23", "해커스 보카 Day 5 암기", "12/27(일) 마감", "", false),
            ("ko_lit_2", "ko", "2026-12-24", "문학 책 6~10장 읽기", "12/25(금) 마감 · 국어 끝", "", true),
            ("ko_gr_2", "ko", "2026-12-24", "문법책[2] p151~177 (27쪽)", "12/25(금) 마감 · 국어 끝", "", true),
            ("ma_log_1", "ma", "2026-12-24", "로그함수 프린트 1", "12/26(토) 마감", "22:55", true),
            ("en_voca_6", "en", "2026-12-24", "해커스 보카 Day 6 암기", "12/27(일) 마감", "", true),
            ("ma_log_2", "ma", "2026-12-25", "로그함수 프린트 2", "12/26(토) 마감 · 로그함수 끝", "", false),
            ("en_voca_7", "en", "2026-12-25", "해커스 보카 Day 7 암기", "12/27(일) 마감", "", true),
            ("en_peak_1", "en", "2026-12-25", "'더피크' 교재 p36~41 (6쪽)", "12/27(일) 마감", "", true),
            ("en_dr_1", "en", "2026-12-25", "'Deep Reading' 미니 모의고사 1회차", "12/27(일) 마감", "", false),
            ("sc_con_1", "sc", "2026-12-25", "화학 변화 개념 p241~265 (25쪽)", "12/27(일) 마감", "", false),
            ("sc_wb_1", "sc", "2026-12-25", "화학 변화 문제집 p156~165 (10쪽)", "12/27(일) 마감", "", false),
            ("en_voca_8", "en", "2026-12-26", "해커스 보카 Day 8 암기", "12/27(일) 마감 · 영어 끝", "", false),
            ("en_peak_2", "en", "2026-12-26", "'더피크' 교재 p42~47 (6쪽)", "12/27(일) 마감 · 영어 끝", "", false),
            ("en_dr_2", "en", "2026-12-26", "'Deep Reading' 미니 모의고사 2회차", "12/27(일) 마감 · 영어 끝", "", false),
            ("sc_con_2", "sc", "2026-12-26", "화학 변화 개념 p266~285 (20쪽)", "12/27(일) 마감 · 과학 끝", "", false),
            ("sc_wb_2", "sc", "2026-12-26", "화학 변화 문제집 p166~182 (17쪽)", "12/27(일) 마감 · 과학 끝", "", false),
            ("ma_ps_1", "ma", "2026-12-27", "확통 5일차 프린트", "12/30(수) 마감 · 확통 끝", "", false),
            ("ma_ps_2", "ma", "2026-12-27", "자이스토리 확통 1등급 부분 전체", "12/30(수) 마감 · 확통 끝", "", false),
            ("rv_all", "rv", "2026-12-27", "해커스 보카 Day 5~8 총복습 및 밀린 오답", "전체 마무리", "", false)
        ]

        var todos: [TodoItem] = []
        for (i, row) in rows.enumerated() {
            let created = base + Double(i)
            todos.append(TodoItem(id: row.0, catId: row.1, date: row.2, title: row.3, memo: row.4, time: row.5,
                                  done: row.6, createdAt: created, updatedAt: row.6 ? base + 200 : created, deleted: false))
        }

        let routines: [Routine] = [
            Routine(id: "r_voca", catId: "en", title: "영단어 10분 복습", days: [1, 2, 3, 4, 5, 6, 0], time: "",
                    active: true, createdAt: base + 120, updatedAt: base + 120, deleted: false),
            Routine(id: "r_wrong", catId: "rv", title: "오늘 틀린 문제 한 번 더 보기", days: [1, 2, 3, 4, 5], time: "",
                    active: true, createdAt: base + 121, updatedAt: base + 121, deleted: false)
        ]

        let routineChecks: [RoutineCheck] = [
            RoutineCheck(id: "r_voca_2026-12-24", routineId: "r_voca", date: "2026-12-24", done: true, updatedAt: base + 250),
            RoutineCheck(id: "r_wrong_2026-12-24", routineId: "r_wrong", date: "2026-12-24", done: true, updatedAt: base + 260)
        ]

        return TodayNoteData(
            schemaVersion: 1,
            categories: categories,
            todos: todos,
            routines: routines,
            routineChecks: routineChecks,
            diaries: [],
            settings: AppSettings(font: "jua", updatedAt: base),
            updatedAt: base + 300
        )
    }
}
