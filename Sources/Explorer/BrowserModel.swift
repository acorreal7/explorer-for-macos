import AppKit
import SwiftUI

struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

enum SortField: String, CaseIterable {
    case name = "Name", modified = "Date modified", kind = "Type", size = "Size"
}

/// State of one browser window (or tab).
@MainActor
final class BrowserModel: ObservableObject {
    // MARK: Window registry

    static let registry = NSHashTable<BrowserModel>.weakObjects()
    static weak var lastActiveWindow: NSWindow?

    static func model(for window: NSWindow?) -> BrowserModel? {
        guard let window else { return nil }
        return registry.allObjects.first { $0.window === window }
    }

    // MARK: Published state

    @Published private(set) var currentURL: URL
    @Published private(set) var items: [FileItem] = []
    @Published var selection: Set<URL> = [] {
        didSet { QuickLook.shared.selectionChanged(in: self) }
    }
    @Published var searchText = "" {
        didSet { if searchText != oldValue { searchTextChanged() } }
    }
    /// Results of the subfolder search; nil while no search is active.
    @Published private(set) var searchResults: [FileItem]?
    @Published private(set) var isSearching = false
    @Published var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)] {
        didSet { applyFilterAndSort() }
    }
    @Published var showHidden = UserDefaults.standard.bool(forKey: "showHidden") {
        didSet {
            UserDefaults.standard.set(showHidden, forKey: "showHidden")
            reload()
        }
    }
    @Published var showDetailsPane = UserDefaults.standard.bool(forKey: "showDetailsPane") {
        didSet { UserDefaults.standard.set(showDetailsPane, forKey: "showDetailsPane") }
    }
    @Published private(set) var backStack: [URL] = []
    @Published private(set) var forwardStack: [URL] = []
    @Published var alert: AlertInfo?
    /// Item whose name is being edited in place.
    @Published private(set) var renamingURL: URL?
    @Published var renameText = ""
    @Published private(set) var isLoading = false
    @Published private(set) var busyMessage: String?
    /// Incremented to ask the view to focus the address bar or the search field.
    @Published private(set) var addressEditToken = 0
    @Published private(set) var searchFocusToken = 0

    weak var window: NSWindow?

    private var allItems: [FileItem] = []
    private var loadTask: Task<Void, Never>?
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadWork: DispatchWorkItem?
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0
    private var typeSelectBuffer = ""
    private var typeSelectTime = Date.distantPast

    init(start: URL, select: URL? = nil) {
        currentURL = URL(fileURLWithPath: start.standardizedFileURL.path, isDirectory: true)
        Self.registry.add(self)
        go(to: currentURL, kind: .initial, select: select)
    }

    deinit {
        watcher?.cancel()
    }

    // MARK: Derived data

    var title: String { Self.displayName(currentURL) }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { currentURL.path != "/" }

    var selectedItems: [FileItem] { items.filter { selection.contains($0.url) } }
    var selectedURLs: [URL] { selectedItems.map(\.url) }

    static func displayName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path)
    }

    func isCut(_ item: FileItem) -> Bool { FileClipboard.isCut(item.url) }

    // MARK: Navigation

    enum NavKind { case push, back, forward, reload, initial }

    func navigate(to url: URL, select: URL? = nil) { go(to: url, kind: .push, select: select) }

    func goBack() {
        guard let target = backStack.last else { return }
        go(to: target, kind: .back, select: currentURL)
    }

    func goForward() {
        guard let target = forwardStack.last else { return }
        go(to: target, kind: .forward)
    }

    func goUp() {
        guard canGoUp else { return }
        go(to: currentURL.deletingLastPathComponent(), kind: .push, select: currentURL)
    }

    func reload(select: URL? = nil, then: (() -> Void)? = nil) {
        go(to: currentURL, kind: .reload, select: select, then: then)
    }

    func beginAddressEdit() { addressEditToken += 1 }
    func focusSearch() { searchFocusToken += 1 }

    private func go(to target: URL, kind: NavKind, select: URL? = nil, then: (() -> Void)? = nil) {
        let url = URL(fileURLWithPath: target.standardizedFileURL.path, isDirectory: true)
        let showHidden = self.showHidden
        loadTask?.cancel()
        isLoading = true
        loadTask = Task { [weak self] in
            let result = await Self.list(url, showHidden: showHidden)
            guard let self, !Task.isCancelled else { return }
            self.isLoading = false
            switch result {
            case .failure(let error):
                switch kind {
                case .reload:
                    // The folder is gone: go up until one exists.
                    let parent = url.deletingLastPathComponent()
                    if parent.path != url.path { self.go(to: parent, kind: .reload) }
                case .initial:
                    self.alert = AlertInfo(title: Self.displayName(url), message: Self.describe(error))
                    let home = FileManager.default.homeDirectoryForCurrentUser
                    if url.path != home.path { self.go(to: home, kind: .initial) }
                default:
                    self.alert = AlertInfo(title: Self.displayName(url), message: Self.describe(error))
                }
            case .success(let list):
                let previous = self.currentURL
                switch kind {
                case .push:
                    if previous.path != url.path {
                        self.backStack.append(previous)
                        self.forwardStack.removeAll()
                    }
                case .back:
                    self.backStack.removeLast()
                    self.forwardStack.append(previous)
                case .forward:
                    self.forwardStack.removeLast()
                    self.backStack.append(previous)
                case .reload, .initial:
                    break
                }
                let changedFolder = previous.path != url.path || kind == .initial
                self.currentURL = url
                self.allItems = list
                if changedFolder {
                    if !self.searchText.isEmpty { self.searchText = "" }
                    self.selection = []
                    self.startWatching()
                }
                self.applyFilterAndSort()
                if !changedFolder && !self.searchText.isEmpty { self.startSearch() }
                let present = Set(self.items.map(\.url.path))
                if let select {
                    self.selection = Set(self.items.filter { $0.url.path == select.path }.map(\.url))
                } else if !changedFolder {
                    self.selection = self.selection.filter { present.contains($0.path) }
                }
                self.window?.representedURL = url
                then?()
            }
        }
    }

    nonisolated static func list(_ url: URL, showHidden: Bool) async -> Result<[FileItem], Error> {
        await Task.detached(priority: .userInitiated) {
            do {
                let urls = try FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: FileItem.keys,
                    options: showHidden ? [] : [.skipsHiddenFiles])
                return .success(urls.compactMap { FileItem(url: $0) })
            } catch {
                return .failure(error)
            }
        }.value
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileReadNoPermissionError:
                return "You don't have permission to view the contents of this folder. If it is a folder protected by macOS, grant access in System Settings › Privacy & Security › Files and Folders (or Full Disk Access)."
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
                return "The location does not exist."
            default: break
            }
        }
        return ns.localizedDescription
    }

    /// Navigates to whatever the user typed in the address bar.
    @discardableResult
    func navigate(typed raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") { s = String(s.dropFirst().dropLast()) }
        guard !s.isEmpty else { return false }
        if s.lowercased().hasPrefix("file://"), let u = URL(string: s) { s = u.path }
        if !s.hasPrefix("/") && !s.hasPrefix("~"), let aliased = Places.shared.alias(s) {
            navigate(to: aliased)
            return true
        }
        s = (s as NSString).expandingTildeInPath
        if !s.hasPrefix("/") { s = currentURL.appendingPathComponent(s).path }
        let url = URL(fileURLWithPath: s).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            alert = AlertInfo(title: AppInfo.name,
                              message: "Can't find \"\(raw.trimmingCharacters(in: .whitespaces))\". Check the spelling and try again.")
            return false
        }
        if isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path) {
            navigate(to: url)
        } else {
            NSWorkspace.shared.open(url)
            go(to: url.deletingLastPathComponent(), kind: .push, select: url)
        }
        return true
    }

    /// Folders matching what is being typed in the address bar.
    static func suggestions(for text: String) -> [URL] {
        var s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return [] }
        s = (s as NSString).expandingTildeInPath
        guard s.hasPrefix("/") else { return [] }
        let dir = s.hasSuffix("/") ? s : (s as NSString).deletingLastPathComponent
        let prefix = s.hasSuffix("/") ? "" : (s as NSString).lastPathComponent.lowercased()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return names
            .filter { !$0.hasPrefix(".") && $0.lowercased().hasPrefix(prefix) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .lazy
            .map { URL(fileURLWithPath: (dir as NSString).appendingPathComponent($0)) }
            .filter { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                    && !NSWorkspace.shared.isFilePackage(atPath: url.path)
            }
            .prefix(10)
            .map { $0 }
    }

    /// Menu with the subfolders of `folder` (the "›" chevron in the address bar).
    func showSubfolderMenu(of folder: URL) {
        let menu = NSMenu()
        let children = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: showHidden ? [] : [.skipsHiddenFiles])) ?? []
        let dirs = children
            .compactMap { FileItem(url: $0) }
            .filter(\.isFolder)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if dirs.isEmpty {
            let empty = NSMenuItem(title: "(No subfolders)", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for d in dirs.prefix(400) {
            let item = ClosureMenuItem(title: d.name, image: IconCache.small(for: d.url.path)) { [weak self] in
                self?.navigate(to: d.url)
            }
            if currentURL.path == d.url.path || currentURL.path.hasPrefix(d.url.path + "/") {
                item.state = .on
            }
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// Menu with drives and places (the chevron after the computer icon).
    func showRootMenu() {
        let menu = NSMenu()
        for p in Places.shared.volumes + Places.shared.quickAccess {
            menu.addItem(ClosureMenuItem(title: p.name, image: IconCache.small(for: p.url.path)) { [weak self] in
                self?.navigate(to: p.url)
            })
            if p == Places.shared.volumes.last { menu.addItem(.separator()) }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Filter and sort

    private func applyFilterAndSort() {
        var list = searchResults ?? allItems
        let q = searchText.trimmingCharacters(in: .whitespaces)
        if searchResults == nil && !q.isEmpty { list = list.filter { $0.name.localizedStandardContains(q) } }
        // Like Windows: folders first, then files.
        let folders = list.filter(\.isFolder).sorted(using: sortOrder)
        let files = list.filter { !$0.isFolder }.sorted(using: sortOrder)
        items = folders + files
    }

    var sortField: SortField {
        switch sortOrder.first?.keyPath {
        case \FileItem.modified: return .modified
        case \FileItem.kind: return .kind
        case \FileItem.size: return .size
        default: return .name
        }
    }

    var sortAscending: Bool { sortOrder.first?.order != .reverse }

    func setSort(_ field: SortField? = nil, ascending: Bool? = nil) {
        let f = field ?? sortField
        let order: SortOrder = (ascending ?? sortAscending) ? .forward : .reverse
        switch f {
        case .name: sortOrder = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard, order: order)]
        case .modified: sortOrder = [KeyPathComparator(\FileItem.modified, order: order)]
        case .kind: sortOrder = [KeyPathComparator(\FileItem.kind, order: order)]
        case .size: sortOrder = [KeyPathComparator(\FileItem.size, order: order)]
        }
    }

    /// Typing letters with the list focused selects the first item starting with them.
    func typeSelect(_ chars: String) {
        let now = Date()
        if now.timeIntervalSince(typeSelectTime) > 1 { typeSelectBuffer = "" }
        typeSelectTime = now
        typeSelectBuffer += chars.lowercased()
        if let match = items.first(where: { $0.name.lowercased().hasPrefix(typeSelectBuffer) }) {
            selection = [match.url]
        }
    }

    /// Moves the selection one row up or down (used by Quick Look).
    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { selection.contains($0.url) } ?? (delta > 0 ? -1 : items.count)
        let next = min(max(current + delta, 0), items.count - 1)
        selection = [items[next].url]
    }

    // MARK: Subfolder search

    /// Path of the folder containing a result, relative to the current folder.
    func relativeFolder(of item: FileItem) -> String {
        let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
        let base = currentURL.path
        if parent == base { return "" }
        if parent.hasPrefix(base == "/" ? "/" : base + "/") {
            return String(parent.dropFirst(base == "/" ? 1 : base.count + 1))
        }
        return parent
    }

    private func searchTextChanged() {
        searchResults = nil
        applyFilterAndSort()
        startSearch()
    }

    /// Like Windows: the search box also looks inside subfolders. The current folder is filtered
    /// instantly first, then subfolder results arrive in batches.
    private func startSearch() {
        searchTask?.cancel()
        searchGeneration += 1
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            isSearching = false
            if searchResults != nil {
                searchResults = nil
                applyFilterAndSort()
            }
            return
        }
        isSearching = true
        let generation = searchGeneration
        let root = currentURL
        let showHidden = self.showHidden
        searchTask = Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            Self.searchTree(root: root, query: query, showHidden: showHidden) { found, done in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.receiveSearch(found, done: done, generation: generation) }
                }
            }
        }
    }

    private func receiveSearch(_ found: [FileItem], done: Bool, generation: Int) {
        guard generation == searchGeneration else { return }
        searchResults = found
        if done { isSearching = false }
        applyFilterAndSort()
        selection = selection.filter { sel in found.contains { $0.url == sel } }
    }

    nonisolated private static func searchTree(root: URL, query: String, showHidden: Bool,
                                               report: ([FileItem], Bool) -> Void) {
        let limit = 5000
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager().enumerator(at: root, includingPropertiesForKeys: FileItem.keys,
                                                        options: options, errorHandler: { _, _ in true }) else {
            report([], true)
            return
        }
        // ~/Library holds hundreds of thousands of internal files and other apps' data (macOS asks
        // for permission when touching it); it is only searched when the search starts inside it.
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        let skipLibrary = !(root.path == library || root.path.hasPrefix(library + "/"))
        var found: [FileItem] = []
        var lastReport = Date()
        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled { return }
            if skipLibrary && url.path == library {
                enumerator.skipDescendants()
                continue
            }
            if url.lastPathComponent.localizedStandardContains(query), let item = FileItem(url: url) {
                found.append(item)
                if found.count >= limit { break }
            }
            if Date().timeIntervalSince(lastReport) > 0.3 {
                report(found, false)
                lastReport = Date()
            }
        }
        if !Task.isCancelled { report(found, true) }
    }

    // MARK: Folder watching (auto refresh)

    private func startWatching() {
        watcher?.cancel()
        watcher = nil
        let fd = Darwin.open(currentURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: File operations

    func open(_ urls: Set<URL>) {
        let chosen = items.filter { urls.contains($0.url) }
        guard !chosen.isEmpty else { return }
        for file in chosen where !file.isFolder { NSWorkspace.shared.open(file.url) }
        if let folder = chosen.first(where: \.isFolder) { navigate(to: folder.url) }
    }

    func open(_ url: URL, with app: URL) {
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        FileClipboard.write(urls, cut: false)
        objectWillChange.send()
    }

    func cut(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        FileClipboard.write(urls, cut: true)
        objectWillChange.send()
    }

    func paste(into destination: URL? = nil) {
        let (urls, isCut) = FileClipboard.read()
        guard !urls.isEmpty else { return }
        transfer(urls, to: destination ?? currentURL, move: isCut)
        if isCut { FileClipboard.clearCut() }
    }

    func copyPath(_ urls: [URL]) {
        let paths = urls.isEmpty ? [currentURL.path] : urls.map(\.path)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(paths.joined(separator: "\n"), forType: .string)
    }

    func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let results = searchResults {
            let removed = Set(urls)
            searchResults = results.filter { !removed.contains($0.url) }
            applyFilterAndSort()
        }
        NSWorkspace.shared.recycle(urls) { [weak self] _, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let error {
                        self?.alert = AlertInfo(title: "Couldn't delete", message: error.localizedDescription)
                    }
                    self?.reload()
                }
            }
        }
    }

    func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [currentURL] : urls)
    }

    func openInTerminal(_ folder: URL? = nil) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([folder ?? currentURL], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    func newFolder() {
        let target = Self.uniqueURL(name: "New folder", in: currentURL)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            reload(select: target) { [weak self] in self?.beginRename(target) }
        } catch {
            alert = AlertInfo(title: "Couldn't create the folder", message: error.localizedDescription)
        }
    }

    func newTextFile() {
        let target = Self.uniqueURL(name: "New Text Document.txt", in: currentURL)
        if FileManager.default.createFile(atPath: target.path, contents: Data()) {
            reload(select: target) { [weak self] in self?.beginRename(target) }
        } else {
            alert = AlertInfo(title: "Couldn't create the file", message: "Check the folder permissions.")
        }
    }

    func beginRename(_ url: URL?) {
        guard let url, items.contains(where: { $0.url.path == url.path }) else { return }
        let row = items.first { $0.url.path == url.path }!.url
        selection = [row]
        renameText = row.lastPathComponent
        renamingURL = row
    }

    func cancelRename() {
        renamingURL = nil
    }

    func commitRename() {
        guard let src = renamingURL else { return }
        renamingURL = nil
        let newName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != src.lastPathComponent else { return }
        if newName.contains("/") || newName.contains(":") {
            alert = AlertInfo(title: "Invalid name", message: "A file name can't contain the characters / or :")
            return
        }
        let dst = src.deletingLastPathComponent().appendingPathComponent(newName)
        let caseOnly = dst.path.lowercased() == src.path.lowercased()
        if !caseOnly && FileManager.default.fileExists(atPath: dst.path) {
            alert = AlertInfo(title: "Already exists", message: "There is already an item named \"\(newName)\" in this folder.")
            return
        }
        do {
            if caseOnly {
                let temp = src.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
                try FileManager.default.moveItem(at: src, to: temp)
                try FileManager.default.moveItem(at: temp, to: dst)
            } else {
                try FileManager.default.moveItem(at: src, to: dst)
            }
            if var results = searchResults, let i = results.firstIndex(where: { $0.url == src }), let renamed = FileItem(url: dst) {
                results[i] = renamed
                searchResults = results
            }
            reload(select: dst)
        } catch {
            alert = AlertInfo(title: "Couldn't rename", message: error.localizedDescription)
        }
    }

    func handleDrop(_ urls: [URL], onto item: FileItem?) {
        let dest = (item?.isFolder == true ? item?.url : nil) ?? currentURL
        let sources = urls.filter { $0.isFileURL }
        guard !sources.isEmpty else { return }
        // Like Windows: move on the same drive, copy across drives. ⌥ always copies.
        let sameVolume = sources.allSatisfy { Self.volumeID($0) != nil && Self.volumeID($0) == Self.volumeID(dest) }
        let move = sameVolume && !NSEvent.modifierFlags.contains(.option)
        transfer(sources, to: dest, move: move)
    }

    private static func volumeID(_ url: URL) -> NSObject? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }

    private func transfer(_ sources: [URL], to destination: URL, move: Bool) {
        busyMessage = move ? "Moving \(sources.count) item(s)…" : "Copying \(sources.count) item(s)…"
        let dest = destination.standardizedFileURL
        Task.detached(priority: .userInitiated) { [weak self] in
            var errors: [String] = []
            let fm = FileManager()
            for src in sources {
                let s = src.standardizedFileURL
                if dest.path == s.path || dest.path.hasPrefix(s.path + "/") {
                    errors.append("\"\(s.lastPathComponent)\": the destination folder is inside the source folder.")
                    continue
                }
                let sameFolder = s.deletingLastPathComponent().path == dest.path
                if move && sameFolder { continue }
                let target = sameFolder
                    ? BrowserModel.uniqueURL(name: s.lastPathComponent, in: dest, copySuffix: true)
                    : BrowserModel.uniqueURL(name: s.lastPathComponent, in: dest)
                do {
                    if move { try fm.moveItem(at: s, to: target) } else { try fm.copyItem(at: s, to: target) }
                } catch {
                    errors.append("\"\(s.lastPathComponent)\": \(error.localizedDescription)")
                }
            }
            let failures = errors
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.busyMessage = nil
                if !failures.isEmpty {
                    self.alert = AlertInfo(title: move ? "Error moving items" : "Error copying items", message: failures.joined(separator: "\n"))
                }
                self.reload()
            }
        }
    }

    /// "Name.ext", "Name (2).ext"… or, when duplicating, "Name - Copy.ext", "Name - Copy (2).ext".
    nonisolated static func uniqueURL(name: String, in folder: URL, copySuffix: Bool = false) -> URL {
        let fm = FileManager.default
        let ext = (name as NSString).pathExtension
        let isFolderName = ext.isEmpty || ext.contains(" ")
        let base = isFolderName ? name : (name as NSString).deletingPathExtension
        let suffix = isFolderName ? "" : ".\(ext)"
        func make(_ n: Int) -> URL {
            var stem = copySuffix ? "\(base) - Copy" : base
            if n > 1 { stem += " (\(n))" }
            return folder.appendingPathComponent(stem + suffix)
        }
        if !copySuffix {
            let plain = folder.appendingPathComponent(name)
            if !fm.fileExists(atPath: plain.path) { return plain }
            var n = 2
            while fm.fileExists(atPath: make(n).path) { n += 1 }
            return make(n)
        }
        var n = 1
        while fm.fileExists(atPath: make(n).path) { n += 1 }
        return make(n)
    }

    // MARK: Windows and tabs

    func attach(window w: NSWindow, asTab: Bool) {
        guard window !== w else { return }
        let host = Self.lastActiveWindow
        window = w
        w.tabbingMode = .preferred
        // Like Windows: reopening the app doesn't restore previous windows.
        w.isRestorable = false
        w.representedURL = currentURL
        if asTab, let host, host !== w, host.isVisible {
            host.addTabbedWindow(w, ordered: .above)
            w.makeKeyAndOrderFront(nil)
        }
        Self.lastActiveWindow = w
    }
}
