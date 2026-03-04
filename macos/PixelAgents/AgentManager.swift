import Foundation
import AppKit

/// Manages Claude agent processes (replaces VS Code terminal management)
@MainActor
final class AgentManager {
    var bridge: WebViewBridge?

    private var nextAgentId = 1
    private var nextTerminalIndex = 1
    private var agents: [Int: AgentState] = [:]
    private var activeAgentId: Int?
    private var knownJsonlFiles: Set<String> = []

    // File watching
    private var fileWatchers: [Int: FileWatcher] = [:]
    private var jsonlPollTimers: [Int: Timer] = [:]
    private var projectScanTimer: Timer?

    // Timer managers
    private var waitingTimers: [Int: Timer] = [:]
    private var permissionTimers: [Int: Timer] = [:]

    // Terminal windows (for focusing)
    private var terminalWindows: [Int: TerminalWindow] = [:]

    deinit {
        // Cleanup handled by dispose()
    }

    // MARK: - Launch New Agent

    func launchNewAgent(cwd: String) async {
        let idx = nextTerminalIndex
        nextTerminalIndex += 1

        let sessionId = UUID().uuidString
        let terminalName = "\(kTerminalNamePrefix) #\(idx)"

        let projectDir = computeProjectDir(for: cwd)
        guard let projectDir = projectDir else {
            print("[AgentManager] No project dir for: \(cwd)")
            return
        }

        let expectedFile = "\(projectDir)/\(sessionId).jsonl"
        knownJsonlFiles.insert(expectedFile)

        let id = nextAgentId
        nextAgentId += 1

        // Launch the claude process in a Terminal.app window
        let process = Process()
        let terminalWindow = TerminalWindow(
            sessionId: sessionId,
            name: terminalName,
            cwd: cwd
        )
        terminalWindows[id] = terminalWindow
        terminalWindow.launch()

        let agent = AgentState(
            id: id,
            process: process,
            terminalName: terminalName,
            projectDir: projectDir,
            jsonlFile: expectedFile
        )
        agents[id] = agent
        activeAgentId = id

        print("[AgentManager] Agent \(id): created for terminal \(terminalName)")
        bridge?.postMessage(.agentCreated(id: id, folderName: nil))

        // Poll for the JSONL file to appear
        let pollTimer = Timer.scheduledTimer(withTimeInterval: kJSONLPollIntervalSec, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self = self else { timer.invalidate(); return }
                guard self.agents[id] != nil else { timer.invalidate(); return }

                if FileManager.default.fileExists(atPath: expectedFile) {
                    print("[AgentManager] Agent \(id): found JSONL file")
                    timer.invalidate()
                    self.jsonlPollTimers.removeValue(forKey: id)
                    self.startFileWatching(agentId: id, filePath: expectedFile)
                }
            }
        }
        jsonlPollTimers[id] = pollTimer
    }

    // MARK: - Focus / Close Agent

    func focusAgent(id: Int) {
        terminalWindows[id]?.focus()
        activeAgentId = id
    }

    func closeAgent(id: Int) {
        guard let agent = agents[id] else { return }

        // Terminate the terminal window
        terminalWindows[id]?.close()
        terminalWindows.removeValue(forKey: id)

        // Cleanup
        removeAgent(id: id)
        bridge?.postMessage(.agentClosed(id: id))
    }

    // MARK: - Agent Removal

    private func removeAgent(id: Int) {
        // Stop file watching
        fileWatchers[id]?.stop()
        fileWatchers.removeValue(forKey: id)

        // Cancel timers
        jsonlPollTimers[id]?.invalidate()
        jsonlPollTimers.removeValue(forKey: id)
        waitingTimers[id]?.invalidate()
        waitingTimers.removeValue(forKey: id)
        permissionTimers[id]?.invalidate()
        permissionTimers.removeValue(forKey: id)

        if activeAgentId == id {
            activeAgentId = nil
        }

        agents.removeValue(forKey: id)
    }

    // MARK: - File Watching

    private func startFileWatching(agentId: Int, filePath: String) {
        let watcher = FileWatcher(path: filePath, pollInterval: kFileWatcherPollIntervalSec) { [weak self] in
            Task { @MainActor in
                self?.readNewLines(agentId: agentId)
            }
        }
        watcher.start()
        fileWatchers[agentId] = watcher
    }

    private func readNewLines(agentId: Int) {
        guard let agent = agents[agentId] else { return }

        do {
            let fileURL = URL(fileURLWithPath: agent.jsonlFile)
            let attrs = try FileManager.default.attributesOfItem(atPath: agent.jsonlFile)
            guard let fileSize = attrs[.size] as? UInt64, fileSize > agent.fileOffset else { return }

            let handle = try FileHandle(forReadingFrom: fileURL)
            handle.seek(toFileOffset: agent.fileOffset)
            let data = handle.readData(ofLength: Int(fileSize - agent.fileOffset))
            handle.closeFile()
            agent.fileOffset = fileSize

            guard let text = String(data: data, encoding: .utf8) else { return }
            let combined = agent.lineBuffer + text
            var lines = combined.components(separatedBy: "\n")
            agent.lineBuffer = lines.removeLast()

            let hasLines = lines.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if hasLines {
                cancelWaitingTimer(agentId: agentId)
                cancelPermissionTimer(agentId: agentId)
                if agent.permissionSent {
                    agent.permissionSent = false
                    bridge?.postMessage(.agentToolPermissionClear(id: agentId))
                }
            }

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                TranscriptParser.processLine(
                    agentId: agentId,
                    line: trimmed,
                    agents: &agents,
                    bridge: bridge,
                    waitingTimerStarter: { [weak self] id, delay in self?.startWaitingTimer(agentId: id, delay: delay) },
                    waitingTimerCanceller: { [weak self] id in self?.cancelWaitingTimer(agentId: id) },
                    permissionTimerStarter: { [weak self] id in self?.startPermissionTimer(agentId: id) },
                    permissionTimerCanceller: { [weak self] id in self?.cancelPermissionTimer(agentId: id) }
                )
            }
        } catch {
            print("[AgentManager] Read error for agent \(agentId): \(error)")
        }
    }

    // MARK: - Project Scanning (for /clear detection)

    func startProjectScan(projectDir: String) {
        guard projectScanTimer == nil else { return }

        // Seed known files
        if let files = try? FileManager.default.contentsOfDirectory(atPath: projectDir) {
            for f in files where f.hasSuffix(".jsonl") {
                knownJsonlFiles.insert("\(projectDir)/\(f)")
            }
        }

        projectScanTimer = Timer.scheduledTimer(withTimeInterval: kProjectScanIntervalSec, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.scanForNewJsonlFiles(projectDir: projectDir)
            }
        }
    }

    private func scanForNewJsonlFiles(projectDir: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: projectDir) else { return }

        for f in files where f.hasSuffix(".jsonl") {
            let fullPath = "\(projectDir)/\(f)"
            if !knownJsonlFiles.contains(fullPath) {
                knownJsonlFiles.insert(fullPath)
                if let activeId = activeAgentId {
                    print("[AgentManager] New JSONL detected: \(f), reassigning to agent \(activeId)")
                    reassignAgentToFile(agentId: activeId, newFilePath: fullPath)
                }
            }
        }
    }

    private func reassignAgentToFile(agentId: Int, newFilePath: String) {
        guard let agent = agents[agentId] else { return }

        // Stop old file watching
        fileWatchers[agentId]?.stop()
        fileWatchers.removeValue(forKey: agentId)

        // Clear activity
        clearAgentActivity(agent: agent, agentId: agentId)

        // Swap to new file
        agent.jsonlFile = newFilePath
        agent.fileOffset = 0
        agent.lineBuffer = ""

        // Start watching new file
        startFileWatching(agentId: agentId, filePath: newFilePath)
        readNewLines(agentId: agentId)
    }

    // MARK: - Timer Management

    private func startWaitingTimer(agentId: Int, delay: TimeInterval) {
        cancelWaitingTimer(agentId: agentId)
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.waitingTimers.removeValue(forKey: agentId)
                if let agent = self?.agents[agentId] {
                    agent.isWaiting = true
                }
                self?.bridge?.postMessage(.agentStatus(id: agentId, status: "waiting"))
            }
        }
        waitingTimers[agentId] = timer
    }

    private func cancelWaitingTimer(agentId: Int) {
        waitingTimers[agentId]?.invalidate()
        waitingTimers.removeValue(forKey: agentId)
    }

    private func startPermissionTimer(agentId: Int) {
        cancelPermissionTimer(agentId: agentId)
        let timer = Timer.scheduledTimer(withTimeInterval: kPermissionTimerDelaySec, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.permissionTimers.removeValue(forKey: agentId)
                guard let agent = self?.agents[agentId] else { return }

                var hasNonExempt = false
                var stuckSubagentParentToolIds: [String] = []

                for toolId in agent.activeToolIds {
                    let toolName = agent.activeToolNames[toolId] ?? ""
                    if !kPermissionExemptTools.contains(toolName) {
                        hasNonExempt = true
                        break
                    }
                }

                for (parentToolId, subToolNames) in agent.activeSubagentToolNames {
                    for (_, toolName) in subToolNames {
                        if !kPermissionExemptTools.contains(toolName) {
                            stuckSubagentParentToolIds.append(parentToolId)
                            hasNonExempt = true
                            break
                        }
                    }
                }

                if hasNonExempt {
                    agent.permissionSent = true
                    print("[AgentManager] Agent \(agentId): possible permission wait detected")
                    self?.bridge?.postMessage(.agentToolPermission(id: agentId))
                    for parentToolId in stuckSubagentParentToolIds {
                        self?.bridge?.postMessage(.subagentToolPermission(id: agentId, parentToolId: parentToolId))
                    }
                }
            }
        }
        permissionTimers[agentId] = timer
    }

    private func cancelPermissionTimer(agentId: Int) {
        permissionTimers[agentId]?.invalidate()
        permissionTimers.removeValue(forKey: agentId)
    }

    private func clearAgentActivity(agent: AgentState, agentId: Int) {
        agent.activeToolIds.removeAll()
        agent.activeToolStatuses.removeAll()
        agent.activeToolNames.removeAll()
        agent.activeSubagentToolIds.removeAll()
        agent.activeSubagentToolNames.removeAll()
        agent.isWaiting = false
        agent.permissionSent = false
        cancelPermissionTimer(agentId: agentId)
        bridge?.postMessage(.agentToolsClear(id: agentId))
        bridge?.postMessage(.agentStatus(id: agentId, status: "active"))
    }

    // MARK: - Cleanup

    func dispose() {
        projectScanTimer?.invalidate()
        projectScanTimer = nil

        for id in Array(agents.keys) {
            removeAgent(id: id)
        }
    }

    // MARK: - Helpers

    private func computeProjectDir(for cwd: String) -> String? {
        let dirName = cwd.map { c -> String in
            if c == ":" || c == "\\" || c == "/" { return "-" }
            if c.isLetter || c.isNumber || c == "-" { return String(c) }
            return "-"
        }.joined()
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(homeDir)/.claude/projects/\(dirName)"
    }
}

// MARK: - Terminal Window

/// Manages a Terminal.app window running Claude
final class TerminalWindow {
    let sessionId: String
    let name: String
    let cwd: String

    init(sessionId: String, name: String, cwd: String) {
        self.sessionId = sessionId
        self.name = name
        self.cwd = cwd
    }

    func launch() {
        // Use AppleScript to open a Terminal.app window with claude
        let script = """
        tell application "Terminal"
            activate
            set newTab to do script "cd \(escapeForAppleScript(cwd)) && claude --session-id \(sessionId)"
            set custom title of newTab to "\(escapeForAppleScript(name))"
        end tell
        """

        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
            if let error = error {
                print("[TerminalWindow] AppleScript error: \(error)")
            }
        }
    }

    func focus() {
        let script = """
        tell application "Terminal"
            activate
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
        }
    }

    func close() {
        // Send Ctrl+C then exit to the terminal
        let script = """
        tell application "Terminal"
            set windowList to every window
            repeat with w in windowList
                repeat with t in tabs of w
                    if custom title of t is "\(escapeForAppleScript(name))" then
                        do script "exit" in t
                    end if
                end repeat
            end repeat
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
        }
    }

    private func escapeForAppleScript(_ str: String) -> String {
        return str.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
