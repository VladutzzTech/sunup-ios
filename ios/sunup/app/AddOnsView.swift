import SwiftUI

struct AddOnsView: View {
    @ObservedObject var model: AddOnsModel
    var searching = false
    @State private var removing: Installed?
    private let worlds = GameFiles.worlds

    var body: some View {
        List {
            if let project = model.installing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Installing \(project.title)…").lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel") { model.cancel() }.buttonStyle(.borderless)
                }
                .listRowBackground(Color.clear)
            }
            // An iPad's search page has no room for this in its top bar.
            if searching && UIDevice.current.userInterfaceIdiom == .pad {
                kinds.listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            if model.showInstalled && !searching { installed } else { browse }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(searching ? "Search" : "Add-ons")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if model.showInstalled && !searching {
                    Text("Installed").font(.headline)
                } else {
                    kinds
                        // Leaves room for the button beside it on the smallest iPhones.
                        .frame(width: min(520, UIScreen.main.bounds.width - 300))
                }
            }
            if !searching {
                ToolbarItem(placement: .primaryAction) {
                    Button(model.showInstalled ? "Browse" : "Installed") { model.showInstalled.toggle() }
                }
            }
        }
        .onAppear { model.refresh() }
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

    private var kinds: some View {
        Picker("Kind", selection: $model.kind) {
            ForEach(AddOnKind.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private var browse: some View {
        if let note = model.kind.note {
            Text(note).font(.footnote).foregroundStyle(.secondary)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        ForEach(model.results) { project in
            row(project).listRowBackground(Color.clear)
                .listRowSeparator(project.id == model.results.first?.id ? .hidden : .automatic, edges: .top)
        }
        Group {
            if model.loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            } else if let problem = model.problem {
                Text(problem).font(.callout).foregroundStyle(Ink.alert)
                Button("Try again") { Task { await model.load() } }
            } else if model.results.isEmpty {
                Text("Nothing found for Minecraft \(Modrinth.game).").foregroundStyle(.secondary)
            } else if model.more {
                Button("Show more") { Task { await model.load() } }.frame(maxWidth: .infinity)
            }
        }
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    private func row(_ project: Project) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: project.icon.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                Ink.row
            }
            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).fontWeight(.semibold).lineLimit(1)
                Text(project.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Text("\(project.author) · \(project.downloads.formatted(.number.notation(.compactName))) downloads")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            action(project)
        }
    }

    @ViewBuilder private func action(_ project: Project) -> some View {
        if model.installing?.id == project.id {
            ProgressView().frame(minWidth: 64)
        } else if model.has(project) {
            Label("Installed", systemImage: "checkmark").font(.footnote).foregroundStyle(.secondary)
        } else if model.kind == .datapack {
            Menu {
                if worlds.isEmpty { Text("Create a world first") }
                ForEach(worlds, id: \.self) { world in
                    Button(world) { model.install(project, world: world) }
                }
            } label: { Text("Add to…").fontWeight(.semibold) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .disabled(model.installing != nil)
                .accessibilityLabel("Add \(project.title) to a world")
        } else {
            Button { model.install(project) } label: { Text("Get").fontWeight(.semibold) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .disabled(model.installing != nil)
                .accessibilityLabel("Get \(project.title)")
        }
    }

    @ViewBuilder private var installed: some View {
        if model.installed.isEmpty {
            Text("No add-ons yet.").foregroundStyle(.secondary)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        ForEach(model.installed) { item in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.semibold)
                    Text(item.world.map { "\(item.kind.title) · \($0)" } ?? item.kind.title)
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let note = item.note {
                        Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(3)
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
                .buttonStyle(.borderless)
                .foregroundStyle(Ink.alert).accessibilityLabel("Remove \(item.title)")
            }
            .listRowBackground(Color.clear)
        }
    }
}
