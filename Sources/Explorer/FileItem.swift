import AppKit

/// One row of the Details view.
struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isFolder: Bool
    let isHidden: Bool
    let modified: Date
    let size: Int64
    let kind: String

    var id: URL { url }

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey,
        .contentModificationDateKey, .fileSizeKey, .localizedTypeDescriptionKey,
    ]

    init?(url: URL) {
        guard let values = try? url.resourceValues(forKeys: Set(Self.keys)) else { return nil }
        self.url = url
        self.name = url.lastPathComponent
        var isDir = values.isDirectory ?? false
        var isPkg = values.isPackage ?? false
        if values.isSymbolicLink == true,
           let target = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
            isDir = target.isDirectory ?? false
            isPkg = target.isPackage ?? false
        }
        // Apps (.app) and other packages behave as files, like in Windows.
        self.isFolder = isDir && !isPkg
        self.isHidden = values.isHidden ?? url.lastPathComponent.hasPrefix(".")
        self.modified = values.contentModificationDate ?? .distantPast
        self.size = isDir ? -1 : Int64(values.fileSize ?? 0)
        let kind = values.localizedTypeDescription ?? ""
        self.kind = kind.isEmpty && isFolder ? "File folder" : kind
    }

    var sizeText: String {
        size < 0 ? "" : Self.byteFormatter.string(fromByteCount: size)
    }

    static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static let dateStyle = Date.FormatStyle(date: .numeric, time: .shortened)
}

/// File clipboard shared between windows. It uses the system pasteboard, so copying here and
/// pasting in Finder (or the other way round) works.
@MainActor
enum FileClipboard {
    private static var cutChangeCount: Int?
    private(set) static var cutPaths: Set<String> = []

    static func write(_ urls: [URL], cut: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        cutChangeCount = cut ? pb.changeCount : nil
        cutPaths = cut ? Set(urls.map(\.path)) : []
    }

    static func read() -> (urls: [URL], isCut: Bool) {
        let pb = NSPasteboard.general
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let isCut = cutChangeCount != nil && cutChangeCount == pb.changeCount
        if !isCut { cutPaths = [] }
        return (urls, isCut)
    }

    static var hasFiles: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func clearCut() {
        cutChangeCount = nil
        cutPaths = []
    }

    static func isCut(_ url: URL) -> Bool {
        !cutPaths.isEmpty && cutPaths.contains(url.path) && cutChangeCount == NSPasteboard.general.changeCount
    }
}

/// NSMenuItem that runs a closure (for the address bar chevron menus).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, image: NSImage?, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
        self.image = image
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func fire() { handler() }
}

enum IconCache {
    @MainActor private static let cache = NSCache<NSString, NSImage>()

    @MainActor static func icon(for path: String) -> NSImage {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        let img = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(img, forKey: path as NSString)
        return img
    }

    @MainActor static func small(for path: String) -> NSImage {
        let img = (icon(for: path).copy() as? NSImage) ?? NSImage()
        img.size = NSSize(width: 16, height: 16)
        return img
    }
}

/// The app name shown in the UI, read from Info.plist so renaming the app doesn't touch code.
enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "File Browser"
    }
}
