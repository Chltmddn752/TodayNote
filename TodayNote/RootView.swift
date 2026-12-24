import Foundation
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(SyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var app = app
        ZStack(alignment: .top) {
            TN.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                if app.searchOpen { searchBar }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomBar
            }
            if let message = app.toastMessage {
                Text(message)
                    .font(app.font(13, .semibold))
                    .foregroundStyle(TN.bg)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(TN.ink.opacity(0.92), in: Capsule())
                    .padding(.top, 56)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: app.toastMessage)
        .sheet(isPresented: $app.settingsOpen) {
            SettingsView()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                app.reloadFromDisk()
                sync.scheduleSync(reason: .foreground)
            case .background:
                sync.scheduleSync(reason: .background)
            default:
                break
            }
        }
    }

    // MARK: 상단 슬림 바

    private var topBar: some View {
        HStack(spacing: 2) {
            Text(app.selectedTab == .todo ? "오늘의 노트" : app.selectedTab.title)
                .font(app.font(16, .bold))
                .foregroundStyle(TN.ink)
            Spacer()
            Button {
                app.goToday()
                Haptic.light()
            } label: {
                Text("오늘")
                    .font(app.font(13, .semibold))
                    .foregroundStyle(TN.muted)
                    .padding(.horizontal, 8)
                    .frame(height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                app.toggleSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(app.searchOpen ? TN.ink : TN.ink2)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("검색")

            Button {
                app.settingsOpen = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(TN.ink2)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("설정")
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
    }

    private var searchBar: some View {
        @Bindable var app = app
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(TN.faint)
            TextField("할 일이나 메모 검색...", text: $app.searchQuery)
                .font(app.font(14))
                .foregroundStyle(TN.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !app.searchQuery.isEmpty {
                Button {
                    app.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(TN.faint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(TN.lineStrong, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: 본문

    @ViewBuilder
    private var content: some View {
        switch app.selectedTab {
        case .todo:
            TodoTabView()
        case .routine:
            RoutineTabView()
        case .diary:
            DiaryTabView()
        case .stats:
            StatsTabView()
        }
    }

    // MARK: 하단 4탭 바 (1px 구분선)

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(TN.line)
                .frame(height: 1)
            HStack(spacing: 0) {
                ForEach(TNTab.allCases, id: \.self) { tab in
                    Button {
                        app.selectedTab = tab
                        Haptic.light()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: app.selectedTab == tab ? tab.iconFilled : tab.icon)
                                .font(.system(size: 19, weight: .medium))
                            Text(tab.title)
                                .font(app.font(11, .semibold))
                        }
                        .foregroundStyle(app.selectedTab == tab ? TN.ink : TN.faint)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(TN.bg)
        }
        .background(TN.bg.ignoresSafeArea(edges: .bottom))
    }
}
