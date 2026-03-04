import Foundation

// MARK: - Timing (ms)
let kJSONLPollIntervalSec: TimeInterval = 1.0
let kFileWatcherPollIntervalSec: TimeInterval = 1.0
let kProjectScanIntervalSec: TimeInterval = 1.0
let kToolDoneDelaySec: TimeInterval = 0.3
let kPermissionTimerDelaySec: TimeInterval = 7.0
let kTextIdleDelaySec: TimeInterval = 5.0

// MARK: - Display Truncation
let kBashCommandDisplayMaxLength = 30
let kTaskDescriptionDisplayMaxLength = 40

// MARK: - PNG / Asset Parsing
let kPNGAlphaThreshold: UInt8 = 128
let kWallPieceWidth = 16
let kWallPieceHeight = 32
let kWallGridCols = 4
let kWallBitmaskCount = 16
let kFloorPatternCount = 7
let kFloorTileSize = 16
let kCharacterDirections = ["down", "up", "right"]
let kCharFrameW = 16
let kCharFrameH = 32
let kCharFramesPerRow = 7
let kCharCount = 6

// MARK: - User-Level Layout Persistence
let kLayoutFileDir = ".pixel-agents"
let kLayoutFileName = "layout.json"
let kLayoutFilePollIntervalSec: TimeInterval = 2.0

// MARK: - Settings Keys
let kSoundEnabledKey = "pixel-agents.soundEnabled"
let kPersistedAgentsKey = "pixel-agents.agents"
let kAgentSeatsKey = "pixel-agents.agentSeats"

// MARK: - Terminal
let kTerminalNamePrefix = "Claude Code"

// MARK: - Permission-exempt tools
let kPermissionExemptTools: Set<String> = ["Task", "AskUserQuestion"]
