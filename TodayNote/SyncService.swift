import Foundation
import Observation
import SwiftUI

enum SyncReason {
    case change, foreground, background, manual
}

/// 첨부 파일 API 호출에 쓰는 서버 주소·경로 접두사·Bearer 값.
struct AttachmentAuth {
    let base: String
    let prefix: String
    let bearer: String
}

/// 로딩 화면을 띄운 동기화의 결과.
enum LoadingSyncResult {
    case success
    case timedOut
    case failed
    case skipped
}

enum SyncError: LocalizedError {
    case badURL
    case unauthorized
    case googleExpired
    case googleNotConfigured
    case server(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "서버 주소 형식이 올바르지 않아요"
        case .unauthorized: return "동기화 코드가 서버와 달라요"
        case .googleExpired: return "Google 로그인이 만료됐어요. 설정에서 다시 로그인해 주세요"
        case .googleNotConfigured: return "서버에 Google 로그인 연동이 아직 설정되지 않았어요 (동기화 코드를 쓰거나 서버에 GOOGLE_CLIENT_ID 설정 필요)"
        case .server(let message): return message
        }
    }
}

/// 아이폰 ↔ 아이패드(및 피클) 실시간 동기화: Cloudflare Worker(`today-note-sync`) + KV.
/// - 동기화 코드(토큰)는 서버 Worker의 SYNC_TOKEN 시크릿과 같은 값이며 기기에만 저장한다(코드에 하드코딩 금지).
/// - Google 로그인(OAuth)은 선택 사항: Client ID를 넣으면 같은 Google 계정의 기기끼리 `/api/google/data`로 맞춘다.
@MainActor
@Observable
final class SyncService {
    static let shared = SyncService()
    static let defaultServerURL = "https://today-note-sync.chltmddn752.workers.dev"

    /// 로딩 화면 동기화 제한 시간과 최소 표시 시간.
    static let launchSyncTimeout: Duration = .seconds(7)
    static let foregroundSyncTimeout: Duration = .seconds(6)
    private static let launchMinDisplay: Duration = .milliseconds(550)
    private static let foregroundMinDisplay: Duration = .milliseconds(350)
    /// 방금 동기화를 마쳤으면 포그라운드 복귀 때 다시 깜빡이지 않는다.
    private static let foregroundDebounceWindow: TimeInterval = 8

    enum Keys {
        static let url = "todaynote.sync.url"
        static let auto = "todaynote.sync.auto"
        static let lastAt = "todaynote.sync.lastAt"
        static let tokenFallback = "todaynote.sync.tokenFallback"
        static let googleEmail = "todaynote.google.email"
        static let googleClientId = "todaynote.google.clientId"
        static let googleSync = "todaynote.google.sync"
        static let googleIdFallback = "todaynote.google.idFallback"
        static let googleRefreshFallback = "todaynote.google.refreshFallback"
        static let googleExpiry = "todaynote.google.expiry"
    }

    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Keys.url) }
    }

    var autoSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSyncEnabled, forKey: Keys.auto) }
    }

    var googleClientID: String {
        didSet { UserDefaults.standard.set(googleClientID, forKey: Keys.googleClientId) }
    }

    var googleSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(googleSyncEnabled, forKey: Keys.googleSync) }
    }

    private(set) var hasToken = false
    private(set) var googleEmail: String?
    private(set) var hasGoogleLogin = false
    private(set) var isGoogleSigningIn = false
    private(set) var googleAuthError: String?
    private(set) var lastSyncAt: Date?
    private(set) var lastSyncError: String?
    private(set) var isSyncing = false
    private(set) var syncCount = 0
    /// 로딩 화면이 떠 있는 동안 true (RootView가 이 값을 보고 오버레이를 그린다).
    private(set) var isShowingSyncScreen = false
    private(set) var lastSyncTimedOut = false

    @ObservationIgnored private var token = ""
    @ObservationIgnored private var googleIDToken = ""
    @ObservationIgnored private var googleRefreshToken = ""
    @ObservationIgnored private var googleExpiry: Date?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var loadingSyncInProgress = false
    @ObservationIgnored private var timeoutCancelRequested = false

    private init() {
        let d = UserDefaults.standard
        serverURL = d.string(forKey: Keys.url) ?? Self.defaultServerURL
        autoSyncEnabled = d.object(forKey: Keys.auto) as? Bool ?? true
        googleClientID = d.string(forKey: Keys.googleClientId) ?? (Bundle.main.object(forInfoDictionaryKey: "GoogleOAuthClientID") as? String ?? "")
        googleSyncEnabled = d.object(forKey: Keys.googleSync) as? Bool ?? false
        lastSyncAt = d.object(forKey: Keys.lastAt) as? Date
        googleEmail = d.string(forKey: Keys.googleEmail)
        token = KeychainStore.read("todaynote.sync.token") ?? d.string(forKey: Keys.tokenFallback) ?? ""
        hasToken = !token.isEmpty
        googleIDToken = KeychainStore.read("todaynote.google.idToken") ?? d.string(forKey: Keys.googleIdFallback) ?? ""
        googleRefreshToken = KeychainStore.read("todaynote.google.refreshToken") ?? d.string(forKey: Keys.googleRefreshFallback) ?? ""
        googleExpiry = d.object(forKey: Keys.googleExpiry) as? Date
        hasGoogleLogin = !googleIDToken.isEmpty || !googleRefreshToken.isEmpty
        // 동기화가 설정돼 있으면 첫 화면부터 로딩 화면을 덮어 오래된 목록이 먼저 보이지 않게 한다.
        isShowingSyncScreen = autoSyncEnabled && isConfigured
    }

    // MARK: - 연결 상태

    var normalizedBase: String? {
        var s = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, let url = URL(string: s), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return s
    }

    var usesGoogle: Bool { googleSyncEnabled && hasGoogleLogin }
    var isConfigured: Bool { normalizedBase != nil && (usesGoogle || hasToken) }
    /// 자동 동기화가 켜져 있고 Google 로그인이나 동기화 코드가 설정돼 있을 때만
    /// 앱을 열 때 로딩 화면을 띄우고 기다린다.
    var shouldSyncOnLaunch: Bool { autoSyncEnabled && isConfigured }

    var statusLabel: String {
        if usesGoogle { return googleEmail.map { "Google 로그인 (\($0))" } ?? "Google 로그인" }
        if hasToken { return normalizedBase == nil ? "서버 주소 확인 필요" : "동기화 코드 연결됨" }
        return "동기화 코드를 넣어 주세요"
    }

    // MARK: - 첨부 파일 인증

    /// 첨부 파일 API에 쓸 서버 주소·접두사·Bearer를 돌려준다.
    /// 동기화 코드가 있으면 `/api`(Bearer SYNC_TOKEN), Google 로그인을 쓰면 `/api/google`(Bearer Google ID 토큰).
    func attachmentAuth() async throws -> AttachmentAuth {
        guard let base = normalizedBase else { throw SyncError.badURL }
        if usesGoogle {
            try await ensureFreshGoogleToken()
            return AttachmentAuth(base: base, prefix: "/api/google", bearer: googleIDToken)
        }
        guard hasToken else { throw SyncError.unauthorized }
        return AttachmentAuth(base: base, prefix: "/api", bearer: token)
    }

    /// Google 토큰을 강제로 새로 받게 표시해 둔다(첨부 요청이 401을 받았을 때).
    func invalidateGoogleToken() {
        googleExpiry = Date().addingTimeInterval(-3600)
    }

    // MARK: - 동기화 코드(토큰)

    @discardableResult
    func saveToken(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        token = value
        hasToken = true
        if KeychainStore.save(value, account: "todaynote.sync.token") {
            UserDefaults.standard.removeObject(forKey: Keys.tokenFallback)
        } else {
            // SideStore로 다시 서명한 빌드는 키체인 권한이 없을 수 있어 기기 저장소에 둔다.
            UserDefaults.standard.set(value, forKey: Keys.tokenFallback)
        }
        return true
    }

    func clearToken() {
        token = ""
        hasToken = false
        KeychainStore.delete("todaynote.sync.token")
        UserDefaults.standard.removeObject(forKey: Keys.tokenFallback)
    }

    // MARK: - Google 로그인 (선택)

    func signInWithGoogle() async {
        googleAuthError = nil
        let clientID = googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            googleAuthError = "Google OAuth Client ID를 먼저 넣어 주세요"
            return
        }
        isGoogleSigningIn = true
        defer { isGoogleSigningIn = false }
        do {
            let result = try await GoogleAuthCoordinator.shared.signIn(clientID: clientID)
            googleEmail = result.email
            googleIDToken = result.idToken
            googleRefreshToken = result.refreshToken ?? ""
            googleExpiry = result.expiry
            hasGoogleLogin = true
            UserDefaults.standard.set(result.email, forKey: Keys.googleEmail)
            UserDefaults.standard.set(result.expiry, forKey: Keys.googleExpiry)
            storeGoogleCredentials()
            googleSyncEnabled = true
            scheduleSync(reason: .change, delay: .seconds(1))
        } catch {
            googleAuthError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func signOutGoogle() {
        googleEmail = nil
        googleIDToken = ""
        googleRefreshToken = ""
        googleExpiry = nil
        hasGoogleLogin = false
        googleSyncEnabled = false
        googleAuthError = nil
        KeychainStore.delete("todaynote.google.idToken")
        KeychainStore.delete("todaynote.google.refreshToken")
        let d = UserDefaults.standard
        d.removeObject(forKey: Keys.googleEmail)
        d.removeObject(forKey: Keys.googleIdFallback)
        d.removeObject(forKey: Keys.googleRefreshFallback)
        d.removeObject(forKey: Keys.googleExpiry)
    }

    private func storeGoogleCredentials() {
        if !googleIDToken.isEmpty {
            if KeychainStore.save(googleIDToken, account: "todaynote.google.idToken") {
                UserDefaults.standard.removeObject(forKey: Keys.googleIdFallback)
            } else {
                UserDefaults.standard.set(googleIDToken, forKey: Keys.googleIdFallback)
            }
        }
        if !googleRefreshToken.isEmpty {
            if KeychainStore.save(googleRefreshToken, account: "todaynote.google.refreshToken") {
                UserDefaults.standard.removeObject(forKey: Keys.googleRefreshFallback)
            } else {
                UserDefaults.standard.set(googleRefreshToken, forKey: Keys.googleRefreshFallback)
            }
        }
    }

    private func ensureFreshGoogleToken() async throws {
        if !googleIDToken.isEmpty, let expiry = googleExpiry, expiry.timeIntervalSinceNow > 120 { return }
        guard !googleRefreshToken.isEmpty else { throw SyncError.googleExpired }
        let clientID = googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw SyncError.googleExpired }
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "refresh_token", value: googleRefreshToken),
            URLQueryItem(name: "grant_type", value: "refresh_token")
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = obj["id_token"] as? String else {
            throw SyncError.googleExpired
        }
        googleIDToken = idToken
        let expiresIn = (obj["expires_in"] as? Double) ?? 3600
        googleExpiry = Date().addingTimeInterval(expiresIn)
        UserDefaults.standard.set(googleExpiry, forKey: Keys.googleExpiry)
        storeGoogleCredentials()
    }

    // MARK: - 로딩 화면 동기화

    /// 앱을 새로 열었을 때(콜드 스타트): 설정돼 있으면 로딩 화면을 띄우고 그동안 동기화한다.
    @discardableResult
    func runLaunchSync() async -> LoadingSyncResult {
        guard shouldSyncOnLaunch else {
            isShowingSyncScreen = false
            return .skipped
        }
        return await runLoadingSync(timeout: Self.launchSyncTimeout, minDisplay: Self.launchMinDisplay)
    }

    /// 백그라운드에서 돌아왔을 때: 방금 동기화한 직후가 아니면 로딩 화면과 함께 동기화한다.
    @discardableResult
    func runForegroundSyncIfNeeded() async -> LoadingSyncResult {
        guard shouldSyncOnLaunch, !loadingSyncInProgress else { return .skipped }
        if let last = lastSyncAt, Date().timeIntervalSince(last) < Self.foregroundDebounceWindow {
            return .skipped
        }
        return await runLoadingSync(timeout: Self.foregroundSyncTimeout, minDisplay: Self.foregroundMinDisplay)
    }

    private func runLoadingSync(timeout: Duration, minDisplay: Duration) async -> LoadingSyncResult {
        guard shouldSyncOnLaunch, !loadingSyncInProgress else { return .skipped }
        loadingSyncInProgress = true
        debounceTask?.cancel()
        isShowingSyncScreen = true

        let clock = ContinuousClock()
        let started = clock.now
        let result = await syncWithTimeout(timeout)
        let elapsed = started.duration(to: clock.now)
        if elapsed < minDisplay {
            try? await Task.sleep(for: minDisplay - elapsed)
        }

        loadingSyncInProgress = false
        isShowingSyncScreen = false
        return result
    }

    /// 전체 동기화에 시간 제한을 건다. 넘기면 진행 중인 요청을 취소하고 타임아웃으로 돌려준다.
    private func syncWithTimeout(_ timeout: Duration) async -> LoadingSyncResult {
        lastSyncTimedOut = false
        let startCount = syncCount

        if isSyncing {
            // 설정에서 수동 동기화 등이 이미 돌고 있으면 끝날 때까지만 기다린다.
            let deadline = ContinuousClock.now.advanced(by: timeout)
            while isSyncing && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(80))
            }
            if syncCount > startCount { return .success }
            if isSyncing { return .timedOut }
            return lastSyncTimedOut ? .timedOut : .failed
        }

        let syncTask = Task { @MainActor in
            await self.syncNow(manual: false)
        }
        let timerTask = Task { @MainActor in
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled {
                self.timeoutCancelRequested = true
                syncTask.cancel()
            }
        }
        let ok = await syncTask.value
        timerTask.cancel()
        timeoutCancelRequested = false
        if ok { return .success }
        return lastSyncTimedOut ? .timedOut : .failed
    }

    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    // MARK: - 동기화

    func scheduleSync(reason: SyncReason = .change, delay: Duration? = nil) {
        guard autoSyncEnabled, isConfigured else { return }
        let wait: Duration = delay ?? (reason == .foreground ? .seconds(2) : .seconds(3))
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            await self?.syncNow(manual: false)
        }
    }

    @discardableResult
    func syncNow(manual: Bool = false) async -> Bool {
        guard let base = normalizedBase else {
            if manual { lastSyncError = "서버 주소를 확인해 주세요" }
            return false
        }
        if !usesGoogle && !hasToken {
            if manual { lastSyncError = "동기화 코드를 먼저 넣어 주세요" }
            return false
        }
        if isSyncing {
            syncAgain = true
            return false
        }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let path: String
            let bearer: String
            if usesGoogle {
                try await ensureFreshGoogleToken()
                path = "/api/google/data"
                bearer = googleIDToken
            } else {
                path = "/api/data"
                bearer = token
            }

            let local = SharedStore.load()
            let getResult = try await request(base: base, path: path, method: "GET", bearer: bearer, body: nil)
            var remote: TodayNoteData?
            if let dataObj = getResult["data"] as? [String: Any],
               let jsonData = try? JSONSerialization.data(withJSONObject: dataObj) {
                remote = try? JSONDecoder().decode(TodayNoteData.self, from: jsonData)
            }

            let merged = remote.map { SharedStore.merge(local: local, remote: $0) } ?? local
            let bodyData = try JSONEncoder().encode(merged)
            let postResult = try await request(base: base, path: path, method: "POST", bearer: bearer, body: bodyData)

            var final = merged
            if let dataObj = postResult["data"] as? [String: Any],
               let jsonData = try? JSONSerialization.data(withJSONObject: dataObj),
               let decoded = try? JSONDecoder().decode(TodayNoteData.self, from: jsonData) {
                final = SharedStore.merge(local: final, remote: decoded)
            }

            SharedStore.replace(with: final)
            AppState.shared.reloadFromDisk()

            let now = Date()
            lastSyncAt = now
            lastSyncError = nil
            syncCount += 1
            UserDefaults.standard.set(now, forKey: Keys.lastAt)
            if syncAgain {
                syncAgain = false
                scheduleSync(reason: .change, delay: .seconds(1))
            }
            return true
        } catch {
            if timeoutCancelRequested && (Task.isCancelled || isCancellation(error)) {
                lastSyncTimedOut = true
                lastSyncError = "서버 응답이 없어요 (시간 초과)"
            } else {
                lastSyncError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            return false
        }
    }

    private func request(base: String, path: String, method: String, bearer: String, body: Data?) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw SyncError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw SyncError.server("서버 응답을 읽지 못했어요") }
        if http.statusCode == 401 {
            if usesGoogle {
                // 한 번 더 토큰을 새로 받아 볼 기회를 준다.
                googleExpiry = Date().addingTimeInterval(-60)
                throw SyncError.googleExpired
            }
            throw SyncError.unauthorized
        }
        var obj: [String: Any] = [:]
        if let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { obj = parsed }
        if !(200..<300).contains(http.statusCode) {
            if http.statusCode == 503, let message = obj["message"] as? String {
                if (obj["error"] as? String) == "google_not_configured" { throw SyncError.googleNotConfigured }
                throw SyncError.server(message)
            }
            throw SyncError.server("서버 오류 (\(http.statusCode))")
        }
        guard !obj.isEmpty else { throw SyncError.server("서버 응답을 읽지 못했어요") }
        if (obj["ok"] as? Bool) == false {
            if (obj["error"] as? String) == "google_not_configured" { throw SyncError.googleNotConfigured }
            throw SyncError.server((obj["message"] as? String) ?? (obj["error"] as? String) ?? "서버가 요청을 거절했어요")
        }
        return obj
    }
}
