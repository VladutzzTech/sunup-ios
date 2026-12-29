import UIKit

/// Looks for a newer Sunup in the project's source file, which SideStore and AltStore read too.
/// A build signed for this very device has a feed of its own, whose updates iOS installs itself. For any
/// other build one of the `Installer` apps has to do it, since iOS only installs what is signed for the device.
@MainActor
final class UpdateModel: ObservableObject {
    struct Release: Decodable, Equatable {
        let version: String
        let buildVersion: String
        let downloadURL: URL
        let minOSVersion: String?
        /// What iOS's own installer reads. Only in the feed of a build signed for its devices.
        let manifestURL: URL?
    }
    /// The apps that sign an IPA with the user's own Apple account and install it. The raw value is the scheme,
    /// which Info.plist has to list too.
    enum Installer: String, CaseIterable, Identifiable {
        case sideInstaller = "sideinstaller", sideStore = "sidestore", altStore = "altstore"
        var id: Self { self }
        var name: String {
            switch self {
            case .sideInstaller: "SideInstaller"
            case .sideStore: "SideStore"
            case .altStore: "AltStore"
            }
        }
        @MainActor var isHere: Bool { UIApplication.shared.canOpenURL(URL(string: "\(rawValue)://")!) }
    }
    enum State: Equatable { case unknown, checking, current, failed, ready(Release) }

    @Published private(set) var state = State.unknown
    /// None of the `Installer` apps is on this device.
    @Published var needsInstaller = false
    /// More than one is: the user picks.
    @Published var choosing = false
    @Published private(set) var installers: [Installer] = []
    /// iOS is asking whether to install the update.
    @Published var installing = false

    private struct Source: Decodable {
        struct App: Decodable { let bundleIdentifier: String; let versions: [Release] }
        let apps: [App]
    }
    /// build.sh writes it to the Info.plist of a build signed for its devices.
    private nonisolated static let ownFeed = (Bundle.main.object(forInfoDictionaryKey: "UpdateFeed") as? String)
        .flatMap { $0.isEmpty ? nil : URL(string: $0) }
    nonisolated static let source = ownFeed ?? URL(
        string: "https://raw.githubusercontent.com/VladutzzTech/sunup-ios/sunup/ios/sunup/source.json")!
    nonisolated static let guide = URL(string: "https://github.com/VladutzzTech/sunup-ios#get-it-without-building")!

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
               Self.trusts(newest) {
                state = .ready(newest)
            } else { state = .current }
        } catch { state = .failed }
    }

    /// Has iOS or an `Installer` app put the new version over this one, which keeps its files.
    func install() async {
        guard let release else { return }
        if Self.ownFeed != nil, let manifest = release.manifestURL {
            var link = URLComponents()
            link.scheme = "itms-services"
            link.host = ""
            link.queryItems = [URLQueryItem(name: "action", value: "download-manifest"),
                               URLQueryItem(name: "url", value: manifest.absoluteString)]
            if let url = link.url, await UIApplication.shared.open(url) { installing = true; return }
        }
        installers = Installer.allCases.filter(\.isHere)
        switch installers.count {
        case 0: needsInstaller = true
        case 1: await install(with: installers[0])
        default: choosing = true
        }
    }

    func install(with installer: Installer) async {
        guard let release else { return }
        var link = URLComponents()
        link.scheme = installer.rawValue
        link.host = "install"
        link.queryItems = [URLQueryItem(name: "url", value: release.downloadURL.absoluteString)]
        if let url = link.url, await UIApplication.shared.open(url) { return }
        needsInstaller = true
    }

    /// The public feed may only point at GitHub, and a build's own feed only at the server it is on.
    private static func trusts(_ release: Release) -> Bool {
        let host = ownFeed?.host ?? "github.com"
        return [release.downloadURL, release.manifestURL].compactMap { $0 }
            .allSatisfy { $0.scheme == "https" && $0.host == host }
    }

    private static func runs(_ least: String?) -> Bool {
        least.map { UIDevice.current.systemVersion.compare($0, options: .numeric) != .orderedAscending } ?? true
    }
}
