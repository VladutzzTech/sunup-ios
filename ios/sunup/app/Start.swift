import SwiftUI
import UIKit

@MainActor
final class StartModel: ObservableObject {
    @Published var code: Account.DeviceCode?
    @Published var status = ""
    @Published var failed = false
    @Published var busy = false
    @Published var starting = false
    @Published var signedIn = TokenStore.load() != nil
    /// Only for the greeting; the game gets its name from the session.
    @Published var player = UserDefaults.standard.string(forKey: "player")
    private let play: (GameSession) throws -> Void
    private var work: Task<Void, Never>?

    init(play: @escaping (GameSession) throws -> Void) { self.play = play }

    func start() {
        guard !busy else { return }
        failed = false
        guard Game.hasFiles else {
            fail("The Minecraft 26.4.1 files are not on this device yet.")
            return
        }
        busy = true
        work = Task {
            defer { busy = false; starting = false; code = nil }
            do {
                let session: GameSession
                if let token = TokenStore.load() {
                    status = "Signing in…"
                    session = try await Account.resume(token)
                } else {
                    status = "Getting a sign-in code…"
                    let code = try await Account.requestCode()
                    self.code = code
                    status = "Waiting for you to enter the code…"
                    session = try await Account.finish(code)
                }
                try Task.checkCancellation()
                signedIn = true
                remember(session.name)
                code = nil
                starting = true
                status = "The screen may go dark for a few seconds."
                // Lets the sunrise finish: the game holds the main thread once it starts.
                try await Task.sleep(nanoseconds: 1_100_000_000)
                // The game takes over the scene as if it were in front, so wait until it is.
                while UIApplication.shared.applicationState != .active {
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
                try play(session)
            } catch {
                if (error as? AccountError)?.signInAgain == true { signOut() }
                // The token is saved before the account is checked: offer Sign out for a wrong one.
                signedIn = TokenStore.load() != nil
                if Task.isCancelled { status = "" } else { fail(error.localizedDescription) }
            }
        }
    }

    func cancel() { work?.cancel() }

    func hold(_ reason: String) { fail(reason) }

    func signOut() {
        TokenStore.clear()
        remember(nil)
        signedIn = false
        failed = false
        status = ""
    }

    private func fail(_ message: String) {
        status = message
        failed = true
    }

    private func remember(_ name: String?) {
        player = name
        UserDefaults.standard.set(name, forKey: "player")
    }
}

enum Ink {
    static let text = Color(hex: 0xF6F1EA)
    static let soft = Color(hex: 0xC3C9D6)
    static let ember = Color(hex: 0xFFB66B)
    static let onEmber = Color(hex: 0x24130A)
    static let alert = Color(hex: 0xFF9C8A)
    static let veil = Color(hex: 0x060B16)
    static let card = Color.white.opacity(0.08)
}

enum Page: String, CaseIterable, Identifiable {
    case play = "Play", addOns = "Add-ons", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .play: return "play.fill"
        case .addOns: return "puzzlepiece.extension.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct StartView: View {
    @ObservedObject var model: StartModel
    @StateObject private var addOns = AddOnsModel()
    @StateObject private var settings = SettingsModel()
    @State var page = Page.play
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    /// How far the sun is up: it follows the way to the game.
    private var light: Double {
        if model.starting { return 1 }
        if !arrived { return 0 }
        if model.code != nil { return 0.34 }
        return model.signedIn ? 0.62 : 0.12
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Dawn(light: light)
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.1), value: light)
                .ignoresSafeArea()
            LinearGradient(stops: [
                .init(color: Ink.veil.opacity(0.86), location: 0),
                .init(color: Ink.veil.opacity(0.7), location: 0.36),
                .init(color: Ink.veil.opacity(0), location: 0.68),
            ], startPoint: .leading, endPoint: .trailing)
            .ignoresSafeArea()

            if page != .play { Ink.veil.opacity(0.72).ignoresSafeArea() }

            HStack(spacing: 0) {
                // Nothing to switch to while signing in or starting.
                if !model.busy { rail }
                switch page {
                case .play:
                    ViewThatFits(in: .vertical) {
                        panel
                        ScrollView { panel }.scrollBounceBehavior(.basedOnSize)
                    }
                    .frame(maxWidth: 440, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                case .addOns:
                    AddOnsView(model: addOns).modifier(Sheet())
                case .settings:
                    SettingsView(model: settings).modifier(Sheet())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .animation(.easeOut(duration: 0.24), value: model.code?.userCode)
        .animation(.easeOut(duration: 0.24), value: model.busy)
        .onAppear { arrived = true }
    }

    private var rail: some View {
        VStack(spacing: 8) {
            ForEach(Page.allCases) { item in
                Button { page = item } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.title3)
                        Text(item.rawValue).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(page == item ? Ink.ember : Ink.soft)
                    .frame(width: 76, height: 64)
                    .background(page == item ? Ink.card : .clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .padding(.leading, 12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let code = model.code { signIn(code) } else { home }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sunup")
                .font(.system(size: 58, weight: .heavy)).fontWidth(.expanded)
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(Ink.text)
                .accessibilityAddTraits(.isHeader)
            Text("Minecraft: Java Edition 26.4.1")
                .font(.body.weight(.medium)).foregroundStyle(Ink.soft)

            Text(greeting)
                .font(.title3.weight(.semibold)).foregroundStyle(Ink.text)
                .padding(.top, 36)
            detail.padding(.top, 4)

            HStack(spacing: 12) {
                Button { play() } label: {
                    HStack(spacing: 10) {
                        if model.busy {
                            ProgressView().tint(Ink.onEmber)
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(model.signedIn ? "Play" : "Sign in and play")
                    }
                }
                .buttonStyle(Main())
                .disabled(model.busy)
                if model.signedIn && !model.busy {
                    Button("Sign out") { model.signOut() }.buttonStyle(Quiet())
                } else if model.busy && !model.starting {
                    Button("Cancel") { model.cancel() }.buttonStyle(Quiet())
                }
            }
            .padding(.top, 20)
        }
    }

    private func play() {
        // The game rewrites the files an install is still changing.
        if let installing = addOns.installing {
            model.hold("\(installing.title) is still installing. Wait for it, or cancel it in Add-ons.")
        } else { model.start() }
    }

    private var greeting: String {
        if model.starting { return "Starting Minecraft" }
        if model.signedIn { return model.player.map { "Welcome back, \($0)" } ?? "Welcome back" }
        return "Sign in to start playing"
    }

    @ViewBuilder private var detail: some View {
        if model.failed {
            Label(model.status, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(Ink.alert)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(model.status.isEmpty ? idle : model.status)
                .font(.callout).foregroundStyle(Ink.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var idle: String {
        model.signedIn ? "Your worlds are on this device."
            : "Use the Microsoft account that owns Java Edition."
    }

    private func signIn(_ code: Account.DeviceCode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Enter this code on Microsoft's page")
                .font(.title3.weight(.semibold)).foregroundStyle(Ink.text)
                .accessibilityAddTraits(.isHeader)
            Text(code.userCode)
                .font(.system(size: 52, weight: .bold, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(Ink.ember)
                .textSelection(.enabled)
                .speechSpellsOutCharacters()
                .padding(.vertical, 14)
            Text("Then come back here. Minecraft starts by itself.")
                .font(.callout).foregroundStyle(Ink.soft)
            HStack(spacing: 12) {
                Button("Copy code and open Microsoft") {
                    UIPasteboard.general.string = code.userCode
                    openURL(code.page)
                }
                .buttonStyle(Main())
                Button("Cancel") { model.cancel() }.buttonStyle(Quiet())
            }
            .padding(.top, 24)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Ink.soft)
                Text(model.status).font(.footnote).foregroundStyle(Ink.soft)
            }
            .padding(.top, 16)
        }
    }
}

struct PageTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.title.weight(.heavy)).fontWidth(.expanded).lineLimit(1)
            .foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
    }
}

/// A page beside the rail, wide enough to read but not stretched across an iPad.
private struct Sheet: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 24).padding(.top, 16)
            .frame(maxWidth: .infinity)
    }
}

private struct Main: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold)).foregroundStyle(Ink.onEmber)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 24).frame(minHeight: 52)
            .background(Ink.ember, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Quiet: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold)).foregroundStyle(Ink.text)
            .lineLimit(1)
            .padding(.horizontal, 16).frame(minHeight: 52)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
