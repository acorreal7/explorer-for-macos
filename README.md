# Explorer for macOS

A file browser for macOS that works like Windows File Explorer. Native SwiftUI app, no
dependencies.

If you come from Windows and find Finder frustrating, Explorer gives you an editable
address bar, a Details view with folders first, cut & paste, and the keyboard shortcuts you
already know.

## Requirements

- macOS 14.4 or later
- Xcode Command Line Tools (`xcode-select --install`)

## Build and install

```bash
./build.sh --install
```

This builds `build/Explorer.app` and copies it to `~/Applications`.

## Features

- **Address bar**: shows the path as breadcrumbs (`Macintosh HD › Users › …`). Each `›`
  drops down the subfolders at that level. Click the empty space (or press `⌘L` / `⌥D`) to
  turn it into a text field and type or paste any path: `~`, paths relative to the current
  folder, `file://…`, quoted paths and shortcuts like `downloads` or `desktop` all work.
  Matching folders are suggested as you type; `Tab` completes the first one. Typing a file
  path opens the file.
- **Navigation**: back, forward, up and refresh. The folder refreshes itself when it changes
  on disk. Going up or back selects the folder you came from.
- **Quick Look**: the space bar previews the selection (PDF, images, video, Office, code…);
  ↑/↓ walk the list while the preview stays open and space closes it.
- **Search**: the search box filters the current folder instantly, then searches every
  subfolder, with a *Folder* column showing where each result lives (up to 5,000 results;
  `~/Library` is only searched when the search starts inside it).
- **In-place rename**: F2 (or *Rename*) edits the name right in the row, with the extension
  left out of the selection; Return confirms, Esc cancels and clicking elsewhere confirms.
- **Details view**: sortable Name, Date modified, Type and Size columns; folders always first.
- **Navigation pane**: Quick access, pinned folders (right-click › *Pin to Quick access*) and
  drives.
- **File operations**: new folder or text document, cut, copy, paste (also between Finder and
  Explorer), rename, share, move to Trash, drag and drop (moves on the same drive, copies
  across drives; hold `⌥` to always copy), *Open with*, copy as path, open in Terminal, show
  in Finder.
- **Tabs and windows**: `⌘T` new tab, `⌘N` new window; right-click a folder › *Open in new
  tab*.
- **Details pane** (*Details* button): large icon, type, size, dates and location.

## Keyboard shortcuts

| Windows | Explorer | Action |
| --- | --- | --- |
| Alt+← / Alt+→ / Alt+↑ | ⌥← / ⌥→ / ⌥↑ (or ⌘[ / ⌘] / ⌘↑) | Back / Forward / Up |
| Backspace | ⌫ | Back |
| Ctrl+L / Alt+D | ⌘L / ⌥D / ⌘⇧G | Type a path |
| Ctrl+F | ⌘F | Search this folder |
| F5 | F5 / ⌘R | Refresh |
| F2 | F2 | Rename in place |
| Alt+P (preview pane) | Space | Quick Look |
| Delete | fn+⌫ / ⌘⌫ | Move to Trash |
| Enter | ↩ | Open |
| Ctrl+X / C / V / A | ⌘X / C / V / A | Cut / Copy / Paste / Select all |
| Ctrl+Shift+N | ⌘⇧N | New folder |
| Ctrl+Shift+C | ⌘⌥C | Copy as path |
| — | ⌘⇧. | Show or hide hidden items |

The mouse side buttons also go back and forward.

## Using it as the default file browser

Menu **Explorer › Use as Default File Browser**. After that, *Show in Finder* / *Show in
folder* in other apps (browsers, VS Code, Mail…) and `open -R` in Terminal open Explorer
with the file selected. Apps that were already running pick up the change after a restart.

It writes the global `NSFileViewer` preference
(`defaults write -g NSFileViewer -string io.github.acorreal7.explorer`).
**Explorer › Restore Finder as Default** removes it (`defaults delete -g NSFileViewer`).

What macOS doesn't let you change: Finder still owns the Desktop, its Dock icon, folders
opened from Finder itself and, since macOS 27, the app that opens folders from other apps or
with `open <folder>` (Launch Services rejects the change for that type).

## Permissions

macOS asks for permission the first time you open Desktop, Documents, Downloads or an
external drive. For protected system folders (such as `~/Library/Mail`), grant
*Full Disk Access* to Explorer in System Settings › Privacy & Security.

## License

MIT. See [LICENSE](LICENSE).
