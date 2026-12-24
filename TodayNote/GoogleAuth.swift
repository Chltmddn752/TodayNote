import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

struct GoogleAuthResult {
    let email: String
    let idToken: String
    let refreshToken: String?
    let expiry: Date
}

enum GoogleAuthError: LocalizedError {
    case invalidClientID
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .invalidClientID: return "Google OAuth Client ID 형식이 올바르지 않아요 (.apps.googleusercontent.com으로 끝나야 해요)"
        case .cancelled: return "Google 로그인을 취소했어요"
        case .failed(let message): return message
        }
    }
}

/// Google OAuth 2.0 (iOS 설치형 앱, PKCE) 로그인.
/// 설정에 넣은 OAuth Client ID로 ASWebAuthenticationSession을 열어 인증 코드를 받고 토큰으로 바꾼다.
@MainActor
final class GoogleAuthCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleAuthCoordinator()

    private var session: ASWebAuthenticationSession?

    func signIn(clientID: String) async throws -> GoogleAuthResult {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let reversed = Self.reversedClientID(from: trimmed) else { throw GoogleAuthError.invalidClientID }

        let verifier = Self.randomURLSafeString(length: 64)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let redirect = "\(reversed):/oauthredirect"

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        comps?.queryItems = [
            URLQueryItem(name: "client_id", value: trimmed),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account")
        ]
        guard let authURL = comps?.url else { throw GoogleAuthError.failed("로그인 주소를 만들지 못했어요") }

        let callback = try await startSession(url: authURL, scheme: reversed)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw GoogleAuthError.failed("Google 로그인 실패: \(error)")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw GoogleAuthError.failed("로그인 응답에 인증 코드가 없어요")
        }
        return try await exchange(code: code, clientID: trimmed, redirect: redirect, verifier: verifier)
    }

    // MARK: - 세션

    private func startSession(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callbackURL, error in
                if let error {
                    let ns = error as NSError
                    if ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: GoogleAuthError.cancelled)
                    } else {
                        continuation.resume(throwing: GoogleAuthError.failed(error.localizedDescription))
                    }
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: GoogleAuthError.failed("로그인 응답을 받지 못했어요"))
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                continuation.resume(throwing: GoogleAuthError.failed("로그인 창을 열지 못했어요"))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
                return window
            }
        }
        return ASPresentationAnchor()
    }

    // MARK: - 토큰 교환

    private func exchange(code: String, clientID: String, redirect: String, verifier: String) async throws -> GoogleAuthResult {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GoogleAuthError.failed("Google 토큰 교환에 실패했어요")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = obj["id_token"] as? String,
              let email = Self.email(fromIDToken: idToken) else {
            throw GoogleAuthError.failed("Google 계정 정보를 읽지 못했어요")
        }
        let expiresIn = (obj["expires_in"] as? Double) ?? 3600
        return GoogleAuthResult(email: email, idToken: idToken, refreshToken: obj["refresh_token"] as? String,
                                expiry: Date().addingTimeInterval(expiresIn))
    }

    // MARK: - 도우미

    static func reversedClientID(from clientID: String) -> String? {
        guard let range = clientID.range(of: ".apps.googleusercontent.com") else { return nil }
        let prefix = String(clientID[..<range.lowerBound])
        guard !prefix.isEmpty else { return nil }
        return "com.googleusercontent.apps." + prefix
    }

    static func email(fromIDToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
        payload = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["email"] as? String
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func randomURLSafeString(length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String(bytes.map { alphabet[Int($0) % alphabet.count] })
    }
}
