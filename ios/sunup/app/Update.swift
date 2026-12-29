import UIKit

/// Looks for a newer Sunup in the project's source file, which SideStore and AltStore read too.
/// iOS doesn't let an app replace itself, so one of those two installs what this finds.
@MainActor
final class UpdateModel: ObservableObject {
    struct Release: Decodable, Equatable {
        let version: String
        let buildVersion: String
        let downloadURL: URL
        let minOSVersion: String?
    }
    enum State: Equatable { case unknown, checking, current, failed, ready(Release) }

    @Published private(set) var state = State.unknown
    /// Neither SideStore nor AltStore is on this device.
    @Published var needsStore = false

    private struct Source: Decodable {
        struct App: Decodable { let bundleIdentifier: String; let versions: [Release] }
        let apps: [App]
    }
    nonisolated static let source = URL(
        string: "https://raw.githubusercontent.com/VladutzzTech/sunup-ios/sunup/ios/sunup/source.json")!
    nonisolated static let guide = URL(string: "https://docs.sidestore.io")!

    var release: Release? { if case .ready(let release) = state { release } else { nil } }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        do {
            // Not from the cache: GitHub lets it be a few minutes old already.
            let request = URLRequest(url: Self.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw URLError(.badServerResponse)
            }
            let newest = try JSONDecoder().decode(Source.self, from: data).apps.first?.versions
                .first { Self.runs($0.minOSVersion) }
            let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            if let newest, let new = Int(newest.buildVersion), let old = Int(mine), new > old,
               newest.downloadURL.scheme == "https", newest.downloadURL.host == "github.com" {
                state = .ready(newest)
            } else { state = .current }
        } catch { state = .failed }
    }

    /// Hands the new version to SideStore, or else AltStore. It replaces this app and keeps its files.
    func install() async {
        guard let release else { return }
        for store in ["sidestore", "altstore"] {
            var link = URLComponents()
            link.scheme = store
            link.host = "install"
            link.queryItems = [URLQueryItem(name: "url", value: release.downloadURL.absoluteString)]
            if let url = link.url, await UIApplication.shared.open(url) { return }
        }
        needsStore = true
    }

    private static func runs(_ least: String?) -> Bool {
        least.map { UIDevice.current.systemVersion.compare($0, options: .numeric) != .orderedAscending } ?? true
    }
}
