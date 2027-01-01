import Foundation

// MARK: - 날짜 도우미 (Shared)

enum TodayNoteDate {
    static func isoString(from date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    static func todayISO() -> String { isoString(from: Date()) }

    static func date(fromISO iso: String) -> Date {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return Date() }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        return Calendar.current.date(from: comps) ?? Date()
    }

    static func addDays(_ iso: String, _ days: Int) -> String {
        let d = date(fromISO: iso)
        let next = Calendar.current.date(byAdding: .day, value: days, to: d) ?? d
        return isoString(from: next)
    }

    static func addMonths(_ iso: String, _ months: Int) -> String {
        let d = date(fromISO: iso)
        let next = Calendar.current.date(byAdding: .month, value: months, to: d) ?? d
        return isoString(from: next)
    }

    /// 0 = 일요일 ... 6 = 토요일
    static func weekdayIndex(_ iso: String) -> Int {
        Calendar.current.component(.weekday, from: date(fromISO: iso)) - 1
    }

    static let weekdayNames = ["일", "월", "화", "수", "목", "금", "토"]

    static func yearMonth(_ iso: String) -> (year: Int, month: Int, day: Int) {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date(fromISO: iso))
        return (comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    static func displayDate(_ iso: String) -> String {
        let ym = yearMonth(iso)
        let dow = weekdayIndex(iso)
        return "\(ym.month)월 \(ym.day)일 (\(weekdayNames[dow]))"
    }

    static func shortDate(_ iso: String) -> String {
        let ym = yearMonth(iso)
        return "\(ym.month)/\(ym.day)"
    }

    static func nextMidnight(after date: Date = Date()) -> Date {
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        return cal.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(86_400)
    }
}

// MARK: - 모델

struct TodoCategory: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var color: String
    var order: Int
    var updatedAt: Double
    var deleted: Bool

    enum CodingKeys: String, CodingKey { case id, name, color, order, updatedAt, deleted }

    init(id: String, name: String, color: String, order: Int, updatedAt: Double = 0, deleted: Bool = false) {
        self.id = id
        self.name = name
        self.color = color
        self.order = order
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "#4ea1f7"
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }
}

/// 할 일에 붙이는 비공개 첨부 파일 메타데이터(원본 바이트는 today-note-sync의 인증된 파일 API에 있음).
struct TodoAttachment: Codable, Identifiable, Hashable {
    var id: String
    var filename: String
    var mimeType: String
    var size: Int
    var uploadedAt: Double
    var chunkCount: Int?

    enum CodingKeys: String, CodingKey { case id, filename, mimeType, size, uploadedAt, chunkCount }

    init(id: String, filename: String, mimeType: String, size: Int, uploadedAt: Double = 0, chunkCount: Int? = nil) {
        self.id = id
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        self.uploadedAt = uploadedAt
        self.chunkCount = chunkCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? "파일"
        mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType) ?? "application/octet-stream"
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        uploadedAt = try c.decodeIfPresent(Double.self, forKey: .uploadedAt) ?? 0
        chunkCount = try c.decodeIfPresent(Int.self, forKey: .chunkCount)
    }

    var isImage: Bool { mimeType.lowercased().hasPrefix("image/") }
}

struct TodoItem: Codable, Identifiable, Hashable {
    var id: String
    var catId: String
    var date: String
    var title: String
    var memo: String
    var time: String
    var done: Bool
    var createdAt: Double
    var updatedAt: Double
    var deleted: Bool
    /// 첨부 파일 목록. 기존 서버 데이터에는 이 필드가 없어도 에러 없이 디코딩된다(옵셔널).
    var attachments: [TodoAttachment]?

    enum CodingKeys: String, CodingKey { case id, catId, date, title, memo, time, done, createdAt, updatedAt, deleted, attachments }

    init(id: String, catId: String, date: String, title: String, memo: String = "", time: String = "", done: Bool = false,
         createdAt: Double = 0, updatedAt: Double = 0, deleted: Bool = false, attachments: [TodoAttachment]? = nil) {
        self.id = id
        self.catId = catId
        self.date = date
        self.title = title
        self.memo = memo
        self.time = time
        self.done = done
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deleted = deleted
        self.attachments = attachments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        catId = try c.decodeIfPresent(String.self, forKey: .catId) ?? ""
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? TodayNoteDate.todayISO()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
        time = try c.decodeIfPresent(String.self, forKey: .time) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? createdAt
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
        attachments = try c.decodeIfPresent([TodoAttachment].self, forKey: .attachments)
    }
}

struct Routine: Codable, Identifiable, Hashable {
    var id: String
    var catId: String
    var title: String
    var days: [Int]
    var time: String
    var active: Bool
    var createdAt: Double
    var updatedAt: Double
    var deleted: Bool

    enum CodingKeys: String, CodingKey { case id, catId, title, days, time, active, createdAt, updatedAt, deleted }

    init(id: String, catId: String, title: String, days: [Int], time: String = "", active: Bool = true,
         createdAt: Double = 0, updatedAt: Double = 0, deleted: Bool = false) {
        self.id = id
        self.catId = catId
        self.title = title
        self.days = days
        self.time = time
        self.active = active
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        catId = try c.decodeIfPresent(String.self, forKey: .catId) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        days = try c.decodeIfPresent([Int].self, forKey: .days) ?? []
        time = try c.decodeIfPresent(String.self, forKey: .time) ?? ""
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? true
        createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? createdAt
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }
}

struct RoutineCheck: Codable, Identifiable, Hashable {
    var id: String

    enum CodingKeys: String, CodingKey { case id, routineId, date, done, updatedAt }
    var routineId: String
    var date: String
    var done: Bool
    var updatedAt: Double

    init(id: String, routineId: String, date: String, done: Bool, updatedAt: Double = 0) {
        self.id = id
        self.routineId = routineId
        self.date = date
        self.done = done
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        routineId = try c.decodeIfPresent(String.self, forKey: .routineId) ?? ""
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }
}

struct DiaryEntry: Codable, Identifiable, Hashable {
    var id: String

    enum CodingKeys: String, CodingKey { case id, date, text, mood, updatedAt }
    var date: String
    var text: String
    var mood: String
    var updatedAt: Double

    init(id: String, date: String, text: String, mood: String, updatedAt: Double = 0) {
        self.id = id
        self.date = date
        self.text = text
        self.mood = mood
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = try c.decodeIfPresent(String.self, forKey: .id)
        let decodedDate = try c.decodeIfPresent(String.self, forKey: .date)
        id = decodedId ?? decodedDate ?? ""
        date = decodedDate ?? decodedId ?? id
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        mood = try c.decodeIfPresent(String.self, forKey: .mood) ?? ""
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }

    var isMeaningful: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !mood.isEmpty
    }
}

struct AppSettings: Codable, Hashable {
    var font: String
    var updatedAt: Double

    enum CodingKeys: String, CodingKey { case font, updatedAt }

    init(font: String = "jua", updatedAt: Double = 0) {
        self.font = font
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        font = try c.decodeIfPresent(String.self, forKey: .font) ?? "jua"
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }
}

struct TodayNoteData: Codable, Equatable {
    var schemaVersion: Int
    var categories: [TodoCategory]
    var todos: [TodoItem]
    var routines: [Routine]
    var routineChecks: [RoutineCheck]
    var diaries: [DiaryEntry]
    var settings: AppSettings
    var updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case schemaVersion, categories, todos, routines, routineChecks, diaries, settings, updatedAt
    }

    init(schemaVersion: Int = 1, categories: [TodoCategory] = [], todos: [TodoItem] = [], routines: [Routine] = [],
         routineChecks: [RoutineCheck] = [], diaries: [DiaryEntry] = [], settings: AppSettings = AppSettings(),
         updatedAt: Double = 0) {
        self.schemaVersion = schemaVersion
        self.categories = categories
        self.todos = todos
        self.routines = routines
        self.routineChecks = routineChecks
        self.diaries = diaries
        self.settings = settings
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        categories = try c.decodeIfPresent([TodoCategory].self, forKey: .categories) ?? []
        todos = try c.decodeIfPresent([TodoItem].self, forKey: .todos) ?? []
        routines = try c.decodeIfPresent([Routine].self, forKey: .routines) ?? []
        routineChecks = try c.decodeIfPresent([RoutineCheck].self, forKey: .routineChecks) ?? []
        diaries = try c.decodeIfPresent([DiaryEntry].self, forKey: .diaries) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }
}

// MARK: - 하루 목록 (할 일 + 루틴)

struct DayItem: Identifiable, Hashable {
    let id: String
    let title: String
    let catId: String
    let time: String
    let memo: String
    let done: Bool
    let isRoutine: Bool
    let createdAt: Double
    let attachments: [TodoAttachment]
}

extension TodayNoteData {
    var activeCategories: [TodoCategory] {
        categories.filter { !$0.deleted }.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.name < $1.name
        }
    }

    func category(_ id: String) -> TodoCategory? {
        categories.first(where: { $0.id == id && !$0.deleted })
    }

    func colorHex(for catId: String) -> String {
        category(catId)?.color ?? "#4ea1f7"
    }

    func items(on iso: String) -> [DayItem] {
        let dow = TodayNoteDate.weekdayIndex(iso)
        var list: [DayItem] = []
        for t in todos where !t.deleted && t.date == iso {
            list.append(DayItem(id: t.id, title: t.title, catId: t.catId, time: t.time, memo: t.memo,
                                done: t.done, isRoutine: false, createdAt: t.createdAt, attachments: t.attachments ?? []))
        }
        for r in routines where !r.deleted && r.active && r.days.contains(dow) {
            let checkId = "\(r.id)_\(iso)"
            let done = routineChecks.first(where: { $0.id == checkId || ($0.routineId == r.id && $0.date == iso) })?.done ?? false
            list.append(DayItem(id: r.id, title: r.title, catId: r.catId, time: r.time, memo: "",
                                done: done, isRoutine: true, createdAt: r.createdAt, attachments: []))
        }
        list.sort { a, b in
            let ta = a.time.isEmpty ? "99:99" : a.time
            let tb = b.time.isEmpty ? "99:99" : b.time
            if ta != tb { return ta < tb }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
        return list
    }

    var remainingToday: [DayItem] {
        items(on: TodayNoteDate.todayISO()).filter { !$0.done }
    }
}
