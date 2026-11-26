import Foundation

/// The pairing QR payload `{"slyy":1,"url":…,"token":"ppt1.…","exp":…}`.
/// Same strictness as the Host's own parser: only `wss://` (or `ws://` to
/// loopback), only the RACP path, no query or credentials in the URL.
public struct MobilePairing: Equatable, Sendable {
    public static let racpPath = "/v1/racp/ws"
    public let url: URL
    public let token: String
    public let expiresAt: String

    public static func isEndpoint(_ value: String) -> Bool {
        guard let components = URLComponents(string: value), let host = components.host, !host.isEmpty else { return false }
        guard components.path == racpPath, components.query == nil, components.fragment == nil,
              components.user == nil, components.password == nil else { return false }
        switch components.scheme {
        case "wss": return true
        case "ws": return host == "localhost" || host == "::1" || host.range(of: #"^127\.\d+\.\d+\.\d+$"#, options: .regularExpression) != nil
        default: return false
        }
    }

    public static func parse(_ text: String) -> MobilePairing? {
        guard text.count <= 1024, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard Set(object.keys) == ["slyy", "url", "token", "exp"], (object["slyy"] as? NSNumber)?.intValue == 1,
              let url = object["url"] as? String, let token = object["token"] as? String, let exp = object["exp"] as? String,
              isEndpoint(url), let parsed = URL(string: url),
              token.range(of: #"^ppt1\.[A-Za-z0-9_-]{16,128}$"#, options: .regularExpression) != nil else { return nil }
        return MobilePairing(url: parsed, token: token, expiresAt: exp)
    }
}
