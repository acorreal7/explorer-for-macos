import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Receives requests from other apps ("Show in Finder", open a folder) and turns them into
/// windows of this app.
@MainActor
enum Opener {
    /// Set by ContentView so windows can be opened from outside SwiftUI.
    static var openWindow: OpenWindowAction?
    /// Requests that arrive before the first window exists (while the app launches).
    private static var pending: [(folder: URL, select: URL?)] = []
    private static let launchedAt = Date()

    /// Opens `url`: a folder is shown; a file shows its folder with the file selected.
    static func reveal(_ url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        let isFolder = isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path)
        let folder = isFolder ? url : url.deletingLastPathComponent()
        let select = isFolder ? nil : url

        // Just launched by this request: reuse the initial window instead of opening another.
        let fresh = BrowserModel.registry.allObjects.first { $0.backStack.isEmpty && $0.window?.isVisible == true }
        if let fresh, Date().timeIntervalSince(launchedAt) < 3 {
            fresh.navigate(to: folder, select: select)
            fresh.window?.makeKeyAndOrderFront(nil)
        } else if let openWindow, !BrowserModel.registry.allObjects.isEmpty {
            openWindow(value: TabRequest(path: folder.path, select: select?.path))
        } else {
            pending.append((folder, select))
        }
        NSApp.activate()
    }

    /// The first window takes the pending request, if any.
    static func takePending() -> (folder: URL, select: URL?)? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    /// Handler for the "reveal" event (misc/mvis) macOS sends to the file viewer.
    static func installAppleEventHandler() {
        _ = launchedAt  // pins the launch time
        NSAppleEventManager.shared().setEventHandler(
            AppleEventReceiver.shared, andSelector: #selector(AppleEventReceiver.handle(_:reply:)),
            forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(kAEMakeObjectsVisible))
    }

    static func urls(from event: NSAppleEventDescriptor) -> [URL] {
        guard let direct = event.paramDescriptor(forKeyword: keyDirectObject) else { return [] }
        let items: [NSAppleEventDescriptor] = direct.descriptorType == typeAEList && direct.numberOfItems > 0
            ? (1...direct.numberOfItems).compactMap { direct.atIndex($0) }
            : [direct]
        return items.compactMap { item in
            // Arrives as a file URL or as text ("file:///…" or a path).
            if let url = item.fileURLValue { return url }
            guard let string = item.stringValue else { return nil }
            return string.hasPrefix("/") ? URL(fileURLWithPath: string) : URL(string: string)
        }
    }
}

final class AppleEventReceiver: NSObject {
    static let shared = AppleEventReceiver()

    @objc func handle(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        MainActor.assumeIsolated {
            Opener.urls(from: event).forEach { Opener.reveal($0) }
        }
    }
}

/// Turns this app on or off as the default macOS file viewer.
/// - `NSFileViewer` (global preference): used by apps for "Show in Finder".
/// - `public.folder` handler: used by macOS to open a folder from another app or with `open`.
@MainActor
enum DefaultViewer {
    static let finderID = "com.apple.finder"

    static var isEnabled: Bool {
        let value = CFPreferencesCopyValue("NSFileViewer" as CFString, kCFPreferencesAnyApplication,
                                           kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
        return value == Bundle.main.bundleIdentifier
    }

    static func enable() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        setFileViewer(id)
        let viewerDone = "\"Show in Finder\" in other apps now opens \(AppInfo.name). Apps that were already running pick up the change after a restart."
        // Some macOS versions don't allow changing the app that opens folders (Finder keeps it locked).
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: .folder) { error in
            DispatchQueue.main.async {
                showAlert("Done", error == nil
                    ? viewerDone + " Folders opened from other apps open here too."
                    : viewerDone + " macOS doesn't allow changing the app that opens folders, so those still open in Finder.")
            }
        }
    }

    static func disable() {
        setFileViewer(nil)
        let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        if NSWorkspace.shared.urlForApplication(toOpen: .folder)?.path != finder.path {
            NSWorkspace.shared.setDefaultApplication(at: finder, toOpen: .folder) { _ in }
        }
        showAlert("Done", "Finder is the default file viewer again.")
    }

    private static func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private static func setFileViewer(_ id: String?) {
        CFPreferencesSetValue("NSFileViewer" as CFString, id as CFString?, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}
