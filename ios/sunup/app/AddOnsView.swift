import SwiftUI

struct AddOnsView: View {
    @ObservedObject var model: AddOnsModel
    @State private var removing: Installed?
    private let worlds = GameFiles.worlds

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PageTitle("Add-ons")
                Spacer()
                Picker("Show", selection: $model.showInstalled) {
                    Text("Browse").tag(false)
                    Text("Installed").tag(true)
                }
                .pickerStyle(.segmented).frame(maxWidth: 220)
            }
            if let project = model.installing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Installing \(project.title)…").font(.callout).foregroundStyle(Ink.text).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel") { model.cancel() }.buttonStyle(Quiet())
                }
            }
            if model.showInstalled { installed } else { browse }
        }
        .onAppear { model.refresh() }
        .alert("Add-ons", isPresented: .init(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message ?? "") }
        .confirmationDialog("Remove \(removing?.title ?? "")?", isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing
        ) { item in
            Button("Remove", role: .destructive) { model.remove(item) }
        } message: { item in
            switch item.kind {
            case .mod: Text("Blocks and items from this mod disappear from your worlds.")
            case .datapack: Text("This can change or break parts of \(item.world ?? "the world").")
            default: Text("You can download it again later.")
            }
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Kind", selection: $model.kind) {
                ForEach(AddOnKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.soft)
                TextField("Search Modrinth", text: $model.text)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    Text(model.kind.note).font(.footnote).foregroundStyle(Ink.soft)
                    ForEach(model.results) { row($0) }
                    if model.loading {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                    } else if let problem = model.problem {
                        Text(problem).font(.callout).foregroundStyle(Ink.alert)
                        Button("Try again") { Task { await model.load() } }.buttonStyle(Quiet())
                    } else if model.results.isEmpty {
                        Text("Nothing found for Minecraft \(Modrinth.game).").font(.callout).foregroundStyle(Ink.soft)
                    } else if model.more {
                        Button("Show more") { Task { await model.load() } }.buttonStyle(Quiet())
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .task(id: "\(model.kind.rawValue) \(model.text)") { await model.search() }
    }

    private func row(_ project: Project) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: project.icon.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                Ink.card
            }
            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).font(.body.weight(.semibold)).foregroundStyle(Ink.text).lineLimit(1)
                Text(project.description).font(.footnote).foregroundStyle(Ink.soft).lineLimit(2)
                Text("\(project.author) · \(project.downloads.formatted(.number.notation(.compactName))) downloads")
                    .font(.caption).foregroundStyle(Ink.soft)
            }
            Spacer(minLength: 8)
            action(project)
        }
        .padding(12)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private func action(_ project: Project) -> some View {
        if model.installing?.id == project.id {
            ProgressView().frame(minWidth: 64)
        } else if model.has(project) {
            Label("Installed", systemImage: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Ink.soft)
        } else if model.kind == .datapack {
            Menu {
                if worlds.isEmpty { Text("Create a world first") }
                ForEach(worlds, id: \.self) { world in
                    Button(world) { model.install(project, world: world) }
                }
            } label: { Text("Add to…").modifier(Pill()) }
                .disabled(model.installing != nil)
                .accessibilityLabel("Add \(project.title) to a world")
        } else {
            Button { model.install(project) } label: { Text("Get").modifier(Pill()) }
                .disabled(model.installing != nil)
                .accessibilityLabel("Get \(project.title)")
        }
    }

    private var installed: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if model.installed.isEmpty {
                    Text("Add-ons you download show up here.").font(.callout).foregroundStyle(Ink.soft)
                }
                ForEach(model.installed) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.body.weight(.semibold)).foregroundStyle(Ink.text)
                            Text(item.world.map { "\(item.kind.title) · \($0)" } ?? item.kind.title)
                                .font(.footnote).foregroundStyle(Ink.soft)
                            if let note = item.note {
                                Text(note).font(.caption).foregroundStyle(Ink.soft).lineLimit(3)
                            }
                        }
                        Spacer(minLength: 8)
                        if item.kind != .datapack {
                            Toggle(item.title, isOn: .init(
                                get: { model.on.contains(item.id) }, set: { model.set(item, on: $0) }))
                                .labelsHidden().tint(Ink.ember)
                        }
                        Button { removing = item } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .foregroundStyle(Ink.alert).accessibilityLabel("Remove \(item.title)")
                    }
                    .padding(12)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.bottom, 12)
        }
    }
}

private struct Pill: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.callout.weight(.bold)).foregroundStyle(Ink.onEmber)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(Ink.ember, in: Capsule())
    }
}
