import SwiftUI

/// 앱을 열거나 다시 앞으로 가져올 때, 동기화가 끝날 때까지 잠깐 보여 주는 로딩 화면.
/// 그동안 `SyncService`가 서버와 병합·동기화를 마치고, 끝나면 메인 화면이 바로 최신 상태로 드러난다.
struct SyncLoadingView: View {
    @Environment(AppState.self) private var app
    @State private var breathing = false

    var body: some View {
        ZStack {
            TN.bg

            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(TN.primary)
                        .frame(width: 68, height: 68)
                        .scaleEffect(breathing ? 1.04 : 0.97)
                        .shadow(color: TN.primary.opacity(0.22), radius: breathing ? 14 : 7, y: 5)
                    Image(systemName: "checkmark")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(.white)
                }
                .animation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true), value: breathing)

                Text("오늘의 노트")
                    .font(app.font(21, .bold))
                    .foregroundStyle(TN.ink)

                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(TN.primary)
                    Text("동기화 중...")
                        .font(app.font(13.5, .medium))
                        .foregroundStyle(TN.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onAppear { breathing = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("동기화 중")
    }
}
