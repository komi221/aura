import SwiftUI
import StoreKit
import MediaPlayer
import CryptoKit

// MARK: - Models
struct Resource: Codable, Identifiable, Hashable {
    let id: String
    let attributes: Attrs?
    struct Attrs: Codable, Hashable {
        let name: String?
        let artistName: String?
        let artwork: Art?
        let playParams: PP?
    }
    struct Art: Codable, Hashable { let url: String }
    struct PP: Codable, Hashable { let id: String?; let kind: String? }

    var title: String { attributes?.name ?? "" }
    var artist: String { attributes?.artistName ?? "" }
    var params: MPMusicPlayerPlayParameters? {
        guard let p = attributes?.playParams, let id = p.id, let kind = p.kind else { return nil }
        return MPMusicPlayerPlayParameters(dictionary: ["id": id, "kind": kind])
    }
    func art(_ s: Int) -> URL? {
        guard let u = attributes?.artwork?.url else { return nil }
        return URL(string: u.replacingOccurrences(of: "{w}", with: "\(s)").replacingOccurrences(of: "{h}", with: "\(s)"))
    }
}
struct Page: Decodable { let data: [Resource] }
struct ChartResp: Decodable { let results: [String: [Page]] }
struct SearchResp: Decodable { let results: [String: Page] }
struct StorefrontResp: Decodable { struct D: Decodable { let id: String }; let data: [D] }

struct Fail: LocalizedError {
    let m: String
    init(_ m: String) { self.m = m }
    var errorDescription: String? { m }
}
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }

// MARK: - Developer token (ES256 JWT, 기기 안에서 생성)
enum JWT {
    static func make(team: String, key: String, p8: String) throws -> String {
        func b64(_ d: Data) -> String {
            d.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        let now = Int(Date().timeIntervalSince1970)
        let head = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": key])
        let body = try JSONSerialization.data(withJSONObject: ["iss": team, "iat": now, "exp": now + 15_000_000] as [String: Any])
        let input = b64(head) + "." + b64(body)
        let pk = try P256.Signing.PrivateKey(pemRepresentation: p8)
        let sig = try pk.signature(for: Data(input.utf8))
        return input + "." + b64(sig.rawRepresentation)
    }
}

// MARK: - App state / API
@MainActor
final class AppState: ObservableObject {
    @Published var ready = false
    @Published var busy = false
    @Published var error: String?
    let player = Player()
    private let ud = UserDefaults.standard

    init() { ready = ud.string(forKey: "dev") != nil && ud.string(forKey: "usr") != nil }

    func connect(team: String, key: String, p8: String) async {
        busy = true; error = nil
        defer { busy = false }
        do {
            let dev = try JWT.make(team: team.trimmed, key: key.trimmed, p8: p8.trimmed)
            guard await SKCloudServiceController.requestAuthorization() == .authorized else {
                throw Fail("설정에서 미디어 및 Apple Music 접근을 허용해 주세요")
            }
            _ = await MPMediaLibrary.requestAuthorization()
            let caps = try await SKCloudServiceController().requestCapabilities()
            guard caps.contains(.musicCatalogPlayback) else { throw Fail("재생하려면 Apple Music 구독이 필요해요") }
            let usr = try await SKCloudServiceController().requestUserToken(forDeveloperToken: dev)
            ud.set(dev, forKey: "dev"); ud.set(usr, forKey: "usr")
            let sf: StorefrontResp = try await get("/v1/me/storefront")
            ud.set(sf.data.first?.id ?? "us", forKey: "sf")
            ready = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    func signOut() {
        player.mp.stop()
        for k in ["dev", "usr", "sf"] { ud.removeObject(forKey: k) }
        ready = false
    }

    func catalog(_ p: String) -> String { "/v1/catalog/\(ud.string(forKey: "sf") ?? "us")\(p)" }

    func get<T: Decodable>(_ path: String, _ q: [String: String] = [:]) async throws -> T {
        var c = URLComponents(string: "https://api.music.apple.com" + path)!
        c.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: c.url!)
        r.setValue("Bearer " + (ud.string(forKey: "dev") ?? ""), forHTTPHeaderField: "Authorization")
        r.setValue(ud.string(forKey: "usr"), forHTTPHeaderField: "Music-User-Token")
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let code = (resp as? HTTPURLResponse)?.statusCode, code == 401 || code == 403 {
            ready = false
            throw Fail("토큰이 거부됐어요 (\(code)). Team ID, Key ID, .p8 키를 확인해 주세요")
        }
        return try JSONDecoder().decode(T.self, from: d)
    }
}

// MARK: - Player (Apple Music 재생은 시스템 플레이어가 담당)
@MainActor
final class Player: ObservableObject {
    let mp = MPMusicPlayerController.applicationMusicPlayer
    @Published var title = ""
    @Published var artist = ""
    @Published var artURL: URL?
    @Published var art: UIImage?
    @Published var playing = false

    var hasItem: Bool { !title.isEmpty }
    var duration: TimeInterval { max(mp.nowPlayingItem?.playbackDuration ?? 0, 1) }
    var time: TimeInterval { mp.currentPlaybackTime.isFinite ? mp.currentPlaybackTime : 0 }

    init() {
        mp.beginGeneratingPlaybackNotifications()
        for n in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange,
                  .MPMusicPlayerControllerPlaybackStateDidChange] {
            NotificationCenter.default.addObserver(forName: n, object: mp, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sync() }
            }
        }
    }

    func sync() {
        playing = mp.playbackState == .playing
        guard let i = mp.nowPlayingItem else { return }
        title = i.title ?? title
        artist = i.artist ?? artist
        if let ui = i.artwork?.image(at: CGSize(width: 600, height: 600)) { art = ui; artURL = nil }
    }

    func play(_ list: [Resource], from r: Resource) {
        let ps = list.compactMap(\.params)
        guard let start = r.params, !ps.isEmpty else { return }
        let q = MPMusicPlayerPlayParametersQueueDescriptor(playParametersQueue: ps)
        q.startItemPlayParameters = start
        title = r.title; artist = r.artist; artURL = r.art(600); art = nil
        mp.setQueue(with: q)
        mp.play()
        playing = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func toggle() {
        if playing { mp.pause() } else { mp.play() }
        playing.toggle()
    }
    func next() { mp.skipToNextItem() }
    func prev() { if mp.currentPlaybackTime > 3 { mp.skipToBeginning() } else { mp.skipToPreviousItem() } }
}
