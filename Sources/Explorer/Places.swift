import AppKit

struct Place: Identifiable, Hashable {
    let name: String
    let symbol: String
    let url: URL
    var aliases: [String] = []
    var id: String { url.path }
}

/// Navigation pane places: Quick access, pinned folders and drives.
@MainActor
final class Places: ObservableObject {
    static let shared = Places()

    @Published private(set) var quickAccess: [Place] = []
    @Published private(set) var pinned: [Place] = []
    @Published private(set) var volumes: [Place] = []

    private let pinnedKey = "pinnedFolders"

    private init() {
        buildQuickAccess()
        loadPinned()
        refreshVolumes()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Places.shared.refreshVolumes() }
            }
        }
    }

    private func buildQuickAccess() {
        let fm = FileManager.default
        func dir(_ d: FileManager.SearchPathDirectory) -> URL? { fm.urls(for: d, in: .userDomainMask).first }
        let home = fm.homeDirectoryForCurrentUser
        var list: [Place] = [Place(name: "Home", symbol: "house", url: home, aliases: ["home", "inicio", "~"])]
        let candidates: [(String, String, URL?, [String])] = [
            ("Desktop", "menubar.dock.rectangle", dir(.desktopDirectory), ["escritorio", "desktop"]),
            ("Documents", "doc.text", dir(.documentDirectory), ["documentos", "documents", "mis documentos"]),
            ("Downloads", "arrow.down.circle", dir(.downloadsDirectory), ["descargas", "downloads"]),
            ("Pictures", "photo", dir(.picturesDirectory), ["imágenes", "imagenes", "pictures"]),
            ("Music", "music.note", dir(.musicDirectory), ["música", "musica", "music"]),
            ("Movies", "film", dir(.moviesDirectory), ["películas", "peliculas", "videos", "movies"]),
            ("Applications", "square.grid.2x2", URL(fileURLWithPath: "/Applications", isDirectory: true), ["aplicaciones", "applications", "programas"]),
            ("iCloud Drive", "icloud", home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true), ["icloud", "icloud drive"]),
        ]
        for (name, symbol, url, aliases) in candidates {
            if let url, fm.fileExists(atPath: url.path) {
                list.append(Place(name: name, symbol: symbol, url: url, aliases: aliases))
            }
        }
        quickAccess = list
    }

    private func loadPinned() {
        let paths = UserDefaults.standard.stringArray(forKey: pinnedKey) ?? []
        pinned = paths.map { path in
            Place(name: FileManager.default.displayName(atPath: path), symbol: "pin",
                  url: URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    func isPinned(_ url: URL) -> Bool { pinned.contains { $0.url.path == url.path } }

    func pin(_ url: URL) {
        guard !isPinned(url) else { return }
        UserDefaults.standard.set(pinned.map(\.url.path) + [url.path], forKey: pinnedKey)
        loadPinned()
    }

    func unpin(_ url: URL) {
        UserDefaults.standard.set(pinned.map(\.url.path).filter { $0 != url.path }, forKey: pinnedKey)
        loadPinned()
    }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsRemovableKey, .volumeIsInternalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        volumes = urls.map { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            let name = v?.volumeLocalizedName ?? url.lastPathComponent
            let symbol: String
            if url.path == "/" { symbol = "internaldrive" }
            else if v?.volumeIsRemovable == true { symbol = "externaldrive" }
            else if v?.volumeIsInternal == false { symbol = "externaldrive.connected.to.line.below" }
            else { symbol = "internaldrive" }
            return Place(name: name, symbol: symbol, url: url)
        }
    }

    /// Resolves shortcuts typed in the address bar ("downloads", "desktop"…).
    func alias(_ text: String) -> URL? {
        let key = text.lowercased()
        return quickAccess.first { $0.aliases.contains(key) }?.url
    }
}
