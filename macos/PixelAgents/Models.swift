import Foundation

// MARK: - Agent State

/// Represents a running Claude agent bound to a terminal process
final class AgentState {
    let id: Int
    let process: Process
    let terminalName: String
    var projectDir: String
    var jsonlFile: String
    var fileOffset: UInt64 = 0
    var lineBuffer: String = ""
    var activeToolIds: Set<String> = []
    var activeToolStatuses: [String: String] = [:]
    var activeToolNames: [String: String] = [:]
    var activeSubagentToolIds: [String: Set<String>] = [:]  // parentToolId -> sub-tool IDs
    var activeSubagentToolNames: [String: [String: String]] = [:]  // parentToolId -> (subToolId -> toolName)
    var isWaiting: Bool = false
    var permissionSent: Bool = false
    var hadToolsInTurn: Bool = false
    var folderName: String?

    init(id: Int, process: Process, terminalName: String, projectDir: String, jsonlFile: String, folderName: String? = nil) {
        self.id = id
        self.process = process
        self.terminalName = terminalName
        self.projectDir = projectDir
        self.jsonlFile = jsonlFile
        self.folderName = folderName
    }
}

// MARK: - Persisted Agent

/// Minimal agent info for persistence across app restarts
struct PersistedAgent: Codable {
    let id: Int
    let terminalName: String
    let jsonlFile: String
    let projectDir: String
    let folderName: String?
}

// MARK: - Furniture Asset

struct FurnitureAsset: Codable {
    let id: String
    let name: String
    let label: String
    let category: String
    let file: String
    let width: Int
    let height: Int
    let footprintW: Int
    let footprintH: Int
    let isDesk: Bool
    let canPlaceOnWalls: Bool
    var partOfGroup: Bool?
    var groupId: String?
    var canPlaceOnSurfaces: Bool?
    var backgroundTiles: Int?
    var orientation: String?
    var state: String?
}

struct FurnitureCatalogFile: Codable {
    let assets: [FurnitureAsset]
}

// MARK: - Sprite Data

/// 2D array of hex color strings (empty string = transparent)
typealias SpriteData = [[String]]

// MARK: - Character Direction Sprites

struct CharacterDirectionSprites {
    var down: [SpriteData] = []
    var up: [SpriteData] = []
    var right: [SpriteData] = []
}

// MARK: - Loaded Assets

struct LoadedAssets {
    let catalog: [FurnitureAsset]
    let sprites: [String: SpriteData]
}

struct LoadedFloorTiles {
    let sprites: [SpriteData]
}

struct LoadedWallTiles {
    let sprites: [SpriteData]
}

struct LoadedCharacterSprites {
    let characters: [CharacterDirectionSprites]
}

// MARK: - WebView Messages (Swift -> JS)

/// Messages sent from Swift backend to WebView
enum WebViewMessage {
    case agentCreated(id: Int, folderName: String?)
    case agentClosed(id: Int)
    case agentSelected(id: Int)
    case agentToolStart(id: Int, toolId: String, status: String)
    case agentToolDone(id: Int, toolId: String)
    case agentToolsClear(id: Int)
    case agentStatus(id: Int, status: String)
    case agentToolPermission(id: Int)
    case agentToolPermissionClear(id: Int)
    case subagentToolStart(id: Int, parentToolId: String, toolId: String, status: String)
    case subagentToolDone(id: Int, parentToolId: String, toolId: String)
    case subagentClear(id: Int, parentToolId: String)
    case subagentToolPermission(id: Int, parentToolId: String)
    case existingAgents(agents: [Int], agentMeta: [String: Any], folderNames: [Int: String])
    case layoutLoaded(layout: [String: Any]?)
    case settingsLoaded(soundEnabled: Bool)
    case characterSpritesLoaded(characters: [[[String: [SpriteData]]]])
    case floorTilesLoaded(sprites: [SpriteData])
    case wallTilesLoaded(sprites: [SpriteData])
    case furnitureAssetsLoaded(catalog: [FurnitureAsset], sprites: [String: SpriteData])
    case workspaceFolders(folders: [[String: String]])

    func toJSON() -> String {
        var dict: [String: Any] = [:]
        switch self {
        case .agentCreated(let id, let folderName):
            dict["type"] = "agentCreated"
            dict["id"] = id
            if let fn = folderName { dict["folderName"] = fn }
        case .agentClosed(let id):
            dict["type"] = "agentClosed"
            dict["id"] = id
        case .agentSelected(let id):
            dict["type"] = "agentSelected"
            dict["id"] = id
        case .agentToolStart(let id, let toolId, let status):
            dict["type"] = "agentToolStart"
            dict["id"] = id
            dict["toolId"] = toolId
            dict["status"] = status
        case .agentToolDone(let id, let toolId):
            dict["type"] = "agentToolDone"
            dict["id"] = id
            dict["toolId"] = toolId
        case .agentToolsClear(let id):
            dict["type"] = "agentToolsClear"
            dict["id"] = id
        case .agentStatus(let id, let status):
            dict["type"] = "agentStatus"
            dict["id"] = id
            dict["status"] = status
        case .agentToolPermission(let id):
            dict["type"] = "agentToolPermission"
            dict["id"] = id
        case .agentToolPermissionClear(let id):
            dict["type"] = "agentToolPermissionClear"
            dict["id"] = id
        case .subagentToolStart(let id, let parentToolId, let toolId, let status):
            dict["type"] = "subagentToolStart"
            dict["id"] = id
            dict["parentToolId"] = parentToolId
            dict["toolId"] = toolId
            dict["status"] = status
        case .subagentToolDone(let id, let parentToolId, let toolId):
            dict["type"] = "subagentToolDone"
            dict["id"] = id
            dict["parentToolId"] = parentToolId
            dict["toolId"] = toolId
        case .subagentClear(let id, let parentToolId):
            dict["type"] = "subagentClear"
            dict["id"] = id
            dict["parentToolId"] = parentToolId
        case .subagentToolPermission(let id, let parentToolId):
            dict["type"] = "subagentToolPermission"
            dict["id"] = id
            dict["parentToolId"] = parentToolId
        case .existingAgents(let agents, let agentMeta, let folderNames):
            dict["type"] = "existingAgents"
            dict["agents"] = agents
            dict["agentMeta"] = agentMeta
            dict["folderNames"] = folderNames
        case .layoutLoaded(let layout):
            dict["type"] = "layoutLoaded"
            dict["layout"] = layout as Any
        case .settingsLoaded(let soundEnabled):
            dict["type"] = "settingsLoaded"
            dict["soundEnabled"] = soundEnabled
        case .characterSpritesLoaded(let characters):
            dict["type"] = "characterSpritesLoaded"
            dict["characters"] = characters
        case .floorTilesLoaded(let sprites):
            dict["type"] = "floorTilesLoaded"
            dict["sprites"] = sprites
        case .wallTilesLoaded(let sprites):
            dict["type"] = "wallTilesLoaded"
            dict["sprites"] = sprites
        case .furnitureAssetsLoaded(let catalog, let sprites):
            dict["type"] = "furnitureAssetsLoaded"
            // Encode catalog as array of dicts
            let encoder = JSONEncoder()
            if let data = try? encoder.encode(catalog),
               let arr = try? JSONSerialization.jsonObject(with: data) {
                dict["catalog"] = arr
            }
            dict["sprites"] = sprites
        case .workspaceFolders(let folders):
            dict["type"] = "workspaceFolders"
            dict["folders"] = folders
        }

        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }
}
