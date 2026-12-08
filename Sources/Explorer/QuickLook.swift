import AppKit
import Quartz

/// Quick Look with the space bar, like Finder.
/// The panel looks for its controller in the responder chain; `AppDelegate` handles it.
@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLook()

    private weak var model: BrowserModel?
    private var urls: [URL] = []

    private var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false)
    }

    func toggle(for model: BrowserModel) {
        if isVisible {
            QLPreviewPanel.shared()?.orderOut(nil)
            return
        }
        let selected = model.selectedURLs
        guard !selected.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.model = model
        urls = selected
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    /// While the panel is open, it follows the list selection.
    func selectionChanged(in model: BrowserModel) {
        guard isVisible, model === self.model else { return }
        let selected = model.selectedURLs
        guard !selected.isEmpty, selected != urls else { return }
        urls = selected
        QLPreviewPanel.shared()?.reloadData()
    }

    func attach(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
    }

    func detach(_ panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    // MARK: QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { urls.indices.contains(index) ? urls[index] as NSURL : nil }
    }

    // MARK: QLPreviewPanelDelegate

    /// ↑ / ↓ with the panel open walk the list; the space bar closes it.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        let keyCode = event.keyCode
        return MainActor.assumeIsolated {
            switch keyCode {
            case 49:
                panel.orderOut(nil)
                return true
            case 125, 126:
                guard let model, urls.count <= 1 else { return false }
                model.moveSelection(by: keyCode == 125 ? 1 : -1)
                return true
            default:
                return false
            }
        }
    }
}
