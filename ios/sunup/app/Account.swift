import Foundation
import Security

/// What the game's `--session-file` takes (docs/api/launch.md).
struct GameSession: Encodable {
    let name: String
    let uuid: String
    let accessToken: String
    let userType = "msa"

    enum CodingKeys: String, CodingKey {
        case name, uuid
        case accessToken = "access_token"
        case userType = "user_type"
    }
}

struct AccountError: LocalizedError {
    let message: String
    /// The saved sign-in no longer works, so the player has to sign in again.
    var signInAgain = false
    var errorDescription: String? { message }
}

/// The Microsoft refresh token. It is only ever stored in the Keychain.
enum TokenStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "sunup.microsoft",
        kSecAttrAccount as String: "refresh-token",
    ]

    static func load() -> String? {
        var read = query
        read[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(read as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) throws {
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw AccountError(message: "The sign-in could not be saved to the Keychain (\(status)).")
        }
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}

/// Microsoft device-code sign-in, then Xbox Live, XSTS and Minecraft. The last step reads the
/// Minecraft profile, which only an account that owns Java Edition has.
enum Account {
    struct DeviceCode {
        let userCode: String
        let page: URL
        let deviceCode: String
        let interval: UInt64
        let expires: Date
    }

    /// The builder's own Azure app, which build.sh writes to the Info.plist (see the README).
    private static let client = Bundle.main.object(forInfoDictionaryKey: "MicrosoftClientID") as? String ?? ""
    private static let scope = "XboxLive.signin offline_access"
    private static let service = "https://login.microsoftonline.com/consumers/oauth2/v2.0"
    private static let tokenURL = service + "/token"

    static func requestCode() async throws -> DeviceCode {
        guard !client.isEmpty else {
            throw AccountError(message: "This build has no Microsoft client ID, so it can't sign in.")
        }
        let (_, json) = try await form(service + "/devicecode", ["client_id": client, "scope": scope])
        guard let user = json["user_code"] as? String, let device = json["device_code"] as? String,
              let page = (json["verification_uri"] as? String).flatMap(URL.init(string:)) else {
            throw AccountError(message: "Microsoft did not return a sign-in code.")
        }
        let interval = (json["interval"] as? NSNumber)?.uint64Value ?? 5
        let life = (json["expires_in"] as? NSNumber)?.doubleValue ?? 900
        return DeviceCode(userCode: user, page: page, deviceCode: device,
                          interval: max(interval, 1), expires: Date().addingTimeInterval(life))
    }

    /// Waits for the player to enter the code, then signs in to Minecraft.
    static func finish(_ code: DeviceCode) async throws -> GameSession {
        var wait = code.interval
        while Date() < code.expires {
            try await Task.sleep(nanoseconds: wait * 1_000_000_000)
            let status: Int, json: [String: Any]
            do {
                (status, json) = try await form(tokenURL, [
                    "client_id": client, "device_code": code.deviceCode,
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                ])
            } catch let error as URLError where error.code != .cancelled {
                continue // The player is in the browser, so iOS may have dropped the connection.
            }
            if json["access_token"] is String { return try await minecraft(json) }
            if status == 429 || status >= 500 { continue }
            switch json["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": wait += 5
            case let error: throw AccountError(message: "Microsoft sign-in failed: \(error ?? "unknown error").")
            }
        }
        throw AccountError(message: "The sign-in code expired.")
    }

    /// A fresh Minecraft session from the saved refresh token.
    static func resume(_ refreshToken: String) async throws -> GameSession {
        let (status, json) = try await form(tokenURL, [
            "client_id": client, "refresh_token": refreshToken,
            "grant_type": "refresh_token", "scope": scope,
        ])
        guard json["access_token"] is String else {
            guard json["error"] as? String == "invalid_grant" else {
                throw AccountError(message: "Microsoft could not sign you in right now (\(status)). Try again.")
            }
            throw AccountError(message: "Your sign-in has expired. Sign in again.", signInAgain: true)
        }
        return try await minecraft(json)
    }

    private static func minecraft(_ token: [String: Any]) async throws -> GameSession {
        guard let access = token["access_token"] as? String else {
            throw AccountError(message: "Microsoft returned no access token.")
        }
        if let refresh = token["refresh_token"] as? String { try TokenStore.save(refresh) }

        let (xblStatus, xbl) = try await post("https://user.auth.xboxlive.com/user/authenticate", [
            "Properties": ["AuthMethod": "RPS", "SiteName": "user.auth.xboxlive.com",
                           "RpsTicket": "d=\(access)"],
            "RelyingParty": "http://auth.xboxlive.com", "TokenType": "JWT",
        ])
        guard let xblToken = xbl["Token"] as? String,
              let claims = xbl["DisplayClaims"] as? [String: Any],
              let hash = (claims["xui"] as? [[String: Any]])?.first?["uhs"] as? String else {
            throw AccountError(message: "Xbox Live refused the sign-in (\(xblStatus)).")
        }
        let (xstsStatus, xsts) = try await post("https://xsts.auth.xboxlive.com/xsts/authorize", [
            "Properties": ["SandboxId": "RETAIL", "UserTokens": [xblToken]],
            "RelyingParty": "rp://api.minecraftservices.com/", "TokenType": "JWT",
        ])
        guard let xstsToken = xsts["Token"] as? String else {
            let code = (xsts["XErr"] as? NSNumber).map { ", XErr \($0)" } ?? ""
            throw AccountError(message: "Xbox Live refused this account (\(xstsStatus)\(code)).")
        }
        let (loginStatus, login) = try await post(
            "https://api.minecraftservices.com/authentication/login_with_xbox",
            ["identityToken": "XBL3.0 x=\(hash);\(xstsToken)"])
        guard let bearer = login["access_token"] as? String else {
            throw AccountError(message: "Minecraft refused the sign-in (\(loginStatus)).")
        }
        var request = URLRequest(url: URL(string: "https://api.minecraftservices.com/minecraft/profile")!)
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (profileStatus, profile) = try await send(request)
        guard profileStatus == 200, let name = profile["name"] as? String,
              let id = profile["id"] as? String else {
            throw AccountError(message: profileStatus == 404
                ? "This account does not own Minecraft: Java Edition."
                : "The Minecraft profile could not be read (\(profileStatus)).")
        }
        return GameSession(name: name, uuid: id, accessToken: bearer)
    }

    private static func form(_ url: String, _ fields: [String: String]) async throws -> (Int, [String: Any]) {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return try await send(request)
    }

    private static func post(_ url: String, _ json: [String: Any]) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        return try await send(request)
    }

    private static func send(_ request: URLRequest) async throws -> (Int, [String: Any]) {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, json)
    }
}
