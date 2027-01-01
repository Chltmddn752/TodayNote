import Foundation
import SwiftUI
import UIKit

enum AttachmentFormat {
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// 할 일 줄 아래에 붙는 첨부 줄: 사진은 작은 둥근 썸네일(40pt), 그 밖의 파일은 `📄 파일명` 칩.
/// 탭하면 캐시 우선으로 열고 없으면 인증 다운로드 후 QLPreviewController 프리뷰가 뜬다.
struct AttachmentStripView: View {
    let attachments: [TodoAttachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    if attachment.isImage {
                        AttachmentThumbView(attachment: attachment, size: 40)
                    } else {
                        AttachmentChipView(attachment: attachment)
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .frame(height: 44)
    }
}

/// 작은 둥근 사진 썸네일. 로컬 캐시(썸네일 → 원본) 우선, 없으면 인증 다운로드 후 만든다.
struct AttachmentThumbView: View {
    let attachment: TodoAttachment
    var size: CGFloat = 40
    @State private var image: UIImage?

    var body: some View {
        Button {
            Haptic.light()
            Task { await AttachmentService.shared.openPreview(attachment) }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(TN.bgSoft)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: size * 0.36))
                        .foregroundStyle(TN.faint)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).stroke(TN.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("사진 \(attachment.filename) 크게 보기")
        .task(id: attachment.id) {
            if image == nil {
                image = await AttachmentService.shared.thumbnail(for: attachment)
            }
        }
    }
}

/// PDF·문서 등 사진이 아닌 첨부를 나타내는 작은 칩.
struct AttachmentChipView: View {
    let attachment: TodoAttachment
    @Environment(AppState.self) private var app

    var body: some View {
        Button {
            Haptic.light()
            Task { await AttachmentService.shared.openPreview(attachment) }
        } label: {
            HStack(spacing: 4) {
                Text("📄")
                    .font(.system(size: 12))
                Text(attachment.filename)
                    .font(app.font(11.5, .semibold))
                    .foregroundStyle(TN.ink2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: 190)
            .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(TN.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(attachment.filename) 열기")
    }
}

/// 할 일 편집 시트의 첨부 목록 한 줄(썸네일/아이콘 + 이름 + 용량 + 삭제 버튼).
struct AttachmentEditRow: View {
    @Environment(AppState.self) private var app
    let attachment: TodoAttachment
    let onPreview: () -> Void
    let onDelete: () -> Void
    @State private var image: UIImage?

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPreview) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(TN.bg)
                    if attachment.isImage, let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 38, height: 38)
                    } else if attachment.isImage {
                        Image(systemName: "photo")
                            .font(.system(size: 15))
                            .foregroundStyle(TN.faint)
                    } else {
                        Text("📄")
                            .font(.system(size: 17))
                    }
                }
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(TN.line, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .task(id: attachment.id) {
                if attachment.isImage, image == nil {
                    image = await AttachmentService.shared.thumbnail(for: attachment)
                }
            }

            Button(action: onPreview) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(attachment.filename)
                        .font(app.font(13, .medium))
                        .foregroundStyle(TN.ink)
                        .lineLimit(1)
                    Text(AttachmentFormat.size(attachment.size))
                        .font(app.font(11))
                        .foregroundStyle(TN.faint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TN.danger)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(attachment.filename) 첨부 삭제")
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 50)
        .background(TN.bgSoft.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
