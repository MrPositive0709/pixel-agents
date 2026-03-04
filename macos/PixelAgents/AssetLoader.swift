import Foundation
import AppKit

/// Loads PNG assets from disk and converts to SpriteData format
/// (replaces Node.js assetLoader.ts using pngjs)
final class AssetLoader {

    // MARK: - Furniture Assets

    func loadFurnitureAssets(assetsRoot: String) -> LoadedAssets? {
        let catalogPath = "\(assetsRoot)/assets/furniture/furniture-catalog.json"

        guard FileManager.default.fileExists(atPath: catalogPath) else {
            print("[AssetLoader] No furniture catalog found at: \(catalogPath)")
            return nil
        }

        guard let data = FileManager.default.contents(atPath: catalogPath),
              let catalogFile = try? JSONDecoder().decode(FurnitureCatalogFile.self, from: data) else {
            print("[AssetLoader] Failed to parse furniture catalog")
            return nil
        }

        var sprites: [String: SpriteData] = [:]

        for asset in catalogFile.assets {
            var filePath = asset.file
            if !filePath.hasPrefix("assets/") {
                filePath = "assets/\(filePath)"
            }
            let assetPath = "\(assetsRoot)/\(filePath)"

            guard let spriteData = loadPNGAsSpriteData(
                path: assetPath,
                width: asset.width,
                height: asset.height
            ) else { continue }

            sprites[asset.id] = spriteData
        }

        print("[AssetLoader] Loaded \(sprites.count) / \(catalogFile.assets.count) furniture assets")
        return LoadedAssets(catalog: catalogFile.assets, sprites: sprites)
    }

    // MARK: - Floor Tiles

    func loadFloorTiles(assetsRoot: String) -> LoadedFloorTiles? {
        let floorPath = "\(assetsRoot)/assets/floors.png"
        guard let image = NSImage(contentsOfFile: floorPath),
              let bitmap = bitmapRep(from: image) else {
            print("[AssetLoader] No floors.png found at: \(floorPath)")
            return nil
        }

        var sprites: [SpriteData] = []
        for t in 0..<kFloorPatternCount {
            var sprite: SpriteData = []
            for y in 0..<kFloorTileSize {
                var row: [String] = []
                for x in 0..<kFloorTileSize {
                    let px = t * kFloorTileSize + x
                    let color = bitmap.colorAt(x: px, y: y)
                    row.append(colorToHex(color))
                }
                sprite.append(row)
            }
            sprites.append(sprite)
        }

        print("[AssetLoader] Loaded \(sprites.count) floor tile patterns")
        return LoadedFloorTiles(sprites: sprites)
    }

    // MARK: - Wall Tiles

    func loadWallTiles(assetsRoot: String) -> LoadedWallTiles? {
        let wallPath = "\(assetsRoot)/assets/walls.png"
        guard let image = NSImage(contentsOfFile: wallPath),
              let bitmap = bitmapRep(from: image) else {
            print("[AssetLoader] No walls.png found at: \(wallPath)")
            return nil
        }

        var sprites: [SpriteData] = []
        for mask in 0..<kWallBitmaskCount {
            let ox = (mask % kWallGridCols) * kWallPieceWidth
            let oy = (mask / kWallGridCols) * kWallPieceHeight
            var sprite: SpriteData = []
            for r in 0..<kWallPieceHeight {
                var row: [String] = []
                for c in 0..<kWallPieceWidth {
                    let color = bitmap.colorAt(x: ox + c, y: oy + r)
                    row.append(colorToHex(color))
                }
                sprite.append(row)
            }
            sprites.append(sprite)
        }

        print("[AssetLoader] Loaded \(sprites.count) wall tile pieces")
        return LoadedWallTiles(sprites: sprites)
    }

    // MARK: - Character Sprites

    func loadCharacterSprites(assetsRoot: String) -> LoadedCharacterSprites? {
        let charDir = "\(assetsRoot)/assets/characters"
        var characters: [CharacterDirectionSprites] = []

        for ci in 0..<kCharCount {
            let filePath = "\(charDir)/char_\(ci).png"
            guard let image = NSImage(contentsOfFile: filePath),
                  let bitmap = bitmapRep(from: image) else {
                print("[AssetLoader] No character sprite found at: \(filePath)")
                return nil
            }

            var charData = CharacterDirectionSprites()

            for (dirIdx, dir) in kCharacterDirections.enumerated() {
                let rowOffsetY = dirIdx * kCharFrameH
                var frames: [SpriteData] = []

                for f in 0..<kCharFramesPerRow {
                    var sprite: SpriteData = []
                    let frameOffsetX = f * kCharFrameW
                    for y in 0..<kCharFrameH {
                        var row: [String] = []
                        for x in 0..<kCharFrameW {
                            let color = bitmap.colorAt(x: frameOffsetX + x, y: rowOffsetY + y)
                            row.append(colorToHex(color))
                        }
                        sprite.append(row)
                    }
                    frames.append(sprite)
                }

                switch dir {
                case "down": charData.down = frames
                case "up": charData.up = frames
                case "right": charData.right = frames
                default: break
                }
            }
            characters.append(charData)
        }

        print("[AssetLoader] Loaded \(characters.count) character sprites")
        return LoadedCharacterSprites(characters: characters)
    }

    // MARK: - Default Layout

    func loadDefaultLayout(assetsRoot: String) -> [String: Any]? {
        let layoutPath = "\(assetsRoot)/assets/default-layout.json"
        guard FileManager.default.fileExists(atPath: layoutPath),
              let data = FileManager.default.contents(atPath: layoutPath),
              let layout = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            print("[AssetLoader] No default-layout.json found at: \(layoutPath)")
            return nil
        }
        let cols = layout["cols"] ?? "?"
        let rows = layout["rows"] ?? "?"
        print("[AssetLoader] Loaded default layout (\(cols)x\(rows))")
        return layout
    }

    // MARK: - PNG Helpers

    private func loadPNGAsSpriteData(path: String, width: Int, height: Int) -> SpriteData? {
        guard let image = NSImage(contentsOfFile: path),
              let bitmap = bitmapRep(from: image) else {
            print("[AssetLoader] Failed to load PNG: \(path)")
            return nil
        }

        var sprite: SpriteData = []
        for y in 0..<height {
            var row: [String] = []
            for x in 0..<width {
                let color = bitmap.colorAt(x: x, y: y)
                row.append(colorToHex(color))
            }
            sprite.append(row)
        }
        return sprite
    }

    private func bitmapRep(from image: NSImage) -> NSBitmapImageRep? {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        return bitmap
    }

    private func colorToHex(_ color: NSColor?) -> String {
        guard let color = color else { return "" }

        // Convert to sRGB color space
        guard let rgbColor = color.usingColorSpace(.sRGB) else { return "" }

        let alpha = rgbColor.alphaComponent
        if alpha < Double(kPNGAlphaThreshold) / 255.0 {
            return ""
        }

        let r = Int(round(rgbColor.redComponent * 255))
        let g = Int(round(rgbColor.greenComponent * 255))
        let b = Int(round(rgbColor.blueComponent * 255))

        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
