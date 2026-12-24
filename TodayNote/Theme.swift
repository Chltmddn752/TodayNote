import Foundation
import SwiftUI
import UIKit

extension UIColor {
    convenience init(hexValue: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hexValue >> 16) & 0xFF) / 255.0,
                  green: CGFloat((hexValue >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(hexValue & 0xFF) / 255.0,
                  alpha: alpha)
    }
}

extension Color {
    static func tnDynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { trait in
            UIColor(hexValue: trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

/// 미니앱 '오늘의 노트' v2 팔레트 (라이트/다크)
enum TN {
    static let bg = Color.tnDynamic(light: 0xFFFFFF, dark: 0x171716)
    static let bgSoft = Color.tnDynamic(light: 0xF5F4F2, dark: 0x242422)
    static let calIdle = Color.tnDynamic(light: 0xEFEFEC, dark: 0x262623)
    static let line = Color.tnDynamic(light: 0xEAE9E5, dark: 0x2A2A27)
    static let lineStrong = Color.tnDynamic(light: 0xD4D3CE, dark: 0x3E3E39)
    static let ink = Color.tnDynamic(light: 0x141413, dark: 0xF3F2EF)
    static let ink2 = Color.tnDynamic(light: 0x343330, dark: 0xD8D5CF)
    static let muted = Color.tnDynamic(light: 0x6B6761, dark: 0xA19D96)
    static let faint = Color.tnDynamic(light: 0xA39F98, dark: 0x6C6962)
    static let primary = Color.tnDynamic(light: 0x0075DE, dark: 0x4EA1F7)
    static let primaryActive = Color.tnDynamic(light: 0x005BAB, dark: 0x2E84DF)
    static let danger = Color.tnDynamic(light: 0xD93025, dark: 0xF26C62)
    static let sun = Color.tnDynamic(light: 0xD9534F, dark: 0xE36B66)
}

enum Haptic {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// 투두메이트식 둥근 사각형 체크박스 (체크 시 스프링 팝)
struct TNCheckbox: View {
    let done: Bool
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(done ? color : Color.clear)
                .frame(width: size, height: size)
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .strokeBorder(done ? Color.clear : TN.lineStrong, lineWidth: 1.7)
                .frame(width: size, height: size)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.54, weight: .heavy))
                    .foregroundStyle(.white)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .scaleEffect(done ? 1.0 : 0.96)
        .animation(.spring(response: 0.3, dampingFraction: 0.52), value: done)
    }
}

struct TNPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(TN.primary.opacity(configuration.isPressed ? 0.78 : 1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct TNGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(TN.ink2)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(TN.bgSoft.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct TNSheetHeader: View {
    let title: String
    let onClose: () -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        HStack {
            Text(title)
                .font(app.font(16, .bold))
                .foregroundStyle(TN.ink)
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(TN.ink2)
                    .frame(width: 32, height: 32)
                    .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

struct TNFieldLabel: View {
    let text: String
    @Environment(AppState.self) private var app
    var body: some View {
        Text(text)
            .font(app.font(12, .semibold))
            .foregroundStyle(TN.muted)
    }
}

struct TNInputBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(TN.line, lineWidth: 1))
    }
}

extension View {
    func tnInput() -> some View { modifier(TNInputBackground()) }
}
