import SwiftUI
import WebKit

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var showFolderPicker = false

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                Text("Pixel Agents")
                    .font(.headline)
                    .padding(.leading, 8)

                Spacer()

                Button("Open Folder...") {
                    showFolderPicker = true
                }
                .padding(.trailing, 8)
            }
            .frame(height: 36)
            .background(Color(nsColor: .windowBackgroundColor))

            // WebView
            PixelAgentsWebView(appState: appState)
        }
        .fileImporter(
            isPresented: $showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                appState.workingDirectory = url.path
                if let pd = appState.computeProjectDir(for: url.path) {
                    appState.projectDir = pd
                    appState.agentManager.startProjectScan(projectDir: pd)
                }
            }
        }
    }
}

// MARK: - WKWebView wrapper

struct PixelAgentsWebView: NSViewRepresentable {
    let appState: AppState

    func makeCoordinator() -> WebViewBridge {
        return WebViewBridge(appState: appState)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let contentController = WKUserContentController()

        // Register message handler for webview -> native communication
        contentController.add(context.coordinator, name: "pixelAgents")

        // Inject bridge script that replaces acquireVsCodeApi()
        let bridgeScript = WKUserScript(
            source: """
            window.__PIXEL_AGENTS_STANDALONE__ = true;
            window.acquireVsCodeApi = function() {
                return {
                    postMessage: function(msg) {
                        window.webkit.messageHandlers.pixelAgents.postMessage(JSON.stringify(msg));
                    }
                };
            };
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(bridgeScript)

        config.userContentController = contentController

        // Allow local file access
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")

        #if DEBUG
        // Enable Web Inspector in debug builds
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }
        #endif

        context.coordinator.webView = webView
        appState.setup(bridge: context.coordinator)

        // Load the webview UI
        loadWebviewUI(webView: webView)

        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        // No dynamic updates needed
    }

    private func loadWebviewUI(webView: WKWebView) {
        // Try loading from built dist directory first
        if let distURL = findDistIndex() {
            let dirURL = distURL.deletingLastPathComponent()
            webView.loadFileURL(distURL, allowingReadAccessTo: dirURL)
            print("[PixelAgents] Loading webview from: \(distURL.path)")
            return
        }

        // Try loading from dev server (development mode)
        let devURL = URL(string: "http://localhost:5173")!
        webView.load(URLRequest(url: devURL))
        print("[PixelAgents] Loading webview from dev server: \(devURL)")
    }

    private func findDistIndex() -> URL? {
        // Check app bundle
        if let resourcePath = Bundle.main.resourcePath {
            let bundledIndex = URL(fileURLWithPath: resourcePath)
                .appendingPathComponent("webview/index.html")
            if FileManager.default.fileExists(atPath: bundledIndex.path) {
                return bundledIndex
            }
        }

        // Check relative to project root (development)
        let execPath = Bundle.main.bundlePath
        var searchPath = URL(fileURLWithPath: execPath)
        for _ in 0..<6 {
            searchPath = searchPath.deletingLastPathComponent()
            let candidate = searchPath.appendingPathComponent("dist/webview/index.html")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        return nil
    }
}
