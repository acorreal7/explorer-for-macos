import AppKit
import SwiftUI

/// Top bar: back, forward, up, refresh, address and search.
struct NavigationBar: View {
    @ObservedObject var model: BrowserModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            NavButton(symbol: "arrow.left", help: "Back (⌥←)", enabled: model.canGoBack) { model.goBack() }
            NavButton(symbol: "arrow.right", help: "Forward (⌥→)", enabled: model.canGoForward) { model.goForward() }
            NavButton(symbol: "arrow.up", help: "Up to parent folder (⌥↑)", enabled: model.canGoUp) { model.goUp() }
            NavButton(symbol: "arrow.clockwise", help: "Refresh (F5)", enabled: true) { model.reload() }

            AddressBar(model: model)
                .layoutPriority(1)

            HStack(spacing: 6) {
                TextField("Search \(model.title)", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand { model.searchText = ""; searchFocused = false }
                if model.searchText.isEmpty {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                } else {
                    Button { model.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 240, height: 30)
            .background(BarBackground(focused: searchFocused))
            .onChange(of: model.searchFocusToken) { searchFocused = true }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

struct NavButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .regular))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(help)
    }
}

struct BarBackground: View {
    var focused = false
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(focused ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: focused ? 1.5 : 1)
            )
    }
}

/// Windows-style address bar: shows the path as breadcrumbs with drop-down chevrons; clicking
/// the empty space (or ⌘L / ⌥D) turns it into a text field where any path can be typed or pasted.
struct AddressBar: View {
    @ObservedObject var model: BrowserModel
    @StateObject private var st = AddressBarState()
    private var editing: Bool { get { st.editing } nonmutating set { st.editing = newValue } }
    private var text: String { get { st.text } nonmutating set { st.text = newValue } }
    private var userTyped: Bool { get { st.userTyped } nonmutating set { st.userTyped = newValue } }
    private var suggestions: [URL] { get { st.suggestions } nonmutating set { st.suggestions = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if editing {
                editor
            } else {
                breadcrumbs
            }
        }
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(BarBackground(focused: editing))
        .overlay(alignment: .topLeading) {
            if editing && userTyped && !suggestions.isEmpty {
                suggestionList
                    .offset(y: 33)
            }
        }
        .zIndex(10)
        .onChange(of: model.addressEditToken) { startEditing() }
        .onChange(of: model.currentURL) { if editing { text = model.currentURL.path } }
    }

    // MARK: Text mode

    private var editor: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.small(for: model.currentURL.path))
            TextField("Type a path, e.g. ~/Downloads or /Applications", text: $st.text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { submit() }
                .onExitCommand { stopEditing() }
                .onChange(of: text) {
                    if text != model.currentURL.path { userTyped = true }
                    suggestions = userTyped ? BrowserModel.suggestions(for: text) : []
                }
                .onKeyPress(.tab) {
                    guard let first = suggestions.first else { return .ignored }
                    text = first.path + "/"
                    return .handled
                }
                .onChange(of: focused) {
                    if !focused { stopEditing() }
                }
            Button { submit() } label: {
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Go")
        }
        .padding(.horizontal, 8)
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions, id: \.self) { url in
                Button {
                    model.navigate(to: url)
                    stopEditing()
                } label: {
                    HStack(spacing: 6) {
                        Image(nsImage: IconCache.small(for: url.path))
                        Text(url.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SuggestionButtonStyle())
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: 600, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        )
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
    }

    private func startEditing() {
        text = model.currentURL.path
        userTyped = false
        suggestions = []
        editing = true
        DispatchQueue.main.async {
            focused = true
            DispatchQueue.main.async {
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
        }
    }

    private func stopEditing() {
        editing = false
        focused = false
        suggestions = []
    }

    private func submit() {
        if model.navigate(typed: text) { stopEditing() }
    }

    // MARK: Breadcrumb mode

    private struct Crumb: Identifiable {
        let url: URL
        let name: String
        var id: String { url.path }
    }

    private var crumbs: [Crumb] {
        var chain: [URL] = []
        var u = model.currentURL.standardizedFileURL
        while true {
            chain.insert(u, at: 0)
            // External drives start at /Volumes/<name>, like "Local Disk (D:)" in Windows.
            if u.deletingLastPathComponent().path == "/Volumes" { break }
            if u.path == "/" { break }
            u = u.deletingLastPathComponent()
        }
        return chain.map { Crumb(url: $0, name: BrowserModel.displayName($0)) }
    }

    private var crumbRow: some View {
        HStack(spacing: 0) {
            ForEach(crumbs) { crumb in
                Button { model.navigate(to: crumb.url) } label: {
                    Text(crumb.name)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CrumbButtonStyle())
                ChevronButton { model.showSubfolderMenu(of: crumb.url) }
            }
        }
        .fixedSize()
    }

    private var breadcrumbs: some View {
        HStack(spacing: 0) {
            Image(systemName: "desktopcomputer")
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
            ChevronButton { model.showRootMenu() }
            // Show the full path if it fits; otherwise scroll to show its end (like Windows).
            ViewThatFits(in: .horizontal) {
                crumbRow
                ScrollView(.horizontal, showsIndicators: false) { crumbRow }
                    .defaultScrollAnchor(.trailing)
            }
            .layoutPriority(1)
            // Empty space: a click turns the bar into a text field.
            Color.clear
                .frame(minWidth: 40, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { startEditing() }
        }
        .contextMenu {
            Button("Edit address") { startEditing() }
            Button("Copy address") { model.copyPath([]) }
        }
        .help("Click the empty space to type a path")
    }
}

private struct ChevronButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(CrumbButtonStyle())
        .help("Show subfolders")
    }
}

private struct CrumbButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverHighlight(pressed: configuration.isPressed) { configuration.label }
    }
}

private struct SuggestionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverHighlight(pressed: configuration.isPressed, cornerRadius: 0) { configuration.label }
    }
}

struct HoverHighlight<Content: View>: View {
    var pressed: Bool
    var cornerRadius: CGFloat = 4
    @ViewBuilder var content: () -> Content
    @StateObject private var hover = HoverState()

    var body: some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.primary.opacity(pressed ? 0.16 : hover.on ? 0.08 : 0))
            )
            .onHover { hover.on = $0 }
    }
}

// ObservableObject is used instead of @State because the Command Line Tools do not ship the
// SwiftUI macro plugin.
final class AddressBarState: ObservableObject {
    @Published var editing = false
    @Published var text = ""
    @Published var userTyped = false
    @Published var suggestions: [URL] = []
}

final class HoverState: ObservableObject {
    @Published var on = false
}
