import Foundation
import SwiftUI

@main
struct TodayNoteApp: App {
    @State private var app = AppState.shared
    @State private var sync = SyncService.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(sync)
                .onOpenURL { url in
                    if url.scheme == "todaynote" {
                        app.selectedTab = .todo
                        app.goToday()
                    }
                }
        }
    }
}
