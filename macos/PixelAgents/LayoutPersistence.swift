import Foundation

/// Manages layout file I/O at ~/.pixel-agents/layout.json
/// (replaces Node.js layoutPersistence.ts)
final class LayoutPersistence {
    private var skipNextChange = false
    private var lastMtime: Date?
    private var layoutWatcher: FileWatcher?

    // MARK: - File Path

    private var layoutFilePath: String {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(homeDir)/\(kLayoutFileDir)/\(kLayoutFileName)"
    }

    // MARK: - Read

    func readLayoutFromFile() -> [String: Any]? {
        let filePath = layoutFilePath
        guard FileManager.default.fileExists(atPath: filePath),
              let data = FileManager.default.contents(atPath: filePath),
              let layout = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return layout
    }

    // MARK: - Write (atomic via .tmp + rename)

    func writeLayoutToFile(layout: [String: Any]) {
        let filePath = layoutFilePath
        let dir = (filePath as NSString).deletingLastPathComponent

        do {
            // Ensure directory exists
            if !FileManager.default.fileExists(atPath: dir) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            }

            let data = try JSONSerialization.data(withJSONObject: layout, options: [.prettyPrinted])
            let tmpPath = filePath + ".tmp"
            try data.write(to: URL(fileURLWithPath: tmpPath))

            // Atomic rename
            if FileManager.default.fileExists(atPath: filePath) {
                try FileManager.default.removeItem(atPath: filePath)
            }
            try FileManager.default.moveItem(atPath: tmpPath, toPath: filePath)
        } catch {
            print("[LayoutPersistence] Failed to write layout file: \(error)")
        }
    }

    // MARK: - Migrate and Load

    /// Load layout with fallback chain:
    /// 1. If file exists -> return it
    /// 2. If defaultLayout provided -> write to file, return it
    /// 3. Else -> return nil
    func migrateAndLoadLayout(defaultLayout: [String: Any]? = nil) -> [String: Any]? {
        // 1. Try file
        if let fromFile = readLayoutFromFile() {
            print("[LayoutPersistence] Layout loaded from file")
            return fromFile
        }

        // 2. Use bundled default
        if let defaultLayout = defaultLayout {
            print("[LayoutPersistence] Writing bundled default layout to file")
            writeLayoutToFile(layout: defaultLayout)
            return defaultLayout
        }

        // 3. Nothing
        return nil
    }

    // MARK: - File Watching

    func markOwnWrite() {
        skipNextChange = true
        // Update lastMtime preemptively
        lastMtime = modificationDate()
    }

    func watchLayoutFile(onExternalChange: @escaping ([String: Any]) -> Void) {
        let filePath = layoutFilePath
        lastMtime = modificationDate()

        layoutWatcher = FileWatcher(path: filePath, pollInterval: kLayoutFilePollIntervalSec) { [weak self] in
            guard let self = self else { return }

            let currentMtime = self.modificationDate()
            if let current = currentMtime, let last = self.lastMtime, current <= last {
                return
            }
            self.lastMtime = currentMtime

            if self.skipNextChange {
                self.skipNextChange = false
                return
            }

            guard let layout = self.readLayoutFromFile() else { return }
            print("[LayoutPersistence] External layout change detected")
            onExternalChange(layout)
        }
        layoutWatcher?.start()
    }

    func stopWatching() {
        layoutWatcher?.stop()
        layoutWatcher = nil
    }

    // MARK: - Helpers

    private func modificationDate() -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: layoutFilePath)
        return attrs?[.modificationDate] as? Date
    }
}
