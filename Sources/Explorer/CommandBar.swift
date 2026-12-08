import SwiftUI

/// Command bar: New, cut, copy, paste, rename, share, delete, Sort, View.
struct CommandBar: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        let selected = model.selectedURLs
        HStack(spacing: 4) {
            Menu {
                Button { model.newFolder() } label: { Label("Folder", systemImage: "folder.badge.plus") }
                Button { model.newTextFile() } label: { Label("Text Document", systemImage: "doc.text") }
            } label: {
                Label("New", systemImage: "plus.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.trailing, 6)

            BarDivider()
            ToolIcon(symbol: "scissors", help: "Cut (⌘X)", enabled: !selected.isEmpty) { model.cut(selected) }
            ToolIcon(symbol: "doc.on.doc", help: "Copy (⌘C)", enabled: !selected.isEmpty) { model.copy(selected) }
            ToolIcon(symbol: "doc.on.clipboard", help: "Paste (⌘V)", enabled: true) { model.paste() }
            ToolIcon(symbol: "character.cursor.ibeam", help: "Rename (F2)", enabled: selected.count == 1) {
                model.beginRename(selected.first)
            }
            if selected.isEmpty {
                ToolIcon(symbol: "square.and.arrow.up", help: "Share", enabled: false) {}
            } else {
                ShareLink(items: selected) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14))
                        .frame(width: 30, height: 28)
                }
                .buttonStyle(.borderless)
                .help("Share")
            }
            ToolIcon(symbol: "trash", help: "Move to Trash (⌘⌫ or fn+⌫)", enabled: !selected.isEmpty) { model.trash(selected) }
            BarDivider()

            Menu {
                Picker("Sort by", selection: Binding(get: { model.sortField }, set: { model.setSort($0) })) {
                    ForEach(SortField.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Order", selection: Binding(get: { model.sortAscending }, set: { model.setSort(ascending: $0) })) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)

            Menu {
                Toggle("Hidden items", isOn: $model.showHidden)
                Toggle("Details pane", isOn: $model.showDetailsPane)
            } label: {
                Label("View", systemImage: "line.3.horizontal")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)

            BarDivider()
            Menu {
                Button("Copy as path") { model.copyPath(selected) }
                Button("Open in Terminal") { model.openInTerminal() }
                Button("Show in Finder") { model.revealInFinder(selected) }
                Divider()
                if Places.shared.isPinned(model.currentURL) {
                    Button("Unpin this folder from Quick access") { Places.shared.unpin(model.currentURL) }
                } else {
                    Button("Pin this folder to Quick access") { Places.shared.pin(model.currentURL) }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 6)

            Spacer()

            Toggle(isOn: $model.showDetailsPane) {
                Label("Details", systemImage: "sidebar.right")
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .labelStyle(.titleAndIcon)
    }
}

private struct BarDivider: View {
    var body: some View {
        Divider().frame(height: 20).padding(.horizontal, 4)
    }
}

private struct ToolIcon: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(help)
    }
}
