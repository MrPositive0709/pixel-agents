import Foundation

/// Watches a file for changes using dispatch sources and polling backup
/// (replaces Node.js fs.watch + fs.watchFile hybrid approach)
final class FileWatcher {
    private let path: String
    private let pollInterval: TimeInterval
    private let onChange: () -> Void

    private var dispatchSource: DispatchSourceFileSystemObject?
    private var pollTimer: Timer?
    private var lastModTime: Date?
    private var fileDescriptor: Int32 = -1
    private var stopped = false

    init(path: String, pollInterval: TimeInterval = 1.0, onChange: @escaping () -> Void) {
        self.path = path
        self.pollInterval = pollInterval
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func start() {
        // Record initial modification time
        lastModTime = modificationDate()

        // Primary: GCD dispatch source (kernel-level file events)
        startDispatchSource()

        // Secondary: polling backup (reliable across all scenarios)
        pollTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.checkForChanges()
        }
    }

    func stop() {
        stopped = true

        dispatchSource?.cancel()
        dispatchSource = nil

        if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }

        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Private

    private func startDispatchSource() {
        fileDescriptor = open(path, O_EVTONLY)
        guard fileDescriptor >= 0 else {
            print("[FileWatcher] Cannot open file for watching: \(path)")
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor,
            eventMask: [.write, .extend, .rename],
            queue: .main
        )

        source.setEventHandler { [weak self] in
            self?.checkForChanges()
        }

        source.setCancelHandler { [weak self] in
            if let fd = self?.fileDescriptor, fd >= 0 {
                close(fd)
                self?.fileDescriptor = -1
            }
        }

        source.resume()
        dispatchSource = source
    }

    private func checkForChanges() {
        guard !stopped else { return }

        let currentModTime = modificationDate()
        if let current = currentModTime, let last = lastModTime, current > last {
            lastModTime = current
            onChange()
        } else if currentModTime != nil && lastModTime == nil {
            lastModTime = currentModTime
            onChange()
        }
    }

    private func modificationDate() -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return attrs?[.modificationDate] as? Date
    }
}
