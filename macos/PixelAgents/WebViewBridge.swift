import Foundation
import WebKit

/// Bridges communication between WKWebView (JS) and Swift backend.
/// Replaces VS Code's postMessage protocol.
@MainActor
final class WebViewBridge: NSObject, WKScriptMessageHandler {
    weak var webView: WKWebView?
    private weak var appState: AppState?

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    // MARK: - Swift -> JavaScript

    /// Send a message to the webview (equivalent to vscode.Webview.postMessage)
    func postMessage(_ message: WebViewMessage) {
        let json = message.toJSON()
        let script = "window.dispatchEvent(new MessageEvent('message', { data: \(json) }));"
        webView?.evaluateJavaScript(script) { _, error in
            if let error = error {
                print("[WebViewBridge] Error posting message: \(error)")
            }
        }
    }

    /// Send a raw JSON dictionary to the webview
    func postRawMessage(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        let script = "window.dispatchEvent(new MessageEvent('message', { data: \(json) }));"
        webView?.evaluateJavaScript(script) { _, error in
            if let error = error {
                print("[WebViewBridge] Error posting raw message: \(error)")
            }
        }
    }

    // MARK: - JavaScript -> Swift (WKScriptMessageHandler)

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "pixelAgents" else { return }
        guard let jsonString = message.body as? String,
              let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = dict["type"] as? String else {
            print("[WebViewBridge] Invalid message from webview")
            return
        }

        Task { @MainActor in
            self.handleWebviewMessage(type: type, data: dict)
        }
    }

    // MARK: - Message Dispatch

    private func handleWebviewMessage(type: String, data: [String: Any]) {
        guard let appState = appState else { return }

        switch type {
        case "webviewReady":
            appState.handleWebviewReady()

        case "openClaude":
            let folderPath = data["folderPath"] as? String
            Task {
                await appState.agentManager.launchNewAgent(
                    cwd: folderPath ?? appState.workingDirectory
                )
            }

        case "focusAgent":
            if let id = data["id"] as? Int {
                appState.agentManager.focusAgent(id: id)
            }

        case "closeAgent":
            if let id = data["id"] as? Int {
                appState.agentManager.closeAgent(id: id)
            }

        case "saveAgentSeats":
            if let seats = data["seats"] {
                UserDefaults.standard.set(seats, forKey: kAgentSeatsKey)
            }

        case "saveLayout":
            if let layout = data["layout"] as? [String: Any] {
                appState.layoutPersistence.markOwnWrite()
                appState.layoutPersistence.writeLayoutToFile(layout: layout)
            }

        case "setSoundEnabled":
            if let enabled = data["enabled"] as? Bool {
                UserDefaults.standard.set(enabled, forKey: kSoundEnabledKey)
            }

        case "openSessionsFolder":
            if let pd = appState.projectDir,
               FileManager.default.fileExists(atPath: pd) {
                NSWorkspace.shared.open(URL(fileURLWithPath: pd))
            }

        case "exportLayout":
            handleExportLayout()

        case "importLayout":
            handleImportLayout()

        default:
            print("[WebViewBridge] Unknown message type: \(type)")
        }
    }

    // MARK: - Export/Import

    private func handleExportLayout() {
        let layout = appState?.layoutPersistence.readLayoutFromFile()
        guard let layout = layout else {
            showAlert(message: "No saved layout to export.", style: .warning)
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "pixel-agents-layout.json"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try JSONSerialization.data(withJSONObject: layout, options: [.prettyPrinted])
                try data.write(to: url)
                self?.showAlert(message: "Layout exported successfully.", style: .informational)
            } catch {
                self?.showAlert(message: "Failed to export layout: \(error.localizedDescription)", style: .critical)
            }
        }
    }

    private func handleImportLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try Data(contentsOf: url)
                guard let imported = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self?.showAlert(message: "Invalid layout file.", style: .critical)
                    return
                }
                guard imported["version"] as? Int == 1,
                      imported["tiles"] is [Any] else {
                    self?.showAlert(message: "Invalid layout file format.", style: .critical)
                    return
                }
                self?.appState?.layoutPersistence.markOwnWrite()
                self?.appState?.layoutPersistence.writeLayoutToFile(layout: imported)
                Task { @MainActor in
                    self?.postMessage(.layoutLoaded(layout: imported))
                }
                self?.showAlert(message: "Layout imported successfully.", style: .informational)
            } catch {
                self?.showAlert(message: "Failed to read layout file: \(error.localizedDescription)", style: .critical)
            }
        }
    }

    private func showAlert(message: String, style: NSAlert.Style) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Pixel Agents"
            alert.informativeText = message
            alert.alertStyle = style
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}
