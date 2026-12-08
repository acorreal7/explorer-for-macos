import AppKit
import SwiftUI

// MARK: Navigation pane

struct SidebarView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var places = Places.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let selection = Binding<String?>(
            get: { model.currentURL.path },
            set: { path in if let path, path != model.currentURL.path { model.navigate(to: URL(fileURLWithPath: path, isDirectory: true)) } }
        )
        List(selection: selection) {
            Section("Quick access") {
                ForEach(places.quickAccess) { row($0) }
            }
            if !places.pinned.isEmpty {
                Section("Pinned") {
                    ForEach(places.pinned) { place in
                        row(place).contextMenu {
                            Button("Unpin from Quick access") { places.unpin(place.url) }
                        }
                    }
                }
            }
            Section("This Mac") {
                ForEach(places.volumes) { row($0) }
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 170, idealWidth: 220, maxWidth: 340)
    }

    private func row(_ place: Place) -> some View {
        Label(place.name, systemImage: place.symbol)
            .tag(place.url.path as String?)
            .contextMenu {
                Button("Open in new tab") { openWindow(value: TabRequest(path: place.url.path, asTab: true)) }
                Button("Open in new window") { openWindow(value: TabRequest(path: place.url.path, asTab: false)) }
            }
    }
}

// MARK: File list (Details view)

struct FileListView: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Table(of: FileItem.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { item in
                HStack(spacing: 6) {
                    Image(nsImage: IconCache.icon(for: item.url.path))
                        .resizable()
                        .frame(width: 18, height: 18)
                        .opacity(item.isHidden || model.isCut(item) ? 0.5 : 1)
                    if model.renamingURL == item.url {
                        InlineRenameField(model: model)
                    } else {
                        Text(item.name).lineLimit(1)
                            .opacity(item.isHidden || model.isCut(item) ? 0.5 : 1)
                    }
                }
            }
            .width(min: 180, ideal: 340)

            if model.searchResults != nil {
                TableColumn("Folder") { item in
                    Text(model.relativeFolder(of: item))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(item.url.deletingLastPathComponent().path)
                }
                .width(min: 100, ideal: 220)
            }

            TableColumn("Date modified", value: \.modified) { item in
                Text(item.modified, format: FileItem.dateStyle)
                    .foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 160)

            TableColumn("Type", value: \.kind) { item in
                Text(item.kind).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 80, ideal: 160)

            TableColumn("Size", value: \.size) { item in
                Text(item.sizeText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 90)
        } rows: {
            ForEach(model.items) { item in
                TableRow(item)
                    .itemProvider { NSItemProvider(object: item.url as NSURL) }
                    .dropDestination(for: URL.self) { urls in
                        model.handleDrop(urls, onto: item)
                    }
            }
        }
        .contextMenu(forSelectionType: URL.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            model.open(ids)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.handleDrop(urls, onto: nil)
            return true
        }
        .overlay {
            if model.items.isEmpty && !model.isLoading {
                if model.isSearching {
                    Text("Searching subfolders…").foregroundStyle(.secondary)
                } else {
                    Text(model.searchText.isEmpty ? "This folder is empty." : "No items match your search.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<URL>) -> some View {
        let chosen = model.items.filter { ids.contains($0.url) }
        let urls = chosen.map(\.url)
        if chosen.isEmpty {
            Menu("New") {
                Button("Folder") { model.newFolder() }
                Button("Text Document") { model.newTextFile() }
            }
            Button("Paste") { model.paste() }.disabled(!FileClipboard.hasFiles)
            Divider()
            Button("Refresh") { model.reload() }
            Button("Open in Terminal") { model.openInTerminal() }
            Button("Copy as path") { model.copyPath([]) }
            Button("Show in Finder") { model.revealInFinder([]) }
        } else {
            Button("Open") { model.open(ids) }
            Button("Quick Look") {
                model.selection = ids
                QuickLook.shared.toggle(for: model)
            }
            if chosen.count == 1, let item = chosen.first {
                if item.isFolder {
                    Button("Open in new tab") { openWindow(value: TabRequest(path: item.url.path, asTab: true)) }
                    Button("Open in new window") { openWindow(value: TabRequest(path: item.url.path, asTab: false)) }
                } else {
                    let apps = NSWorkspace.shared.urlsForApplications(toOpen: item.url)
                    if !apps.isEmpty {
                        Menu("Open with") {
                            ForEach(apps.prefix(20), id: \.self) { app in
                                Button(FileManager.default.displayName(atPath: app.path)) { model.open(item.url, with: app) }
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Cut") { model.cut(urls) }
            Button("Copy") { model.copy(urls) }
            if chosen.count == 1, let item = chosen.first, item.isFolder {
                Button("Paste into folder") { model.paste(into: item.url) }.disabled(!FileClipboard.hasFiles)
            }
            Divider()
            if chosen.count == 1 {
                Button("Rename") { model.beginRename(urls.first) }
            }
            Button("Move to Trash") { model.trash(urls) }
            Divider()
            Button("Copy as path") { model.copyPath(urls) }
            Button("Show in Finder") { model.revealInFinder(urls) }
            if chosen.count == 1, let item = chosen.first, item.isFolder {
                Button("Open in Terminal") { model.openInTerminal(item.url) }
                if Places.shared.isPinned(item.url) {
                    Button("Unpin from Quick access") { Places.shared.unpin(item.url) }
                } else {
                    Button("Pin to Quick access") { Places.shared.pin(item.url) }
                }
            }
            Divider()
            Button("Properties") {
                model.selection = ids
                model.showDetailsPane = true
            }
        }
    }
}

// MARK: Details pane

struct DetailsPane: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        let selected = model.selectedItems
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if selected.count == 1, let item = selected.first {
                    header(path: item.url.path, title: item.name)
                    let created = (try? item.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                    info("Type", item.kind)
                    if !item.sizeText.isEmpty { info("Size", item.sizeText) }
                    info("Modified", item.modified.formatted(FileItem.dateStyle))
                    if let created { info("Created", created.formatted(FileItem.dateStyle)) }
                    info("Location", item.url.deletingLastPathComponent().path)
                } else if selected.count > 1 {
                    header(path: selected[0].url.path, title: "\(selected.count) items selected")
                    let bytes = selected.filter { $0.size > 0 }.reduce(Int64(0)) { $0 + $1.size }
                    if bytes > 0 { info("Total size of files", FileItem.byteFormatter.string(fromByteCount: bytes)) }
                } else {
                    header(path: model.currentURL.path, title: model.title)
                    info("Items", "\(model.items.count)")
                    info("Location", model.currentURL.path)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 200, idealWidth: 260, maxWidth: 420)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func header(path: String, title: String) -> some View {
        VStack(spacing: 8) {
            Image(nsImage: IconCache.icon(for: path))
                .resizable()
                .frame(width: 96, height: 96)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }

    private func info(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}

// MARK: Status bar

struct StatusBar: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        let selected = model.selectedItems
        HStack(spacing: 10) {
            if model.searchResults != nil {
                Text(model.items.count == 1 ? "1 result" : "\(model.items.count) results")
            } else {
                Text(model.items.count == 1 ? "1 item" : "\(model.items.count) items")
            }
            if !selected.isEmpty {
                Divider().frame(height: 12)
                let bytes = selected.filter { $0.size > 0 }.reduce(Int64(0)) { $0 + $1.size }
                Text(selected.count == 1 ? "1 item selected" : "\(selected.count) items selected")
                if bytes > 0 { Text(FileItem.byteFormatter.string(fromByteCount: bytes)) }
            }
            if model.searchResults != nil || model.isSearching {
                Divider().frame(height: 12)
                if model.isSearching {
                    ProgressView().controlSize(.small)
                    Text("Searching subfolders…")
                } else {
                    Text(model.items.count >= 5000 ? "Showing the first 5,000 results" : "Subfolder search complete")
                }
            }
            if let busy = model.busyMessage {
                Divider().frame(height: 12)
                ProgressView().controlSize(.small)
                Text(busy)
            } else if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Spacer()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 24)
    }
}

// MARK: Window

struct ContentView: View {
    @StateObject private var model: BrowserModel
    @Environment(\.openWindow) private var openWindow
    private let asTab: Bool

    init(request: TabRequest?) {
        var start = request?.path.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        var select = request?.select.map { URL(fileURLWithPath: $0) }
        if request == nil, let pending = Opener.takePending() {
            start = pending.folder
            select = pending.select
        }
        _model = StateObject(wrappedValue: BrowserModel(start: start, select: select))
        asTab = request?.asTab ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationBar(model: model)
                .zIndex(2)
            CommandBar(model: model)
                .zIndex(1)
            Divider()
            HSplitView {
                SidebarView(model: model)
                FileListView(model: model)
                    .frame(minWidth: 380, maxWidth: .infinity)
                if model.showDetailsPane {
                    DetailsPane(model: model)
                }
            }
            Divider()
            StatusBar(model: model)
        }
        .frame(minWidth: 820, minHeight: 460)
        .navigationTitle(model.title)
        .focusedSceneObject(model)
        .background(WindowAccessor { window in model.attach(window: window, asTab: asTab) })
        .onAppear { Opener.openWindow = openWindow }
        .alert(item: $model.alert) { info in
            Alert(title: Text(info.title), message: Text(info.message), dismissButton: .default(Text("OK")))
        }
    }
}

/// Gives access to the NSWindow hosting the view.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { onWindow(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let window = nsView?.window { onWindow(window) }
        }
    }
}

/// In-place rename field, like Windows: selects the name without the extension; Return confirms,
/// Esc cancels and clicking elsewhere also confirms.
struct InlineRenameField: View {
    @ObservedObject var model: BrowserModel
    @FocusState private var focused: Bool
    @StateObject private var state = HoverState()  // state.on = has received focus once

    var body: some View {
        TextField("", text: $model.renameText)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit { model.commitRename() }
            .onExitCommand { model.cancelRename() }
            .onAppear {
                DispatchQueue.main.async {
                    focused = true
                    DispatchQueue.main.async { selectStem() }
                }
            }
            .onChange(of: focused) {
                if focused { state.on = true }
                else if state.on { model.commitRename() }
            }
    }

    private func selectStem() {
        guard let editor = (model.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView else { return }
        let name = model.renameText as NSString
        let ext = name.pathExtension
        let isFolder = model.items.first { $0.url == model.renamingURL }?.isFolder ?? false
        let length = (isFolder || ext.isEmpty) ? name.length : name.length - ext.utf16.count - 1
        editor.setSelectedRange(NSRange(location: 0, length: max(length, 0)))
    }
}
