import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

enum AttachmentError: LocalizedError {
    case notConfigured
    case unauthorized
    case emptyFile
    case tooLarge(Int)
    case server(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "먼저 설정에서 동기화를 연결해 주세요"
        case .unauthorized: return "동기화 연결이 만료됐어요. 설정에서 다시 확인해 주세요"
        case .emptyFile: return "빈 파일은 첨부할 수 없어요"
        case .tooLarge(let mb): return "파일이 너무 커요 (최대 \(mb)MB)"
        case .server(let message): return message
        case .badResponse: return "서버 응답을 읽지 못했어요"
        }
    }
}

/// 비공개 첨부 파일 담당: 서버(`today-note-sync`의 인증된 `/files` API)와
/// 8 MiB 청크 업로드/스트리밍 다운로드, 로컬 캐시(App Group `attachments/`), 썸네일, 프리뷰 열기를 맡는다.
@MainActor
@Observable
final class AttachmentService {
    static let shared = AttachmentService()

    /// 서버의 MAX_FILE_BYTES(200 MiB)와 같은 값.
    static let maxFileBytes = 200 * 1024 * 1024

    private let memory = NSCache<NSString, UIImage>()
    @ObservationIgnored private var inFlight: [String: Task<URL, Error>] = [:]
    private let directory: URL = {
        let dir = AppGroup.containerURL.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {}

    // MARK: - 로컬 캐시 경로

    private func fileExtension(for attachment: TodoAttachment) -> String {
        let ext = (attachment.filename as NSString).pathExtension.lowercased()
        if !ext.isEmpty, ext.count <= 8, ext.allSatisfy({ $0.isLetter || $0.isNumber }) { return ext }
        if let mimeExt = UTType(mimeType: attachment.mimeType)?.preferredFilenameExtension, !mimeExt.isEmpty { return mimeExt }
        return attachment.isImage ? "jpg" : "bin"
    }

    func cacheURL(for attachment: TodoAttachment) -> URL {
        directory.appendingPathComponent("\(attachment.id).\(fileExtension(for: attachment))")
    }

    private func thumbURL(for id: String) -> URL {
        directory.appendingPathComponent("\(id).thumb")
    }

    func hasCached(_ attachment: TodoAttachment) -> Bool {
        let url = cacheURL(for: attachment)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        return size > 0
    }

    // MARK: - 업로드 (8 MiB 청크)

    /// 파일 바이트를 8 MiB 청크로 나눠 비공개 서버에 올리고 `TodoAttachment`를 돌려준다.
    /// 20MB 같은 제한은 없고 서버 한도(200 MiB)까지 올라간다.
    func upload(data: Data, filename: String, mimeType: String, todoId: String,
                onProgress: @escaping @MainActor (Double) -> Void) async throws -> TodoAttachment {
        guard !data.isEmpty else { throw AttachmentError.emptyFile }
        guard data.count <= Self.maxFileBytes else { throw AttachmentError.tooLarge(Self.maxFileBytes / (1024 * 1024)) }
        let auth = try await SyncService.shared.attachmentAuth()

        let initBody: [String: Any] = [
            "filename": filename,
            "mimeType": mimeType,
            "size": data.count,
            "todoId": todoId,
        ]
        let initObj = try await sendJSON(auth: auth, method: "POST", path: "/files/init", body: initBody)
        guard let fileId = initObj["id"] as? String,
              let chunkSize = (initObj["chunkSize"] as? NSNumber)?.intValue, chunkSize > 0,
              let chunkCount = (initObj["chunkCount"] as? NSNumber)?.intValue, chunkCount > 0 else {
            throw AttachmentError.badResponse
        }

        do {
            var uploaded = 0
            for index in 0..<chunkCount {
                let start = index * chunkSize
                let end = min(start + chunkSize, data.count)
                let chunk = data.subdata(in: start..<end)
                try await putChunk(auth: auth, fileId: fileId, index: index, chunk: chunk)
                uploaded += chunk.count
                onProgress(min(1.0, Double(uploaded) / Double(data.count)))
            }
            let fileObj = try await completeWithRetry(auth: auth, fileId: fileId)
            guard let attachmentId = fileObj["id"] as? String else { throw AttachmentError.badResponse }
            let attachment = TodoAttachment(
                id: attachmentId,
                filename: (fileObj["filename"] as? String) ?? filename,
                mimeType: (fileObj["mimeType"] as? String) ?? mimeType,
                size: (fileObj["size"] as? NSNumber)?.intValue ?? data.count,
                uploadedAt: (fileObj["uploadedAt"] as? NSNumber)?.doubleValue ?? (Date().timeIntervalSince1970 * 1000),
                chunkCount: (fileObj["chunkCount"] as? NSNumber)?.intValue ?? chunkCount
            )
            // 방금 올린 파일은 로컬 캐시에 바로 둬서 썸네일·프리뷰가 곧바로 뜨게 한다.
            saveToCache(data: data, attachment: attachment)
            return attachment
        } catch {
            // 실패한 반쪽 업로드는 서버에서 정리(베스트 에포트)
            await deleteRemote(auth: auth, fileId: fileId)
            throw error
        }
    }

    private func putChunk(auth: AttachmentAuth, fileId: String, index: Int, chunk: Data) async throws {
        guard let url = URL(string: "\(auth.base)\(auth.prefix)/files/\(fileId)/chunk/\(index)") else { throw AttachmentError.badResponse }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 180
        req.setValue("Bearer \(auth.bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = chunk
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(data: data, response: response)
    }

    private func completeWithRetry(auth: AttachmentAuth, fileId: String) async throws -> [String: Any] {
        for attempt in 0..<4 {
            do {
                let obj = try await sendJSON(auth: auth, method: "POST", path: "/files/\(fileId)/complete", body: nil)
                if let file = obj["file"] as? [String: Any] { return file }
                throw AttachmentError.badResponse
            } catch {
                if attempt == 3 { throw error }
                // KV 목록 반영이 아주 잠깐 늦을 수 있어 잠시 뒤 다시 확인한다.
                try? await Task.sleep(for: .milliseconds(1200))
            }
        }
        throw AttachmentError.badResponse
    }

    private func sendJSON(auth: AttachmentAuth, method: String, path: String, body: [String: Any]?) async throws -> [String: Any] {
        guard let url = URL(string: auth.base + auth.prefix + path) else { throw AttachmentError.badResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue("Bearer \(auth.bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(data: data, response: response)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AttachmentError.badResponse }
        if (obj["ok"] as? Bool) == false {
            throw AttachmentError.server((obj["message"] as? String) ?? (obj["error"] as? String) ?? "서버가 요청을 거절했어요")
        }
        return obj
    }

    private func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw AttachmentError.badResponse }
        if (200..<300).contains(http.statusCode) { return }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let message = (obj?["message"] as? String) ?? (obj?["error"] as? String)
        if http.statusCode == 401 { throw AttachmentError.unauthorized }
        throw AttachmentError.server(message.map { "\($0) (\(http.statusCode))" } ?? "서버 오류 (\(http.statusCode))")
    }

    // MARK: - 로컬 캐시 · 썸네일

    private func saveToCache(data: Data, attachment: TodoAttachment) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = cacheURL(for: attachment)
        try? data.write(to: url, options: .atomic)
        if attachment.isImage, let image = UIImage(data: data) {
            cacheThumbnail(image, id: attachment.id)
        }
    }

    private static func makeThumbnail(_ image: UIImage, maxPixel: CGFloat = 150) -> UIImage? {
        let width = image.size.width
        let height = image.size.height
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, maxPixel / max(width, height))
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            UIColor.systemBackground.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func cacheThumbnail(_ image: UIImage, id: String) {
        guard let thumb = Self.makeThumbnail(image) else { return }
        memory.setObject(thumb, forKey: id as NSString)
        if let jpg = thumb.jpegData(compressionQuality: 0.82) {
            try? jpg.write(to: thumbURL(for: id), options: .atomic)
        }
    }

    /// 할 일 줄 썸네일용(사진만). 메모리 → 디스크 썸네일 → 필요하면 원본을 인증 다운로드 후 생성.
    func thumbnail(for attachment: TodoAttachment) async -> UIImage? {
        guard attachment.isImage else { return nil }
        let key = attachment.id as NSString
        if let cached = memory.object(forKey: key) { return cached }
        if let disk = UIImage(contentsOfFile: thumbURL(for: attachment.id).path) {
            memory.setObject(disk, forKey: key)
            return disk
        }
        if let url = try? await ensureCached(attachment), let image = UIImage(contentsOfFile: url.path) {
            cacheThumbnail(image, id: attachment.id)
            return memory.object(forKey: key) ?? image
        }
        return nil
    }

    // MARK: - 다운로드

    /// 캐시에 없으면 인증 헤더로 내려받아 캐시에 둔다. 같은 파일을 동시에 여러 번 요청하면 한 번만 받는다.
    func ensureCached(_ attachment: TodoAttachment) async throws -> URL {
        if hasCached(attachment) { return cacheURL(for: attachment) }
        if let task = inFlight[attachment.id] {
            return try await task.value
        }
        let task = Task<URL, Error> { [attachment] in
            try await self.download(attachment)
        }
        inFlight[attachment.id] = task
        defer { inFlight[attachment.id] = nil }
        return try await task.value
    }

    private func download(_ attachment: TodoAttachment) async throws -> URL {
        var auth = try await SyncService.shared.attachmentAuth()
        var attempt = 0
        while true {
            guard let url = URL(string: "\(auth.base)\(auth.prefix)/files/\(attachment.id)/content") else { throw AttachmentError.badResponse }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 300
            req.setValue("Bearer \(auth.bearer)", forHTTPHeaderField: "Authorization")
            let (tmp, response) = try await URLSession.shared.download(for: req)
            guard let http = response as? HTTPURLResponse else {
                try? FileManager.default.removeItem(at: tmp)
                throw AttachmentError.badResponse
            }
            if http.statusCode == 401, attempt == 0, auth.prefix == "/api/google" {
                // Google ID 토큰이 만료됐으면 한 번 새로 받아 다시 시도한다.
                try? FileManager.default.removeItem(at: tmp)
                SyncService.shared.invalidateGoogleToken()
                auth = try await SyncService.shared.attachmentAuth()
                attempt += 1
                continue
            }
            if !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: tmp)
                if http.statusCode == 401 { throw AttachmentError.unauthorized }
                throw AttachmentError.server("파일을 내려받지 못했어요 (\(http.statusCode))")
            }
            let dest = cacheURL(for: attachment)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            if attachment.isImage, let image = UIImage(contentsOfFile: dest.path) {
                cacheThumbnail(image, id: attachment.id)
            }
            return dest
        }
    }

    // MARK: - 삭제

    func deleteRemote(auth: AttachmentAuth, fileId: String) async {
        guard let url = URL(string: "\(auth.base)\(auth.prefix)/files/\(fileId)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.timeoutInterval = 20
        req.setValue("Bearer \(auth.bearer)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: req)
    }

    /// 서버 파일 + 로컬 캐시(원본·썸네일)를 지운다. (TodoItem에서 빼는 건 AppState가 먼저 한다)
    func delete(_ attachment: TodoAttachment) async {
        removeLocal(attachment)
        if let auth = try? await SyncService.shared.attachmentAuth() {
            await deleteRemote(auth: auth, fileId: attachment.id)
        }
    }

    func removeLocal(_ attachment: TodoAttachment) {
        memory.removeObject(forKey: attachment.id as NSString)
        try? FileManager.default.removeItem(at: cacheURL(for: attachment))
        try? FileManager.default.removeItem(at: thumbURL(for: attachment.id))
    }

    // MARK: - 프리뷰

    /// 캐시에 있으면 바로, 없으면 인증 다운로드 후 QLPreviewController 전체 화면으로 연다.
    /// (사진은 핀치 확대, PDF는 스크롤, 오른쪽 위 공유로 공유/굿노트로 열기)
    func openPreview(_ attachment: TodoAttachment) async {
        let app = AppState.shared
        if hasCached(attachment) {
            PreviewPresenter.shared.present(url: cacheURL(for: attachment), title: attachment.filename)
            return
        }
        app.previewLoadingTitle = attachment.filename
        do {
            let url = try await ensureCached(attachment)
            app.previewLoadingTitle = nil
            // 오버레이가 걷히는 프레임과 겹치지 않게 아주 잠깐 쉰다.
            try? await Task.sleep(for: .milliseconds(80))
            PreviewPresenter.shared.present(url: url, title: attachment.filename)
        } catch {
            app.previewLoadingTitle = nil
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            app.showToast("파일을 열지 못했어요: \(message)", duration: .seconds(2.8))
        }
    }
}
