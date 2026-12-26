import Foundation
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(SyncService.self) private var sync
    @Environment(\.dismiss) private var dismiss

    @State private var tokenDraft = ""
    @State private var showGoogle = false

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TNSheetHeader(title: "설정", onClose: { dismiss() })
                fontSection
                syncSection
                googleSection
                diagnosticsSection
                Color.clear.frame(height: 12)
            }
            .padding(18)
        }
        .background(TN.bg)
        .presentationBackground(TN.bg)
        .presentationDragIndicator(.visible)
    }

    // MARK: 글꼴

    @ViewBuilder
    private var fontSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("글꼴")
            HStack(spacing: 8) {
                fontButton(title: "둥근체 (Jua)", font: "jua")
                fontButton(title: "기본 (시스템)", font: "system")
            }
            Text("오늘의 할 일을 하나씩 적어 보세요.")
                .font(app.font(14))
                .foregroundStyle(TN.ink)
                .padding(.top, 2)
        }
    }

    private func fontButton(title: String, font: String) -> some View {
        let selected = app.data.settings.font == font
        return Button {
            app.setFont(font)
            Haptic.light()
        } label: {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(selected ? Color.white : TN.ink2)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(selected ? TN.primary : TN.bgSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 동기화

    @ViewBuilder
    private var syncSection: some View {
        @Bindable var sync = sync
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("동기화 (iPhone ↔ iPad)")

            VStack(alignment: .leading, spacing: 6) {
                TNFieldLabel(text: "동기화 서버 (Cloudflare Worker)")
                TextField("https://today-note-sync.….workers.dev", text: $sync.serverURL)
                    .font(app.font(13.5))
                    .foregroundStyle(TN.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .tnInput()
                    .onSubmit {
                        sync.serverURL = sync.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                TNFieldLabel(text: "동기화 코드")
                SecureField(sync.hasToken ? "저장됨 · 바꾸려면 새 코드를 입력" : "금고의 TODAY_NOTE_SYNC_TOKEN 값을 붙여넣으세요", text: $tokenDraft)
                    .font(app.font(13.5))
                    .foregroundStyle(TN.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .tnInput()
                    .submitLabel(.done)
                    .onSubmit { saveToken() }
                HStack(spacing: 10) {
                    Button("코드 저장") { saveToken() }
                        .buttonStyle(TNPrimaryButtonStyle())
                        .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                    if sync.hasToken {
                        Button("코드 지우기") {
                            sync.clearToken()
                            tokenDraft = ""
                            app.showToast("동기화 코드를 지웠어요")
                        }
                        .buttonStyle(TNGhostButtonStyle())
                    }
                }
            }

            Toggle(isOn: $sync.autoSyncEnabled) {
                Text("자동 동기화")
                    .font(app.font(13.5, .medium))
                    .foregroundStyle(TN.ink)
            }
            .tint(TN.primary)

            Button {
                Task {
                    let ok = await sync.syncNow(manual: true)
                    if ok {
                        Haptic.success()
                        app.showToast("동기화했어요")
                    } else {
                        Haptic.medium()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if sync.isSyncing {
                        ProgressView().tint(TN.primary)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(sync.isSyncing ? "동기화 중..." : "지금 동기화")
                    Spacer()
                    if let last = sync.lastSyncAt, !sync.isSyncing {
                        Text(relativeTime(last))
                            .font(app.font(12))
                            .foregroundStyle(TN.faint)
                    }
                }
                .font(app.font(13.5, .semibold))
                .foregroundStyle(TN.ink)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(sync.isSyncing)

            if let error = sync.lastSyncError {
                Text("마지막 동기화 실패: \(error)")
                    .font(app.font(12))
                    .foregroundStyle(TN.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let last = sync.lastSyncAt {
                Text("마지막 동기화: \(fullDate(last))")
                    .font(app.font(12))
                    .foregroundStyle(TN.muted)
            }

            infoRow("연결 상태", sync.statusLabel, valueColor: sync.isConfigured ? TN.ink : TN.muted)
            footnote("동기화 코드는 서버 Worker 시크릿(SYNC_TOKEN)과 같은 값이에요. 토큰은 이 기기에만 저장되고(키체인, 코드에 없음) 서버 주소는 미리 채워져 있어요. 할 일·루틴·일기·통계가 바뀌거나 앱을 열 때 아이폰과 아이패드가 자동으로 서로 맞춰요. 앱을 열거나 다시 돌아오면 동기화가 끝날 때까지 로딩 화면이 먼저 보이고, 연결에 실패하면 저장된 내용으로 바로 열어요. 두 기기에 같은 코드만 넣으면 돼요.")
        }
    }

    // MARK: Google 로그인 (선택)

    @ViewBuilder
    private var googleSection: some View {
        @Bindable var sync = sync
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showGoogle.toggle() }
            } label: {
                HStack {
                    sectionTitle("Google 로그인 (선택)")
                    Spacer()
                    Image(systemName: showGoogle ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TN.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showGoogle {
                footnote("Apple 로그인·iCloud는 무료 서명(SideStore)에서 쓸 수 없어 Cloudflare 동기화를 기본으로 써요. Google OAuth Client ID(iOS)를 넣으면 Google 계정으로도 같은 노트를 맞출 수 있어요. 서버에 GOOGLE_CLIENT_ID가 설정돼 있어야 동작해요.")

                TextField("Google OAuth Client ID (…apps.googleusercontent.com)", text: $sync.googleClientID)
                    .font(app.font(13))
                    .foregroundStyle(TN.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .tnInput()

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await sync.signInWithGoogle()
                            if sync.googleAuthError == nil && sync.hasGoogleLogin {
                                app.showToast("Google 로그인 연결됨")
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if sync.isGoogleSigningIn { ProgressView().tint(TN.primary) }
                            Text(sync.hasGoogleLogin ? "다시 로그인" : "Google로 로그인")
                        }
                    }
                    .buttonStyle(TNGhostButtonStyle())
                    .disabled(sync.isGoogleSigningIn)

                    if sync.hasGoogleLogin {
                        Button("로그아웃") { sync.signOutGoogle() }
                            .buttonStyle(TNGhostButtonStyle())
                    }
                }

                if let email = sync.googleEmail {
                    infoRow("Google 계정", email)
                }
                if let error = sync.googleAuthError {
                    Text(error)
                        .font(app.font(12))
                        .foregroundStyle(TN.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if sync.hasGoogleLogin {
                    Toggle(isOn: $sync.googleSyncEnabled) {
                        Text("Google 계정으로 동기화")
                            .font(app.font(13.5, .medium))
                            .foregroundStyle(TN.ink)
                    }
                    .tint(TN.primary)
                }
            }
        }
    }

    // MARK: 진단

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("진단")
            infoRow("위젯 공유 폴더", AppGroup.isShared ? "연결됨" : "연결 안 됨")
            infoRow("앱 그룹", AppGroup.identifier)
            if !AppGroup.isShared {
                footnote("SideStore가 이 앱에 앱 그룹 권한을 넣지 못한 상태예요. 위젯이 비어 보이면 SideStore에서 TodayNote를 지웠다가 다시 설치하면 대부분 해결돼요. (확인해 본 그룹: \(AppGroup.candidates.joined(separator: ", ")))")
            }
            infoRow("버전", appVersion)
            HStack {
                Button("완료한 할 일 정리") {
                    app.clearDoneTodos()
                    Haptic.medium()
                    app.showToast("완료 항목을 정리했어요")
                }
                .buttonStyle(TNGhostButtonStyle())
                Spacer()
            }
            footnote("오늘까지 완료한 할 일을 목록에서 지워요(통계의 지난 기록은 유지). 루틴 체크는 그대로 둬요.")
        }
    }

    // MARK: 공용 조각

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(app.font(13, .bold))
            .foregroundStyle(TN.ink2)
            .padding(.top, 2)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(app.font(12))
            .foregroundStyle(TN.muted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func infoRow(_ title: String, _ value: String, valueColor: Color = TN.ink) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(app.font(13, .medium))
                .foregroundStyle(TN.muted)
            Spacer(minLength: 8)
            Text(value)
                .font(app.font(13, .semibold))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }

    private func saveToken() {
        guard sync.saveToken(tokenDraft) else { return }
        tokenDraft = ""
        Haptic.success()
        app.showToast("동기화 코드를 저장했어요")
        Task {
            _ = await sync.syncNow(manual: true)
        }
    }

    private func fullDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일 HH:mm"
        return f.string(from: date)
    }

    private func relativeTime(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}
