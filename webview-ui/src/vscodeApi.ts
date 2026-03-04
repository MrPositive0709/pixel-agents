declare function acquireVsCodeApi(): { postMessage(msg: unknown): void }

// acquireVsCodeApi() is provided by VS Code webview environment.
// In standalone macOS mode, it's injected by the WKWebView bridge script
// (see ContentView.swift) before this module loads.
export const vscode = acquireVsCodeApi()
