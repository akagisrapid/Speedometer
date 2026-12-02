import Foundation
import Observation
import Security

// AT Protocol への最小限のクライアント。
// 使うのはサインイン・トークン更新・レコードの作成/更新/削除だけなので、SDK に依存せず URLSession で書いている。
// Swift の SDK（ATProtoKit など）は OAuth 周りがまだ流動的で、API の変更に引きずられないようにするため。
// OAuth へ移行するときは ATAccount の中身（サインインとトークン付与）だけを差し替えればよい。

// MARK: - エラー

struct XRPCErrorBody: Decodable, Sendable {
    let error: String
    let message: String?
}

enum ATError: LocalizedError {
    case http(status: Int, body: XRPCErrorBody?)
    case invalidResponse
    case notSignedIn
    case handleNotFound(String)
    case pdsNotFound(String)
    case identityMismatch

    var errorDescription: String? {
        switch self {
        case .http(_, let body?) where body.error == "AuthFactorTokenRequired":
            String(localized: "通常のパスワードではなく、アプリパスワードを使ってください。")
        case .http(_, let body?) where body.error == "AuthenticationRequired":
            String(localized: "ハンドルまたはアプリパスワードが正しくありません。")
        case .http(let status, let body):
            body?.message ?? body?.error ?? String(localized: "サーバーエラー（\(status)）")
        case .invalidResponse:
            String(localized: "サーバーからの応答を読み取れませんでした。")
        case .notSignedIn:
            String(localized: "サインインが必要です。")
        case .handleNotFound(let handle):
            String(localized: "ハンドル \(handle) が見つかりませんでした。")
        case .pdsNotFound(let did):
            String(localized: "\(did) のサーバーを特定できませんでした。")
        case .identityMismatch:
            String(localized: "アカウントの照合に失敗しました。")
        }
    }

    /// アクセストークンの期限切れ。リフレッシュして再試行すべきもの
    var isExpiredToken: Bool {
        if case .http(let status, let body) = self {
            return body?.error == "ExpiredToken" || status == 401
        }
        return false
    }
}

// MARK: - XRPC

struct XRPCClient: Sendable {
    let service: URL

    func query<Out: Decodable>(_ nsid: String,
                               parameters: [String: String] = [:],
                               token: String? = nil) async throws -> Out {
        var components = URLComponents(url: endpoint(nsid), resolvingAgainstBaseURL: false)!
        if !parameters.isEmpty {
            components.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        return try await send(request, token: token)
    }

    func procedure<In: Encodable, Out: Decodable>(_ nsid: String,
                                                  input: In,
                                                  token: String? = nil) async throws -> Out {
        var request = URLRequest(url: endpoint(nsid))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(input)
        return try await send(request, token: token)
    }

    /// 入力なしの procedure（refreshSession / deleteSession）
    func procedure<Out: Decodable>(_ nsid: String, token: String?) async throws -> Out {
        var request = URLRequest(url: endpoint(nsid))
        request.httpMethod = "POST"
        return try await send(request, token: token)
    }

    private func endpoint(_ nsid: String) -> URL {
        service.appending(path: "xrpc").appending(path: nsid)
    }

    private func send<Out: Decodable>(_ request: URLRequest, token: String?) async throws -> Out {
        var request = request
        request.timeoutInterval = 20
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ATError.invalidResponse }

        guard (200..<300).contains(http.statusCode) else {
            let body = try? JSONDecoder().decode(XRPCErrorBody.self, from: data)
            throw ATError.http(status: http.statusCode, body: body)
        }

        if Out.self == XRPCEmpty.self {
            return XRPCEmpty() as! Out
        }
        do {
            return try JSONDecoder().decode(Out.self, from: data)
        } catch {
            throw ATError.invalidResponse
        }
    }
}

/// 中身を使わない応答
struct XRPCEmpty: Decodable, Sendable {}

// MARK: - アイデンティティ解決

/// ハンドル → DID → PDS の URL を引く。
/// bsky.social 以外の PDS（自前ホストなど）のアカウントでもサインインできるようにするため。
enum ATIdentityResolver {

    static func resolve(_ input: String) async throws -> (did: String, pds: URL) {
        let identifier = normalize(input)
        let did = identifier.hasPrefix("did:") ? identifier : try await did(forHandle: identifier)
        let pds = try await pds(forDID: did)
        return (did, pds)
    }

    static func normalize(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("@") { s.removeFirst() }
        return s.hasPrefix("did:") ? s : s.lowercased()
    }

    static func did(forHandle handle: String) async throws -> String {
        // 1. HTTPS の well-known（DNS TXT は iOS から引きにくいので先にこちら）
        if let url = URL(string: "https://\(handle)/.well-known/atproto-did"),
           let (data, response) = try? await URLSession.shared.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let text = String(data: data, encoding: .utf8)?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           text.hasPrefix("did:") {
            return text
        }

        // 2. 公開 AppView に解決を頼む（DNS TXT で設定されたハンドルもこちらで解決できる）
        struct Output: Decodable { let did: String }
        do {
            let out: Output = try await XRPCClient(service: ATConfig.publicAppView)
                .query("com.atproto.identity.resolveHandle", parameters: ["handle": handle])
            return out.did
        } catch {
            throw ATError.handleNotFound(handle)
        }
    }

    static func pds(forDID did: String) async throws -> URL {
        let documentURL: URL
        if did.hasPrefix("did:plc:") {
            documentURL = ATConfig.plcDirectory.appending(path: did)
        } else if did.hasPrefix("did:web:") {
            let host = did.dropFirst("did:web:".count)
            guard let url = URL(string: "https://\(host)/.well-known/did.json") else {
                throw ATError.pdsNotFound(did)
            }
            documentURL = url
        } else {
            throw ATError.pdsNotFound(did)
        }

        struct DIDDocument: Decodable {
            struct Service: Decodable {
                let id: String
                let type: String
                let serviceEndpoint: String
            }
            let service: [Service]?
        }

        let (data, _) = try await URLSession.shared.data(from: documentURL)
        guard let document = try? JSONDecoder().decode(DIDDocument.self, from: data),
              let service = document.service?.first(where: {
                  $0.id.hasSuffix("#atproto_pds") && $0.type == "AtprotoPersonalDataServer"
              }),
              let url = URL(string: service.serviceEndpoint) else {
            throw ATError.pdsNotFound(did)
        }
        return url
    }
}

// MARK: - セッション保存

struct ATSession: Codable, Sendable {
    var did: String
    var handle: String
    var pds: URL
    var accessJwt: String
    var refreshJwt: String
}

/// トークンを Keychain に保存する。アプリパスワード自体は保存しない
enum ATSessionStore {
    private static let service = "Speedometer.ATSession"
    private static let account = "default"

    static func load() -> ATSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(ATSession.self, from: data)
    }

    static func save(_ session: ATSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        clear()
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - アカウント

@MainActor
@Observable
final class ATAccount {

    private(set) var session: ATSession?

    var isSignedIn: Bool { session != nil }

    init() {
        session = ATSessionStore.load()
    }

    /// App Password でサインインする
    func signIn(identifier: String, appPassword: String) async throws {
        let (did, pds) = try await ATIdentityResolver.resolve(identifier)

        struct Input: Encodable {
            let identifier: String
            let password: String
        }
        let output: SessionOutput = try await XRPCClient(service: pds).procedure(
            "com.atproto.server.createSession",
            input: Input(identifier: did, password: appPassword)
        )
        guard output.did == did else { throw ATError.identityMismatch }

        let newSession = ATSession(did: output.did, handle: output.handle, pds: pds,
                                   accessJwt: output.accessJwt, refreshJwt: output.refreshJwt)
        ATSessionStore.save(newSession)
        session = newSession
    }

    func signOut() async {
        if let session {
            // 失敗してもローカルのトークンは消す
            let _: XRPCEmpty? = try? await XRPCClient(service: session.pds)
                .procedure("com.atproto.server.deleteSession", token: session.refreshJwt)
        }
        ATSessionStore.clear()
        session = nil
    }

    /// 認証付きの呼び出し。アクセストークンが切れていたら 1 度だけ更新して再試行する
    func withAuth<T>(_ operation: (XRPCClient, ATSession) async throws -> T) async throws -> T {
        guard let current = session else { throw ATError.notSignedIn }
        let client = XRPCClient(service: current.pds)
        do {
            return try await operation(client, current)
        } catch let error as ATError where error.isExpiredToken {
            let refreshed = try await refresh(current)
            return try await operation(client, refreshed)
        }
    }

    private func refresh(_ current: ATSession) async throws -> ATSession {
        do {
            let output: SessionOutput = try await XRPCClient(service: current.pds)
                .procedure("com.atproto.server.refreshSession", token: current.refreshJwt)
            var updated = current
            updated.accessJwt = output.accessJwt
            updated.refreshJwt = output.refreshJwt
            updated.handle = output.handle
            ATSessionStore.save(updated)
            session = updated
            return updated
        } catch {
            // リフレッシュトークンも無効（アプリパスワードが取り消された等）。サインアウト状態に戻す
            ATSessionStore.clear()
            session = nil
            throw ATError.notSignedIn
        }
    }

    private struct SessionOutput: Decodable {
        let did: String
        let handle: String
        let accessJwt: String
        let refreshJwt: String
    }
}

// MARK: - 公開

/// 記録を自分のリポジトリへ書き込む・消す
@MainActor
struct RidePublisher {
    let account: ATAccount

    private struct WriteOutput: Decodable {
        let uri: String
        let cid: String
    }

    /// 未公開なら作成、公開済みなら同じレコードを上書きする
    func publish(_ record: SpeedRecord, trackMode: TrackPublishMode) async throws {
        TrackPrivacy.assignTrimRadiusIfNeeded(to: record)
        let createdAt = record.publishedAt ?? .now
        let payload = RideRecordPayload(record: record, trackMode: trackMode, createdAt: createdAt)

        let output: WriteOutput = try await account.withAuth { client, session in
            if let uri = record.atURI, let rkey = ATURI.recordKey(of: uri) {
                struct Input: Encodable {
                    let repo: String
                    let collection: String
                    let rkey: String
                    let record: RideRecordPayload
                }
                return try await client.procedure(
                    "com.atproto.repo.putRecord",
                    input: Input(repo: session.did, collection: ATConfig.rideCollection,
                                 rkey: rkey, record: payload),
                    token: session.accessJwt)
            } else {
                struct Input: Encodable {
                    let repo: String
                    let collection: String
                    let record: RideRecordPayload
                }
                return try await client.procedure(
                    "com.atproto.repo.createRecord",
                    input: Input(repo: session.did, collection: ATConfig.rideCollection,
                                 record: payload),
                    token: session.accessJwt)
            }
        }

        record.atURI = output.uri
        record.atCID = output.cid
        record.publishedAt = createdAt
        record.publishedWithTrack = payload.track != nil
        record.publishedTrackTrimmed = payload.track != nil && trackMode == .trimmed
    }

    /// 公開を取り消す。リポジトリからは消えるが、すでに他のサービスが取得した複製は残りうる
    func unpublish(_ record: SpeedRecord) async throws {
        guard let uri = record.atURI, let rkey = ATURI.recordKey(of: uri) else { return }

        struct Input: Encodable {
            let repo: String
            let collection: String
            let rkey: String
        }
        let _: XRPCEmpty = try await account.withAuth { client, session in
            try await client.procedure(
                "com.atproto.repo.deleteRecord",
                input: Input(repo: session.did, collection: ATConfig.rideCollection, rkey: rkey),
                token: session.accessJwt)
        }

        record.atURI = nil
        record.atCID = nil
        record.publishedAt = nil
        record.publishedWithTrack = false
        record.publishedTrackTrimmed = false
    }
}

enum ATURI {
    /// at://did:plc:xxx/collection/rkey の rkey
    static func recordKey(of uri: String) -> String? {
        let parts = uri.replacingOccurrences(of: "at://", with: "").split(separator: "/")
        return parts.count == 3 ? String(parts[2]) : nil
    }
}
