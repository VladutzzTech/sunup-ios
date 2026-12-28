import SwiftUI
import UIKit

@_silgen_name("horizon_ios_run")
func horizon_ios_run(_ argc: Int32, _ argv: UnsafePointer<UnsafePointer<CChar>?>?) -> Never

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _: UIApplication, configurationForConnecting session: UISceneSession,
        options _: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo _: UISceneSession, options _: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let model = StartModel { [weak window] session in
            try Game.start(session) { window?.isHidden = true }
        }
        window.rootViewController = UIHostingController(rootView: StartView(model: model))
        window.makeKeyAndVisible()
        self.window = window
    }
}

enum Game {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let resources = documents.appendingPathComponent("resources", isDirectory: true)

    static var hasFiles: Bool {
        let entries = try? FileManager.default.contentsOfDirectory(atPath: resources.path)
        return !(entries ?? []).isEmpty
    }

    /// Hands the session over in a private file, which the game deletes as it reads it.
    static func start(_ session: GameSession, hide: @escaping () -> Void) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("session.json")
        try? FileManager.default.removeItem(at: file)
        guard FileManager.default.createFile(
            atPath: file.path, contents: try JSONEncoder().encode(session),
            attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete]
        ) else { throw AccountError(message: "The session could not be handed to the game.") }

        FileManager.default.changeCurrentDirectoryPath(documents.path)
        let arguments = ["--resources", resources.path, "--home", documents.path,
                         "--game-dir", documents.path, "--session-file", file.path]
        // Outside UIKit's own callout: the game turns the main run loop itself and never returns.
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            // Errors before the game opens its own log only go to stderr.
            freopen(documents.appendingPathComponent("stderr.log").path, "w", stderr)
            setvbuf(stderr, nil, _IONBF, 0)
            hide()
            let pointers = arguments.map { UnsafePointer(strdup($0)) }
            pointers.withUnsafeBufferPointer { horizon_ios_run(Int32($0.count), $0.baseAddress) }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
