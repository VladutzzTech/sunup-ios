import SwiftUI
import UIKit

@MainActor
final class StartModel: ObservableObject {
    @Published var code: Account.DeviceCode?
    @Published var status = ""
    @Published var failed = false
    @Published var busy = false
    @Published var starting = false
    @Published private(set) var installed = Game.hasFiles
    /// How much of the game is downloaded, while it is being installed.
    @Published private(set) var progress: Double?
    @Published private(set) var building = false
    @Published var signedIn = TokenStore.load() != nil
    /// Only for the greeting; the game gets its name from the session.
    @Published var player = UserDefaults.standard.string(forKey: "player")
    private let play: (GameSession) throws -> Void
    private var work: Task<Void, Never>?

    init(play: @escaping (GameSession) throws -> Void) { self.play = play }

    func start() {
        guard !busy else { return }
        failed = false
        // The Files app can add or remove them while Sunup is open.
        installed = Game.hasFiles
        guard installed || GameInstall.tables != nil else {
            fail("The Minecraft 26.4.1 files are not on this device yet.")
            return
        }
        busy = true
        work = Task {
            defer { busy = false; starting = false; code = nil; progress = nil; building = false }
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
                // Only now: the sign-in has shown that this account owns Java Edition.
                if !installed { return try await install() }
                starting = true
                status = "Starting Minecraft. The screen may go dark for a few seconds."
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

    private func install() async throws {
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        try await GameInstall.run { [weak self] step in
            switch step {
            case .downloading(_, of: 0):
                self?.progress = 0
                self?.status = "Connecting to Mojang…"
            case .downloading(let done, let total):
                self?.progress = Double(done) / Double(total)
                self?.status = "Downloaded \(done / 1_000_000) of \(total / 1_000_000) MB. Keep Sunup open."
            case .building:
                self?.building = true
                self?.status = "Setting up the game files…"
            }
        }
        installed = true
        status = "Minecraft is installed."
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
    static let ember = Color(hex: 0xFFB66B)
    static let onEmber = Color(hex: 0x24130A)
    static let alert = Color(hex: 0xFF9C8A)
    static let veil = Color(hex: 0x060B16)
    static let row = Color.white.opacity(0.09)
}

enum Page: Hashable { case home, addOns, settings, search }

struct StartView: View {
    @ObservedObject var model: StartModel
    @StateObject private var addOns = AddOnsModel()
    @StateObject private var settings = SettingsModel()
    @StateObject private var updates = UpdateModel()
    @State var page = Page.home
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var lastPlayed = GameFiles.lastPlayed

    /// How far the sun is up: it follows the way to the game.
    private var light: Double {
        if model.starting { return 1 }
        if !arrived { return 0 }
        if model.code != nil { return 0.34 }
        return model.signedIn ? 0.62 : 0.12
    }

    var body: some View {
        tabs
            .tint(Ink.ember)
            .preferredColorScheme(.dark)
            .statusBarHidden()
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .animation(.easeOut(duration: 0.24), value: model.code?.userCode)
            .animation(.easeOut(duration: 0.24), value: model.busy)
            .onAppear { arrived = true }
            // Add-ons and Search show one shared list, so it is loaded and reports back here, once.
            .onChange(of: page) { if page != .search { addOns.text = "" } }
            .task { await updates.check() }
            .alert("Update with", isPresented: $updates.choosing) {
                ForEach(updates.installers) { installer in
                    Button(installer.name) { Task { await updates.install(with: installer) } }
                }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Pick the app you installed Sunup with. Your worlds stay.")
            }
            .alert("Installer app needed", isPresented: $updates.needsInstaller) {
                Button("How to get it") { openURL(UpdateModel.guide) }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("iOS doesn't let Sunup replace itself. SideInstaller, SideStore or AltStore can do it, and your worlds stay.")
            }
            .alert("Installing the update", isPresented: $updates.installing) {
                Button("OK") {}
            } message: {
                Text("Tap Install when iOS asks. Sunup closes, and its icon shows the progress. Your worlds stay.")
            }
            .task(id: listed) { if listed != nil { await addOns.search() } }
            .alert("Add-ons", isPresented: .init(
                get: { addOns.message != nil }, set: { if !$0 { addOns.message = nil } })) {
                Button("OK") {}
            } message: { Text(addOns.message ?? "") }
    }

    /// What the list should show, or nil while neither of its tabs is open.
    private var listed: String? {
        page == .addOns || page == .search ? "\(addOns.kind.rawValue) \(addOns.text)" : nil
    }

    /// The system's own tab bar: Liquid Glass from iOS 26, the plain one before that.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18, *) {
            TabView(selection: $page) {
                Tab("Home", systemImage: "house.fill", value: Page.home) { home }
                Tab("Add-ons", systemImage: "puzzlepiece.extension.fill", value: Page.addOns) { browse }
                Tab("Settings", systemImage: "gearshape.fill", value: Page.settings) { options }
                Tab(value: Page.search, role: .search) { search }
            }
        } else {
            TabView(selection: $page) {
                home.tabItem { Label("Home", systemImage: "house.fill") }.tag(Page.home)
                browse.tabItem { Label("Add-ons", systemImage: "puzzlepiece.extension.fill") }.tag(Page.addOns)
                options.tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(Page.settings)
                search.tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(Page.search)
            }
        }
    }

    private var browse: some View {
        NavigationStack { AddOnsView(model: addOns).background { scene(dim: 0.66) } }
    }

    private var search: some View {
        NavigationStack {
            AddOnsView(model: addOns, searching: true).background { scene(dim: 0.66) }
                .searchable(text: $addOns.text, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Search Modrinth")
                .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }

    private var options: some View {
        NavigationStack { SettingsView(model: settings, updates: updates).background { scene(dim: 0.66) } }
    }

    private func scene(dim: Double) -> some View {
        ZStack {
            Dawn(light: light).animation(reduceMotion ? nil : .easeInOut(duration: 1.1), value: light)
            Ink.veil.opacity(dim)
        }
        .ignoresSafeArea()
    }

    private var home: some View {
        ViewThatFits(in: .vertical) {
            panel
            ScrollView { panel }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 460, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                scene(dim: 0)
                LinearGradient(stops: [
                    .init(color: Ink.veil.opacity(0.8), location: 0),
                    .init(color: Ink.veil.opacity(0.6), location: 0.36),
                    .init(color: Ink.veil.opacity(0), location: 0.68),
                ], startPoint: .leading, endPoint: .trailing)
                .ignoresSafeArea()
            }
        }
        // Nothing to switch to while signing in or starting.
        .toolbar(model.busy ? .hidden : .visible, for: .tabBar)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let code = model.code { signIn(code) } else { welcome }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The logo is Jersey 10, a pixel font. Everything else is the system font.
            Text("Sunup")
                .font(.custom("Jersey10-Regular", size: 96, relativeTo: .largeTitle))
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Text("Minecraft: Java Edition 26.4.1").foregroundStyle(.secondary)
            detail.padding(.top, 20)
            if let progress = model.progress {
                ProgressView(value: progress).tint(Ink.ember).frame(maxWidth: 320).padding(.top, 12)
                    .accessibilityLabel("Download")
            }
            HStack(spacing: 12) {
                Button { play() } label: {
                    HStack(spacing: 8) {
                        if model.busy {
                            ProgressView().tint(Ink.onEmber)
                        } else {
                            Image(systemName: model.installed ? "play.fill" : "arrow.down.circle.fill")
                        }
                        Text(action)
                    }
                    .fontWeight(.semibold).foregroundStyle(Ink.onEmber).padding(.horizontal, 12)
                }
                .glass(prominent: true)
                .disabled(model.busy)
                if model.signedIn && !model.busy {
                    Button("Sign out") { model.signOut() }.glass()
                } else if model.busy && !model.starting && !model.building {
                    Button("Cancel") { model.cancel() }.glass()
                }
            }
            .controlSize(.large)
            .padding(.top, 20)
            if let release = updates.release, !model.busy {
                Button { Task { await updates.install() } } label: {
                    Label("Update to \(release.version) (\(release.buildVersion))", systemImage: "arrow.down.app")
                }
                .glass()
                .padding(.top, 12)
            }
        }
    }

    private var action: String {
        if model.installed { return model.signedIn ? "Play" : "Sign in and play" }
        if model.progress != nil { return "Installing" }
        return model.signedIn ? "Install game" : "Sign in and install"
    }

    private func play() {
        // The game rewrites the files an install is still changing.
        if let installing = addOns.installing {
            model.hold("\(installing.title) is still installing. Wait for it, or cancel it in Add-ons.")
        } else { model.start() }
    }

    @ViewBuilder private var detail: some View {
        if model.failed {
            Label(model.status, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(Ink.alert)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(model.status.isEmpty ? idle : model.status)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var idle: String {
        guard model.signedIn else { return "Use the Microsoft account that owns Java Edition." }
        if !model.installed, GameInstall.tables != nil {
            return "Minecraft isn't on this device yet. It's a \(GameInstall.download) download from Mojang, so use Wi-Fi."
        }
        return [
            lastPlayed.map { "Last played: \($0.name), \($0.when)" },
            model.player.map { "Signed in as \($0)" },
        ].compactMap { $0 }.joined(separator: "\n")
    }

    private func signIn(_ code: Account.DeviceCode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Enter this code on Microsoft's page")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(code.userCode)
                .font(.system(size: 52, weight: .bold, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(Ink.ember)
                .textSelection(.enabled)
                .speechSpellsOutCharacters()
                .padding(.vertical, 14)
            Text("Then come back here. Minecraft \(model.installed ? "starts" : "installs") by itself.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = code.userCode
                    openURL(code.page)
                } label: {
                    Text("Copy code and open Microsoft").fontWeight(.semibold).foregroundStyle(Ink.onEmber)
                }
                .glass(prominent: true)
                Button("Cancel") { model.cancel() }.glass()
            }
            .controlSize(.large)
            .padding(.top, 24)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.status).font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.top, 16)
        }
    }
}

extension View {
    /// The system's glass buttons, or its bordered ones before iOS 26.
    @ViewBuilder func glass(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass).tint(.primary) }
        } else {
            if prominent { buttonStyle(.borderedProminent).buttonBorderShape(.capsule) }
            else { buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.primary) }
        }
    }
}
