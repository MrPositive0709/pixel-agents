import SwiftUI

@main
struct PixelAgentsApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 800, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1200, height: 800)
    }
}

/// Central app state that coordinates all managers
@MainActor
final class AppState: ObservableObject {
    let agentManager: AgentManager
    let assetLoader: AssetLoader
    let layoutPersistence: LayoutPersistence
    var bridge: WebViewBridge?

    @Published var projectDir: String?
    @Published var workingDirectory: String

    init() {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        // Default to home directory; can be changed via folder picker
        self.workingDirectory = homeDir
        self.agentManager = AgentManager()
        self.assetLoader = AssetLoader()
        self.layoutPersistence = LayoutPersistence()
    }

    func setup(bridge: WebViewBridge) {
        self.bridge = bridge
        self.agentManager.bridge = bridge
    }

    func computeProjectDir(for cwd: String) -> String? {
        let dirName = cwd.replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        let projectDir = "\(homeDir)/.claude/projects/\(dirName)"
        return projectDir
    }

    func handleWebviewReady() {
        // Send settings
        let soundEnabled = UserDefaults.standard.bool(forKey: kSoundEnabledKey)
        bridge?.postMessage(.settingsLoaded(soundEnabled: soundEnabled))

        // Load assets
        Task {
            await loadAndSendAssets()
        }
    }

    private func loadAndSendAssets() async {
        guard let bridge = bridge else { return }

        // Determine assets root - look for assets in the app bundle or the source tree
        let assetsRoot = findAssetsRoot()
        guard let assetsRoot = assetsRoot else {
            print("[PixelAgents] No assets directory found")
            sendLayout()
            return
        }

        // Load character sprites
        if let charSprites = assetLoader.loadCharacterSprites(assetsRoot: assetsRoot) {
            let charData = charSprites.characters.map { char -> [String: [SpriteData]] in
                return ["down": char.down, "up": char.up, "right": char.right]
            }
            bridge.postMessage(.characterSpritesLoaded(characters: [charData]))
        }

        // Load floor tiles
        if let floorTiles = assetLoader.loadFloorTiles(assetsRoot: assetsRoot) {
            bridge.postMessage(.floorTilesLoaded(sprites: floorTiles.sprites))
        }

        // Load wall tiles
        if let wallTiles = assetLoader.loadWallTiles(assetsRoot: assetsRoot) {
            bridge.postMessage(.wallTilesLoaded(sprites: wallTiles.sprites))
        }

        // Load furniture assets
        if let assets = assetLoader.loadFurnitureAssets(assetsRoot: assetsRoot) {
            bridge.postMessage(.furnitureAssetsLoaded(catalog: assets.catalog, sprites: assets.sprites))
        }

        // Load default layout
        let defaultLayout = assetLoader.loadDefaultLayout(assetsRoot: assetsRoot)

        // Send layout
        sendLayout(defaultLayout: defaultLayout)

        // Start layout file watcher
        layoutPersistence.watchLayoutFile { [weak self] layout in
            DispatchQueue.main.async {
                self?.bridge?.postMessage(.layoutLoaded(layout: layout))
            }
        }

        // Set up project scanning
        if let pd = computeProjectDir(for: workingDirectory) {
            projectDir = pd
            agentManager.startProjectScan(projectDir: pd)
        }

        // Send existing agents (empty on first launch)
        bridge.postMessage(.existingAgents(agents: [], agentMeta: [:], folderNames: [:]))
    }

    private func findAssetsRoot() -> String? {
        // Check app bundle resources
        if let resourcePath = Bundle.main.resourcePath {
            let bundledAssets = "\(resourcePath)/assets"
            if FileManager.default.fileExists(atPath: bundledAssets) {
                return resourcePath
            }
        }

        // Check dist/webview relative to the project (development mode)
        // Walk up from the executable to find the project root
        let execPath = Bundle.main.bundlePath
        var searchPath = URL(fileURLWithPath: execPath)
        for _ in 0..<6 {
            searchPath = searchPath.deletingLastPathComponent()
            let candidate = searchPath.appendingPathComponent("webview-ui/public/assets").path
            if FileManager.default.fileExists(atPath: candidate) {
                return searchPath.appendingPathComponent("webview-ui/public").path
            }
            // Also check dist/assets (built)
            let distCandidate = searchPath.appendingPathComponent("dist/assets").path
            if FileManager.default.fileExists(atPath: distCandidate) {
                return searchPath.appendingPathComponent("dist").path
            }
        }

        return nil
    }

    func sendLayout(defaultLayout: [String: Any]? = nil) {
        let layout = layoutPersistence.migrateAndLoadLayout(defaultLayout: defaultLayout)
        bridge?.postMessage(.layoutLoaded(layout: layout))
    }
}
