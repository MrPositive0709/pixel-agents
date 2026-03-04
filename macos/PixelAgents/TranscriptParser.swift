import Foundation

/// Parses JSONL transcript lines and dispatches messages to the webview
/// (replaces Node.js transcriptParser.ts)
enum TranscriptParser {

    // MARK: - Tool Status Formatting

    static func formatToolStatus(toolName: String, input: [String: Any]) -> String {
        let baseName: (Any?) -> String = { path in
            guard let p = path as? String else { return "" }
            return (p as NSString).lastPathComponent
        }

        switch toolName {
        case "Read":
            return "Reading \(baseName(input["file_path"]))"
        case "Edit":
            return "Editing \(baseName(input["file_path"]))"
        case "Write":
            return "Writing \(baseName(input["file_path"]))"
        case "Bash":
            let cmd = (input["command"] as? String) ?? ""
            let truncated = cmd.count > kBashCommandDisplayMaxLength
                ? String(cmd.prefix(kBashCommandDisplayMaxLength)) + "\u{2026}"
                : cmd
            return "Running: \(truncated)"
        case "Glob":
            return "Searching files"
        case "Grep":
            return "Searching code"
        case "WebFetch":
            return "Fetching web content"
        case "WebSearch":
            return "Searching the web"
        case "Task":
            let desc = (input["description"] as? String) ?? ""
            if !desc.isEmpty {
                let truncated = desc.count > kTaskDescriptionDisplayMaxLength
                    ? String(desc.prefix(kTaskDescriptionDisplayMaxLength)) + "\u{2026}"
                    : desc
                return "Subtask: \(truncated)"
            }
            return "Running subtask"
        case "AskUserQuestion":
            return "Waiting for your answer"
        case "EnterPlanMode":
            return "Planning"
        case "NotebookEdit":
            return "Editing notebook"
        default:
            return "Using \(toolName)"
        }
    }

    // MARK: - Process Transcript Line

    static func processLine(
        agentId: Int,
        line: String,
        agents: inout [Int: AgentState],
        bridge: WebViewBridge?,
        waitingTimerStarter: (Int, TimeInterval) -> Void,
        waitingTimerCanceller: (Int) -> Void,
        permissionTimerStarter: (Int) -> Void,
        permissionTimerCanceller: (Int) -> Void
    ) {
        guard let agent = agents[agentId] else { return }

        guard let data = line.data(using: .utf8),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return  // Ignore malformed lines
        }

        let recordType = record["type"] as? String ?? ""

        if recordType == "assistant" {
            handleAssistantRecord(
                agentId: agentId, agent: agent, record: record, bridge: bridge,
                waitingTimerStarter: waitingTimerStarter,
                waitingTimerCanceller: waitingTimerCanceller,
                permissionTimerStarter: permissionTimerStarter
            )
        } else if recordType == "progress" {
            handleProgressRecord(
                agentId: agentId, agent: agent, record: record, bridge: bridge,
                permissionTimerStarter: permissionTimerStarter
            )
        } else if recordType == "user" {
            handleUserRecord(
                agentId: agentId, agent: agent, record: record, bridge: bridge,
                waitingTimerCanceller: waitingTimerCanceller,
                permissionTimerCanceller: permissionTimerCanceller
            )
        } else if recordType == "system" {
            let subtype = record["subtype"] as? String
            if subtype == "turn_duration" {
                waitingTimerCanceller(agentId)
                permissionTimerCanceller(agentId)

                if !agent.activeToolIds.isEmpty {
                    agent.activeToolIds.removeAll()
                    agent.activeToolStatuses.removeAll()
                    agent.activeToolNames.removeAll()
                    agent.activeSubagentToolIds.removeAll()
                    agent.activeSubagentToolNames.removeAll()
                    bridge?.postMessage(.agentToolsClear(id: agentId))
                }

                agent.isWaiting = true
                agent.permissionSent = false
                agent.hadToolsInTurn = false
                bridge?.postMessage(.agentStatus(id: agentId, status: "waiting"))
            }
        }
    }

    // MARK: - Record Handlers

    private static func handleAssistantRecord(
        agentId: Int,
        agent: AgentState,
        record: [String: Any],
        bridge: WebViewBridge?,
        waitingTimerStarter: (Int, TimeInterval) -> Void,
        waitingTimerCanceller: (Int) -> Void,
        permissionTimerStarter: (Int) -> Void
    ) {
        guard let message = record["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return }

        let hasToolUse = content.contains { ($0["type"] as? String) == "tool_use" }

        if hasToolUse {
            waitingTimerCanceller(agentId)
            agent.isWaiting = false
            agent.hadToolsInTurn = true
            bridge?.postMessage(.agentStatus(id: agentId, status: "active"))

            var hasNonExemptTool = false

            for block in content {
                guard (block["type"] as? String) == "tool_use",
                      let blockId = block["id"] as? String else { continue }

                let toolName = (block["name"] as? String) ?? ""
                let input = (block["input"] as? [String: Any]) ?? [:]
                let status = formatToolStatus(toolName: toolName, input: input)

                print("[TranscriptParser] Agent \(agentId) tool start: \(blockId) \(status)")
                agent.activeToolIds.insert(blockId)
                agent.activeToolStatuses[blockId] = status
                agent.activeToolNames[blockId] = toolName

                if !kPermissionExemptTools.contains(toolName) {
                    hasNonExemptTool = true
                }

                bridge?.postMessage(.agentToolStart(id: agentId, toolId: blockId, status: status))
            }

            if hasNonExemptTool {
                permissionTimerStarter(agentId)
            }
        } else {
            let hasText = content.contains { ($0["type"] as? String) == "text" }
            if hasText && !agent.hadToolsInTurn {
                waitingTimerStarter(agentId, kTextIdleDelaySec)
            }
        }
    }

    private static func handleUserRecord(
        agentId: Int,
        agent: AgentState,
        record: [String: Any],
        bridge: WebViewBridge?,
        waitingTimerCanceller: (Int) -> Void,
        permissionTimerCanceller: (Int) -> Void
    ) {
        guard let message = record["message"] as? [String: Any],
              let content = message["content"] else { return }

        if let blocks = content as? [[String: Any]] {
            let hasToolResult = blocks.contains { ($0["type"] as? String) == "tool_result" }

            if hasToolResult {
                for block in blocks {
                    guard (block["type"] as? String) == "tool_result",
                          let toolUseId = block["tool_use_id"] as? String else { continue }

                    print("[TranscriptParser] Agent \(agentId) tool done: \(toolUseId)")

                    // If completed tool was Task, clear sub-agent
                    if agent.activeToolNames[toolUseId] == "Task" {
                        agent.activeSubagentToolIds.removeValue(forKey: toolUseId)
                        agent.activeSubagentToolNames.removeValue(forKey: toolUseId)
                        bridge?.postMessage(.subagentClear(id: agentId, parentToolId: toolUseId))
                    }

                    agent.activeToolIds.remove(toolUseId)
                    agent.activeToolStatuses.removeValue(forKey: toolUseId)
                    agent.activeToolNames.removeValue(forKey: toolUseId)

                    let capturedToolId = toolUseId
                    DispatchQueue.main.asyncAfter(deadline: .now() + kToolDoneDelaySec) {
                        bridge?.postMessage(.agentToolDone(id: agentId, toolId: capturedToolId))
                    }
                }

                if agent.activeToolIds.isEmpty {
                    agent.hadToolsInTurn = false
                }
            } else {
                // New user text prompt
                waitingTimerCanceller(agentId)
                permissionTimerCanceller(agentId)
                clearAgentActivity(agent: agent, agentId: agentId, bridge: bridge)
                agent.hadToolsInTurn = false
            }
        } else if let text = content as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            // New user text prompt
            waitingTimerCanceller(agentId)
            permissionTimerCanceller(agentId)
            clearAgentActivity(agent: agent, agentId: agentId, bridge: bridge)
            agent.hadToolsInTurn = false
        }
    }

    private static func handleProgressRecord(
        agentId: Int,
        agent: AgentState,
        record: [String: Any],
        bridge: WebViewBridge?,
        permissionTimerStarter: (Int) -> Void
    ) {
        guard let parentToolId = record["parentToolUseID"] as? String,
              let data = record["data"] as? [String: Any] else { return }

        let dataType = data["type"] as? String

        // bash_progress / mcp_progress: restart permission timer
        if dataType == "bash_progress" || dataType == "mcp_progress" {
            if agent.activeToolIds.contains(parentToolId) {
                permissionTimerStarter(agentId)
            }
            return
        }

        // Verify parent is an active Task tool
        guard agent.activeToolNames[parentToolId] == "Task" else { return }

        guard let msg = data["message"] as? [String: Any],
              let msgType = msg["type"] as? String,
              let innerMsg = msg["message"] as? [String: Any],
              let content = innerMsg["content"] as? [[String: Any]] else { return }

        if msgType == "assistant" {
            var hasNonExemptSubTool = false

            for block in content {
                guard (block["type"] as? String) == "tool_use",
                      let blockId = block["id"] as? String else { continue }

                let toolName = (block["name"] as? String) ?? ""
                let input = (block["input"] as? [String: Any]) ?? [:]
                let status = formatToolStatus(toolName: toolName, input: input)

                // Track sub-tool IDs
                var subTools = agent.activeSubagentToolIds[parentToolId] ?? Set()
                subTools.insert(blockId)
                agent.activeSubagentToolIds[parentToolId] = subTools

                // Track sub-tool names
                var subNames = agent.activeSubagentToolNames[parentToolId] ?? [:]
                subNames[blockId] = toolName
                agent.activeSubagentToolNames[parentToolId] = subNames

                if !kPermissionExemptTools.contains(toolName) {
                    hasNonExemptSubTool = true
                }

                bridge?.postMessage(.subagentToolStart(
                    id: agentId, parentToolId: parentToolId,
                    toolId: blockId, status: status
                ))
            }

            if hasNonExemptSubTool {
                permissionTimerStarter(agentId)
            }
        } else if msgType == "user" {
            for block in content {
                guard (block["type"] as? String) == "tool_result",
                      let toolUseId = block["tool_use_id"] as? String else { continue }

                agent.activeSubagentToolIds[parentToolId]?.remove(toolUseId)
                agent.activeSubagentToolNames[parentToolId]?.removeValue(forKey: toolUseId)

                let capturedToolId = toolUseId
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    bridge?.postMessage(.subagentToolDone(
                        id: agentId, parentToolId: parentToolId, toolId: capturedToolId
                    ))
                }
            }

            // Check if still has non-exempt sub-agent tools
            var stillHasNonExempt = false
            for (_, subNames) in agent.activeSubagentToolNames {
                for (_, toolName) in subNames {
                    if !kPermissionExemptTools.contains(toolName) {
                        stillHasNonExempt = true
                        break
                    }
                }
                if stillHasNonExempt { break }
            }
            if stillHasNonExempt {
                permissionTimerStarter(agentId)
            }
        }
    }

    private static func clearAgentActivity(agent: AgentState, agentId: Int, bridge: WebViewBridge?) {
        agent.activeToolIds.removeAll()
        agent.activeToolStatuses.removeAll()
        agent.activeToolNames.removeAll()
        agent.activeSubagentToolIds.removeAll()
        agent.activeSubagentToolNames.removeAll()
        agent.isWaiting = false
        agent.permissionSent = false
        bridge?.postMessage(.agentToolsClear(id: agentId))
        bridge?.postMessage(.agentStatus(id: agentId, status: "active"))
    }
}
