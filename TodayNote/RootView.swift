import Foundation
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(SyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase
    @State private var launchHandled = false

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
            if sync.isShowingSyncScreen {
                SyncLoadingView()
                    .transition(.opacity)
                    .zIndex(10)
            }
            if let previewTitle = app.previewLoadingTitle {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                        Text("파일 여는 중...")
                            .font(app.font(13, .semibold))
                            .foregroundStyle(.white)
                        Text(previewTitle)
                            .font(app.font(11.5))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                    .background(TN.ink.opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .transition(.opacity)
                .zIndex(11)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: sync.isShowingSyncScreen)
        .animation(.easeOut(duration: 0.2), value: app.toastMessage)
        .animation(.easeInOut(duration: 0.2), value: app.previewLoadingTitle)
        .sheet(isPresented: $app.settingsOpen) {
            SettingsView()
        }
        .task {
            await runLaunchSync()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                guard launchHandled else { return }
                Task { await runForegroundSync() }
            case .background:
                sync.scheduleSync(reason: .background)
            default:
                break
            }
        }
    }

    // MARK: 로딩 화면 + 동기화

    /// 콜드 스타트: 동기화가 설정돼 있으면 로딩 화면 동안 동기화를 마치고 메인 화면을 연다.
    @MainActor
    private func runLaunchSync() async {
        let result = await sync.runLaunchSync()
        app.reloadFromDisk()
        launchHandled = true
        announce(result)
    }

    /// 포그라운드 복귀: 다른 기기·위젯 변경분을 로딩 오버레이 동안 맞춘다.
    @MainActor
    private func runForegroundSync() async {
        let result = await sync.runForegroundSyncIfNeeded()
        app.reloadFromDisk()
        announce(result)
    }

    @MainActor
    private func announce(_ result: LoadingSyncResult) {
        switch result {
        case .timedOut:
            app.showToast("동기화가 오래 걸려서 저장된 내용으로 보여요", duration: .seconds(2.6))
        case .failed:
            app.showToast("동기화에 실패해서 저장된 내용으로 보여요", duration: .seconds(2.6))
        case .success, .skipped:
            break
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
