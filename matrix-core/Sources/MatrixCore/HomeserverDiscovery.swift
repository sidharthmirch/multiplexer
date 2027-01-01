import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Discovers a route for an existing device. A discovery request carries no credentials.
struct HomeserverDiscovery: Sendable {
    struct Change: Equatable, Sendable {
        let address: String
        let fallback: String?
    }

    private struct WellKnown: Decodable {
        struct Homeserver: Decodable { let base_url: String }
        let homeserver: Homeserver
        enum CodingKeys: String, CodingKey { case homeserver = "m.homeserver" }
    }

    private struct Identity: Decodable {
        let user_id: String
        let device_id: String
    }

    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let fetch: Fetch

    init(fetch: Fetch? = nil) { self.fetch = fetch ?? { try await Self.fetchWithoutRedirects($0) } }

    func change(from session: SavedSession, fallback: String?, discover: Bool, syncKeepsFailing: Bool = false) async -> Change? {
        guard !Task.isCancelled, !session.accessToken.isEmpty, !session.deviceId.isEmpty else { return nil }
        let current = Self.httpsBase(session.homeserverUrl)
        if let fallback, let old = Self.httpsBase(fallback), old != current, let current {
            // A disconnected phone must not overwrite its route. The previous route must still
            // answer for this device. A persistent sync failure can occur even if whoami works.
            let currentWorks = syncKeepsFailing ? false : await verifies(session, at: current)
            if !currentWorks, await verifies(session, at: old) {
                return Change(address: old.absoluteString, fallback: nil)
            }
        }
        guard discover, let domain = Self.accountDomain(session.userId),
              let document = await read(WellKnown.self, at: domain.appendingPathComponent(".well-known/matrix/client")),
              let next = Self.httpsBase(document.homeserver.base_url), next != current,
              await verifies(session, at: next) else { return nil }
        return Change(address: next.absoluteString, fallback: current?.absoluteString)
    }

    private func verifies(_ session: SavedSession, at base: URL) async -> Bool {
        let whoami = base.appendingPathComponent("_matrix/client/v3/account/whoami")
        guard let identity = await read(Identity.self, at: whoami, token: session.accessToken) else { return false }
        // Swift String equality is Unicode-canonical. Matrix identifiers must match byte for byte.
        return identity.user_id.utf8.elementsEqual(session.userId.utf8)
            && identity.device_id.utf8.elementsEqual(session.deviceId.utf8)
    }

    private func read<Response: Decodable>(_ type: Response.Type, at url: URL, token: String? = nil) async -> Response? {
        guard !Task.isCancelled else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mux (Matrix client)", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        guard let (body, response) = try? await fetch(request), !Task.isCancelled,
              let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
              body.count <= 64 * 1024 else { return nil }
        return try? JSONDecoder().decode(type, from: body)
    }

    private static func accountDomain(_ user: String) -> URL? {
        guard user.first == "@", let colon = user.firstIndex(of: ":"), user.distance(from: user.startIndex, to: colon) > 1 else { return nil }
        let authority = user[user.index(after: colon)...]
        guard !authority.isEmpty, authority.utf8.allSatisfy({
            switch $0 {
            case 45, 46, 48...57, 58, 65...90, 91, 93, 97...122: return true // DNS, IPv4, IPv6 and port
            default: return false
            }
        }) else { return nil }
        return httpsBase("https://\(authority)")
    }

    private static func httpsBase(_ address: String) -> URL? {
        guard !address.contains("\\"), address.utf8.allSatisfy({ $0 > 32 && $0 != 127 }),
              var parts = URLComponents(string: address), parts.scheme?.lowercased() == "https",
              let host = parts.percentEncodedHost, !host.isEmpty, !host.contains("%"),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        if parts.port == 443 { parts.port = nil }
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        return parts.url
    }

    private static func fetchWithoutRedirects(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 8
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: ConversationRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        #if canImport(FoundationNetworking)
        return try await session.data(for: request)
        #else
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return (Data(), response) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 64 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return (data, response)
        #endif
    }
}
