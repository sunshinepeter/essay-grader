import Foundation
import Security

struct APIError: LocalizedError {
    let statusCode: Int
    let message: String
    var errorDescription: String? { message.isEmpty ? "请求失败（HTTP \(statusCode)）" : message }
}

private struct EmptyBody: Decodable {}

@MainActor
final class APIClient {
    var baseURL: URL
    var token: String?
    var onUnauthorized: (() -> Void)?

    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(baseURL: URL) {
        self.baseURL = baseURL
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        self.encoder = encoder
    }

    func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, authorized: Bool = true) async throws -> T {
        let data = try await send(method, path, body: body, authorized: authorized)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError(statusCode: -1, message: "响应解析失败：\(error.localizedDescription)")
        }
    }

    func requestNoContent(_ method: String, _ path: String, body: [String: Any]? = nil) async throws {
        _ = try await send(method, path, body: body, authorized: true)
    }

    private func send(_ method: String, _ path: String, body: [String: Any]?, authorized: Bool) async throws -> Data {
        let base = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        guard let url = URL(string: base + path) else {
            throw APIError(statusCode: -1, message: "服务器地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authorized, let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(statusCode: -1, message: "网络请求失败：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError(statusCode: -1, message: "服务器响应无效")
        }
        if http.statusCode == 401 && authorized {
            onUnauthorized?()
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(statusCode: http.statusCode, message: Self.parseDetail(data, status: http.statusCode))
        }
        return data
    }

    private static func parseDetail(_ data: Data, status: Int) -> String {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data),
              let dict = json as? [String: Any],
              let detail = dict["detail"] else {
            return "请求失败（HTTP \(status)）"
        }
        if let text = detail as? String { return text }
        if let items = detail as? [[String: Any]] {
            let messages = items.compactMap { $0["msg"] as? String }
            if !messages.isEmpty { return messages.joined(separator: "；") }
        }
        return "请求失败（HTTP \(status)）"
    }
}

enum KeychainStore {
    private static let service = "com.essaygrader.admin.client"

    static func save(_ value: String, forKey key: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}
