# Pixel Agents — macOS Standalone App

A standalone macOS application version of Pixel Agents. Shows the same pixel art office where AI agents (Claude Code terminals) are animated characters, but runs as a native macOS app instead of a VS Code extension.

## Architecture

```
macos/
  project.yml              — XcodeGen project specification
  build.sh                 — Build script (webview + Xcode project)
  PixelAgents/
    PixelAgentsApp.swift    — SwiftUI @main entry point
    ContentView.swift       — Main view with WKWebView hosting the React app
    WebViewBridge.swift     — JS ↔ Swift message bridge (replaces VS Code postMessage)
    AgentManager.swift      — Terminal/process lifecycle management
    FileWatcher.swift       — GCD dispatch source + polling file watcher
    TranscriptParser.swift  — JSONL transcript parsing → webview messages
    AssetLoader.swift       — PNG → SpriteData using NSImage/NSBitmapImageRep
    LayoutPersistence.swift — Layout file I/O at ~/.pixel-agents/layout.json
    Constants.swift         — Centralized magic numbers/strings
    Models.swift            — Data models (AgentState, FurnitureAsset, etc.)
    Info.plist              — App metadata
    PixelAgents.entitlements — App sandbox entitlements
    Assets.xcassets/        — App icon (placeholder)
```

## How It Works

The macOS app reuses the **entire React webview** (`webview-ui/`) unchanged. The VS Code extension backend is replaced with Swift equivalents:

| VS Code Extension          | macOS App (Swift)           |
|----------------------------|-----------------------------|
| `vscode.WebviewViewProvider` | `WKWebView` in SwiftUI     |
| `vscode.Webview.postMessage` | `evaluateJavaScript()` dispatch |
| `acquireVsCodeApi()`       | Injected via `WKUserScript` |
| `vscode.window.createTerminal()` | Terminal.app via AppleScript |
| `fs.watch` + `fs.watchFile` | GCD `DispatchSource` + polling |
| `pngjs` PNG parsing        | `NSImage` / `NSBitmapImageRep` |
| `context.workspaceState`   | `UserDefaults`              |
| `vscode.window.showSaveDialog` | `NSSavePanel` / `NSOpenPanel` |

## Requirements

- macOS 14.0+ (Sonoma)
- Xcode 15+
- Node.js 18+ (for building the webview)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- `claude` CLI installed and available in PATH

## Quick Start

```bash
# 1. Install dependencies
cd webview-ui && npm install && cd ..

# 2. Generate Xcode project
cd macos
brew install xcodegen  # if not installed
xcodegen generate

# 3. Open in Xcode and build
open PixelAgents.xcodeproj
# Press Cmd+R to build and run
```

## Development with Hot Reload

For faster iteration on the webview UI:

```bash
# Terminal 1: Start Vite dev server
cd webview-ui && npm run dev

# Terminal 2: Build & run the Xcode project
# The app will connect to http://localhost:5173 when dist/ doesn't exist
```

## Build Script

```bash
cd macos
./build.sh
```

This will:
1. Build the webview UI (`npm run build`)
2. Copy assets to `dist/`
3. Generate the Xcode project (requires XcodeGen)
4. Build the app (requires Xcode CLI tools)

## Key Differences from VS Code Extension

1. **Terminal Management**: Instead of VS Code's integrated terminals, the macOS app opens Terminal.app windows via AppleScript. Each agent gets its own Terminal.app tab running `claude --session-id <uuid>`.

2. **File Watching**: Uses macOS's native GCD `DispatchSource.makeFileSystemObjectSource` (kernel-level events) with a polling backup, instead of Node.js `fs.watch`.

3. **Asset Loading**: Uses `NSImage` and `NSBitmapImageRep` for PNG parsing instead of the `pngjs` npm package.

4. **State Persistence**: Uses `UserDefaults` instead of VS Code's `workspaceState` and `globalState`.

5. **Message Bridge**: The webview communicates with Swift via `window.webkit.messageHandlers.pixelAgents.postMessage()`, and Swift sends messages back via `evaluateJavaScript()` dispatching `MessageEvent`s.

## Folder Selection

Click "Open Folder..." in the toolbar to select a project directory. This sets the working directory for new Claude agents (equivalent to VS Code's workspace folder).
