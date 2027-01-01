import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct TodoEditSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let todo: TodoItem

    @State private var title: String
    @State private var catId: String
    @State private var dateDate: Date
    @State private var hasTime: Bool
    @State private var timeDate: Date
    @State private var memo: String
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var uploadProgress: Double?
    @State private var uploadLabel = ""

    private static let photoStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()

    init(todo: TodoItem) {
        self.todo = todo
        _title = State(initialValue: todo.title)
        _catId = State(initialValue: todo.catId)
        _dateDate = State(initialValue: TodayNoteDate.date(fromISO: todo.date))
        _hasTime = State(initialValue: !todo.time.isEmpty)
        _timeDate = State(initialValue: Self.parseTime(todo.time))
        _memo = State(initialValue: todo.memo)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TNSheetHeader(title: "할 일 수정", onClose: { dismiss() })

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "제목")
                    TextField("할 일 제목", text: $title)
                        .font(app.font(15))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "목표")
                    categoryChips
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "날짜")
                    HStack(spacing: 8) {
                        DatePicker("날짜", selection: $dateDate, displayedComponents: .date)
                            .labelsHidden()
                            .environment(\.locale, Locale(identifier: "ko_KR"))
                        Spacer(minLength: 0)
                        Button("내일로 미루기") {
                            dateDate = Calendar.current.date(byAdding: .day, value: 1, to: dateDate) ?? dateDate
                            Haptic.light()
                        }
                        .buttonStyle(TNGhostButtonStyle())
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TNFieldLabel(text: "시간")
                        Spacer()
                        Toggle("", isOn: $hasTime)
                            .labelsHidden()
                            .tint(TN.primary)
                    }
                    if hasTime {
                        DatePicker("시간", selection: $timeDate, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .environment(\.locale, Locale(identifier: "ko_KR"))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "메모")
                    TextField("메모 (예: 12/27(일) 마감)", text: $memo)
                        .font(app.font(14))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                attachmentSection

                HStack {
                    Button("삭제") {
                        app.deleteTodo(id: todo.id)
                        Haptic.medium()
                        dismiss()
                    }
                    .font(app.font(14, .bold))
                    .foregroundStyle(TN.danger)
                    .padding(.horizontal, 8)
                    .frame(height: 38)

                    Spacer()

                    Button("저장") { save() }
                        .buttonStyle(TNPrimaryButtonStyle())
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .background(TN.bg)
        .presentationBackground(TN.bg)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: photoItems) { _, items in
            Task { @MainActor in handlePhotos(items) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            Task { @MainActor in handleFileImport(result) }
        }
    }

    // MARK: 파일·사진 첨부

    /// 편집 중에도 방금 붙인 첨부가 바로 보이도록 저장소에서 최신 목록을 읽는다.
    private var liveAttachments: [TodoAttachment] {
        app.data.todos.first(where: { $0.id == todo.id })?.attachments ?? []
    }

    private var isUploading: Bool { uploadProgress != nil }

    private var attachmentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TNFieldLabel(text: "파일·사진 첨부")

            if liveAttachments.isEmpty {
                Text("사진 보관함이나 파일 앱에서 PDF·사진·문서를 붙일 수 있어요. 한 파일 최대 200MB.")
                    .font(app.font(12))
                    .foregroundStyle(TN.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 6) {
                    ForEach(liveAttachments) { attachment in
                        AttachmentEditRow(
                            attachment: attachment,
                            onPreview: {
                                Task { await AttachmentService.shared.openPreview(attachment) }
                            },
                            onDelete: { deleteAttachment(attachment) }
                        )
                    }
                }
            }

            HStack(spacing: 8) {
                PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
                    attachmentButtonLabel(icon: "photo.on.rectangle", text: "사진 선택")
                }
                .buttonStyle(.plain)
                .disabled(isUploading)
                .opacity(isUploading ? 0.5 : 1)

                Button {
                    showFileImporter = true
                } label: {
                    attachmentButtonLabel(icon: "folder", text: "파일 선택")
                }
                .buttonStyle(.plain)
                .disabled(isUploading)
                .opacity(isUploading ? 0.5 : 1)
            }

            if let progress = uploadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progress)
                        .tint(TN.primary)
                    Text(verbatim: "\(uploadLabel) 올리는 중 · \(Int((progress * 100).rounded()))%")
                        .font(app.font(11.5, .medium))
                        .foregroundStyle(TN.muted)
                        .lineLimit(1)
                }
            }
        }
    }

    private func attachmentButtonLabel(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
            Text(text)
                .font(app.font(12.5, .semibold))
        }
        .foregroundStyle(TN.ink)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(TN.bgSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(TN.line, lineWidth: 1))
    }

    @MainActor
    private func handlePhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        Task { @MainActor in
            var picked: [PickedAttachment] = []
            let stamp = Self.photoStampFormatter.string(from: Date())
            for (index, item) in items.enumerated() {
                do {
                    guard let raw = try await item.loadTransferable(type: Data.self), !raw.isEmpty else { continue }
                    let mime = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                    var data = raw
                    var finalMime = mime
                    var ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? "jpg"
                    // HEIC/HEIF는 미리보기·공유 호환성을 위해 JPEG로 바꾼다.
                    if mime == "image/heic" || mime == "image/heif",
                       let image = UIImage(data: raw), let jpg = image.jpegData(compressionQuality: 0.92) {
                        data = jpg
                        finalMime = "image/jpeg"
                        ext = "jpg"
                    }
                    let name = "사진_\(stamp)_\(index + 1).\(ext)"
                    picked.append(PickedAttachment(data: data, filename: name, mimeType: finalMime))
                } catch {
                    app.showToast("사진을 불러오지 못했어요", duration: .seconds(2.4))
                }
            }
            if !picked.isEmpty { await uploadAll(picked) }
        }
    }

    @MainActor
    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                app.showToast("파일을 고르지 못했어요", duration: .seconds(2.2))
            }
        case .success(let urls):
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                var picked: [PickedAttachment] = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        if data.isEmpty {
                            app.showToast("'\(url.lastPathComponent)' 은(는) 빈 파일이에요", duration: .seconds(2.2))
                            continue
                        }
                        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                        picked.append(PickedAttachment(data: data, filename: url.lastPathComponent, mimeType: mime))
                    } catch {
                        app.showToast("'\(url.lastPathComponent)' 파일을 읽지 못했어요", duration: .seconds(2.4))
                    }
                }
                if !picked.isEmpty { await uploadAll(picked) }
            }
        }
    }

    @MainActor
    private func uploadAll(_ items: [PickedAttachment]) async {
        for item in items {
            uploadLabel = item.filename
            uploadProgress = 0
            do {
                let attachment = try await AttachmentService.shared.upload(
                    data: item.data,
                    filename: item.filename,
                    mimeType: item.mimeType,
                    todoId: todo.id
                ) { value in
                    uploadProgress = value
                }
                app.addAttachment(todoId: todo.id, attachment: attachment)
                Haptic.success()
            } catch {
                Haptic.medium()
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                app.showToast("'\(item.filename)' 첨부 실패: \(message)", duration: .seconds(3.0))
            }
        }
        uploadProgress = nil
        uploadLabel = ""
    }

    @MainActor
    private func deleteAttachment(_ attachment: TodoAttachment) {
        app.removeAttachment(todoId: todo.id, attachmentId: attachment.id)
        Haptic.medium()
        app.showToast("첨부를 삭제했어요")
        Task { @MainActor in
            await AttachmentService.shared.delete(attachment)
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(app.data.activeCategories) { cat in
                    let selected = cat.id == catId
                    Button {
                        catId = cat.id
                        Haptic.light()
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: cat.color)).frame(width: 7, height: 7)
                            Text(cat.name)
                                .font(app.font(12.5, selected ? .bold : .medium))
                                .foregroundStyle(selected ? TN.ink : TN.muted)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(selected ? TN.bgSoft : Color.clear, in: Capsule())
                        .overlay(Capsule().stroke(selected ? TN.ink.opacity(0.5) : TN.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let iso = TodayNoteDate.isoString(from: dateDate)
        let time = hasTime ? Self.timeString(timeDate) : ""
        app.updateTodo(id: todo.id, title: trimmed, memo: memo, time: time, catId: catId, date: iso)
        Haptic.success()
        dismiss()
    }

    static func parseTime(_ value: String) -> Date {
        let parts = value.split(separator: ":").compactMap { Int($0) }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = parts.count >= 1 ? parts[0] : 9
        comps.minute = parts.count >= 2 ? parts[1] : 0
        return cal.date(from: comps) ?? Date()
    }

    static func timeString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

private struct PickedAttachment {
    let data: Data
    let filename: String
    let mimeType: String
}

struct CategoryEditSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let category: TodoCategory?

    @State private var name: String
    @State private var color: String

    init(category: TodoCategory?) {
        self.category = category
        _name = State(initialValue: category?.name ?? "")
        _color = State(initialValue: category?.color ?? "#ff64c8")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TNSheetHeader(title: category == nil ? "새 목표" : "목표 수정", onClose: { dismiss() })

                VStack(alignment: .leading, spacing: 6) {
                    TNFieldLabel(text: "이름")
                    TextField("예: 독서, 운동", text: $name)
                        .font(app.font(15))
                        .foregroundStyle(TN.ink)
                        .tnInput()
                }

                VStack(alignment: .leading, spacing: 8) {
                    TNFieldLabel(text: "색상")
                    HStack(spacing: 10) {
                        ForEach(AppState.categoryPalette, id: \.self) { hex in
                            Button {
                                color = hex
                                Haptic.light()
                            } label: {
                                ZStack {
                                    Circle().fill(Color(hex: hex)).frame(width: 30, height: 30)
                                    if color == hex {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .heavy))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }

                HStack {
                    if let category, app.data.activeCategories.count > 1 {
                        Button("삭제") {
                            app.deleteCategory(id: category.id)
                            Haptic.medium()
                            dismiss()
                        }
                        .font(app.font(14, .bold))
                        .foregroundStyle(TN.danger)
                        .padding(.horizontal, 8)
                        .frame(height: 38)
                    }
                    Spacer()
                    Button("저장") { save() }
                        .buttonStyle(TNPrimaryButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .background(TN.bg)
        .presentationBackground(TN.bg)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        app.saveCategory(id: category?.id, name: trimmed, color: color)
        Haptic.success()
        dismiss()
    }
}
