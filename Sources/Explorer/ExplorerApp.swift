import AppKit
import Quartz
import SwiftUI

/// Value each window or tab is opened with. The UUID keeps SwiftUI from reusing an existing
/// window when the same folder is requested twice.
struct TabRequest: Codable, Hashable {
    var id = UUID()
    var path: String?
    var asTab = false
    /// File to select on open (when another app asks to "reveal" it).
    var select: String?
}

@main
struct ExplorerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup(for: TabRequest.self) { $request in
            ContentView(request: request)
        }
        .defaultSize(width: 1180, height: 720)
        // Opener handles open requests from other apps; SwiftUI must not create extra windows.
        .handlesExternalEvents(matching: [])
        .commands { ExplorerCommands() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        // Registered before launch finishes so the event that launched the app isn't lost.
        MainActor.assumeIsolated { Opener.installAppleEventHandler() }
    }

    /// Folders or files macOS asks this app to open (from another app, or `open`).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { urls.forEach { Opener.reveal($0) } }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        KeyboardShortcuts.install()
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if let window = note.object as? NSWindow, BrowserModel.model(for: window) != nil {
                    BrowserModel.lastActiveWindow = window
                }
            }
        }
    }

    // Quick Look panel controller.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { QuickLook.shared.attach(panel) }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { QuickLook.shared.detach(panel) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// MARK: Menus

struct ExplorerCommands: Commands {
    @FocusedObject private var model: BrowserModel?
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("Use as Default File Browser") { DefaultViewer.enable() }
            Button("Restore Finder as Default") { DefaultViewer.disable() }
        }

        CommandGroup(after: .newItem) {
            Button("New Tab") {
                openWindow(value: TabRequest(path: model?.currentURL.path, asTab: true))
            }
            .keyboardShortcut("t")
            Divider()
            Button("New Folder") { model?.newFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model == nil)
        }

        // Cut/copy/paste act on files, except while typing in a text field.
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { route(#selector(NSText.cut(_:))) { $0.cut($0.selectedURLs) } }
                .keyboardShortcut("x")
            Button("Copy") { route(#selector(NSText.copy(_:))) { $0.copy($0.selectedURLs) } }
                .keyboardShortcut("c")
            Button("Paste") { route(#selector(NSText.paste(_:))) { $0.paste() } }
                .keyboardShortcut("v")
            Button("Select All") { route(#selector(NSText.selectAll(_:))) { $0.selection = Set($0.items.map(\.url)) } }
                .keyboardShortcut("a")
            Divider()
            Button("Copy as path") { model?.copyPath(model?.selectedURLs ?? []) }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Rename") { model?.beginRename(model?.selectedURLs.first) }
                .disabled(model?.selectedURLs.count != 1)
            Button("Move to Trash") {
                route(#selector(NSResponder.deleteToBeginningOfLine(_:))) { $0.trash($0.selectedURLs) }
            }
            .keyboardShortcut(.delete, modifiers: .command)
        }

        CommandGroup(after: .toolbar) {
            Button(model?.showHidden == true ? "Hide Hidden Items" : "Show Hidden Items") {
                model?.showHidden.toggle()
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])
            Button(model?.showDetailsPane == true ? "Hide Details Pane" : "Show Details Pane") {
                model?.showDetailsPane.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
        }

        CommandMenu("Go") {
            Button("Back") { model?.goBack() }
                .keyboardShortcut("[")
                .disabled(model?.canGoBack != true)
            Button("Forward") { model?.goForward() }
                .keyboardShortcut("]")
                .disabled(model?.canGoForward != true)
            Button("Enclosing Folder") { model?.goUp() }
                .keyboardShortcut(.upArrow)
                .disabled(model?.canGoUp != true)
            Divider()
            Button("Go to Location…") { model?.beginAddressEdit() }
                .keyboardShortcut("l")
            Button("Search This Folder") { model?.focusSearch() }
                .keyboardShortcut("f")
            Button("Refresh") { model?.reload() }
                .keyboardShortcut("r")
            Divider()
            ForEach(Places.shared.quickAccess) { place in
                Button(place.name) { model?.navigate(to: place.url) }
            }
        }
    }

    private func route(_ textAction: Selector, file: (BrowserModel) -> Void) {
        if NSApp.keyWindow?.firstResponder is NSText || model == nil {
            NSApp.sendAction(textAction, to: nil, from: nil)
        } else if let model {
            file(model)
        }
    }
}

// MARK: Windows-style shortcuts

/// Keys that do something in Windows File Explorer but have no macOS equivalent by default.
/// They only act when focus is NOT in a text field.
@MainActor
enum KeyboardShortcuts {
    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown]) { event in
            MainActor.assumeIsolated { handle(event) }
        }
    }

    private static func handle(_ event: NSEvent) -> NSEvent? {
        guard let model = BrowserModel.model(for: event.window) else { return event }

        // Mouse side buttons: back / forward.
        if event.type == .otherMouseDown {
            switch event.buttonNumber {
            case 3: model.goBack(); return nil
            case 4: model.goForward(); return nil
            default: return event
            }
        }

        let typing = event.window?.firstResponder is NSText
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])

        switch (event.keyCode, flags) {
        case (96, []):                       // F5
            model.reload(); return nil
        case (5, [.command, .shift]):        // ⌘⇧G, like Finder's "Go to Folder"
            model.beginAddressEdit(); return nil
        default: break
        }
        if typing { return event }

        switch (event.keyCode, flags) {
        case (123, [.option]): model.goBack(); return nil              // Alt + ←
        case (124, [.option]): model.goForward(); return nil           // Alt + →
        case (126, [.option]): model.goUp(); return nil                // Alt + ↑
        case (2, [.option]): model.beginAddressEdit(); return nil      // Alt + D
        case (51, []): model.goBack(); return nil                      // Backspace
        case (117, []): model.trash(model.selectedURLs); return nil    // Delete (fn + ⌫)
        case (120, []): model.beginRename(model.selectedURLs.first); return nil  // F2
        case (49, []): QuickLook.shared.toggle(for: model); return nil          // Space: Quick Look
        case (36, []), (76, []):                                        // Return opens, like Windows
            if model.selection.isEmpty { return event }
            model.open(model.selection); return nil
        default: break
        }

        if flags.isEmpty || flags == [.shift],
           let chars = event.characters, chars.count == 1,
           let scalar = chars.unicodeScalars.first,
           CharacterSet.alphanumerics.contains(scalar) {
            model.typeSelect(chars)
            return nil
        }
        return event
    }
}
