import AppIntents
import Foundation

/// 위젯에서 할 일(또는 루틴)을 탭하면 실행되어 완료/완료 해제를 토글하고 위젯을 바로 새로 그린다.
/// 완료한 항목도 목록에 남아 빗금으로 표시되고, 다시 탭하면 완료가 풀린다.
struct CompleteTodoIntent: AppIntent {
    static var title: LocalizedStringResource = "할 일 완료 토글"
    static var description = IntentDescription("위젯에서 오늘 할 일을 탭해 완료 상태를 켜거나 끕니다.")
    static var isDiscoverable = false

    @Parameter(title: "할 일 ID")
    var todoId: String

    @Parameter(title: "날짜")
    var date: String

    @Parameter(title: "루틴 여부")
    var isRoutine: Bool

    init() {}

    init(todoId: String, date: String, isRoutine: Bool) {
        self.todoId = todoId
        self.date = date
        self.isRoutine = isRoutine
    }

    func perform() async throws -> some IntentResult {
        SharedStore.toggleItem(id: todoId, date: date, isRoutine: isRoutine)
        return .result()
    }
}
