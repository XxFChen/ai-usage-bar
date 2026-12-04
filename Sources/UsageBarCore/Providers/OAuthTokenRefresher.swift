import Foundation

public struct OAuthRefreshResult: Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let idToken: String?
    public let expiresInSeconds: Double?
}

public enum OAuthTokenRefresher {
    public static let codexClientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    public static let claudeClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"

    private struct TokenResponse: Decodable {
        let access_token: String?
        let refresh_token: String?
        let id_token: String?
        let expires_in: Double?
    }

    public static func refreshCodexToken(
        refreshToken: String,
        httpClient: any HTTPClient,
        tokenURL: URL = URL(string: "https://auth.openai.com/oauth/token")!
    ) async throws -> OAuthRefreshResult {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let payload: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": codexClientID
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return try await executeRefresh(request: request, httpClient: httpClient)
    }

    public static func refreshClaudeToken(
        refreshToken: String,
        httpClient: any HTTPClient,
        tokenURL: URL = URL(string: "https://platform.claude.com/v1/oauth/token")!
    ) async throws -> OAuthRefreshResult {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let payload: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": claudeClientID
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return try await executeRefresh(request: request, httpClient: httpClient)
    }

    public static func refreshGoogleToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String?,
        httpClient: any HTTPClient,
        tokenURL: URL = URL(string: "https://oauth2.googleapis.com/token")!
    ) async throws -> OAuthRefreshResult {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: clientID)
        ]
        if let clientSecret, !clientSecret.isEmpty {
            items.append(URLQueryItem(name: "client_secret", value: clientSecret))
        }
        var components = URLComponents()
        components.queryItems = items
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        return try await executeRefresh(request: request, httpClient: httpClient)
    }

    private static func executeRefresh(
        request: URLRequest,
        httpClient: any HTTPClient
    ) async throws -> OAuthRefreshResult {
        let (data, response) = try await httpClient.data(for: request)
        guard (200...299).contains(response.statusCode) else {
            throw ProviderFetchError.unauthorized
        }
        guard let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data),
              let accessToken = decoded.access_token,
              !accessToken.isEmpty else {
            throw ProviderFetchError.unauthorized
        }
        return OAuthRefreshResult(
            accessToken: accessToken,
            refreshToken: decoded.refresh_token,
            idToken: decoded.id_token,
            expiresInSeconds: decoded.expires_in
        )
    }
}
