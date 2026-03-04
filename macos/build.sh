#!/bin/bash
# Build script for Pixel Agents macOS app
# Requirements: Xcode 15+, Node.js 18+, XcodeGen (brew install xcodegen)

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

echo "=== Pixel Agents macOS Build ==="

# Step 1: Build the webview UI
echo ""
echo "--- Step 1: Building webview UI ---"
cd "$PROJECT_ROOT/webview-ui"
if [ ! -d "node_modules" ]; then
    echo "Installing webview dependencies..."
    npm install
fi
echo "Building webview..."
npm run build
echo "Webview built to $PROJECT_ROOT/dist/webview/"

# Step 2: Copy assets to dist (same as the VS Code extension build)
echo ""
echo "--- Step 2: Copying assets ---"
if [ -d "$PROJECT_ROOT/webview-ui/public/assets" ]; then
    mkdir -p "$PROJECT_ROOT/dist/assets"
    cp -R "$PROJECT_ROOT/webview-ui/public/assets/"* "$PROJECT_ROOT/dist/assets/"
    echo "Assets copied to $PROJECT_ROOT/dist/assets/"
fi

# Step 3: Generate Xcode project (if XcodeGen is installed)
echo ""
echo "--- Step 3: Generating Xcode project ---"
cd "$SCRIPT_DIR"
if command -v xcodegen &> /dev/null; then
    xcodegen generate
    echo "Xcode project generated at $SCRIPT_DIR/PixelAgents.xcodeproj"
else
    echo "XcodeGen not found. Install with: brew install xcodegen"
    echo "Then run: cd macos && xcodegen generate"
    echo ""
    echo "Alternatively, create an Xcode project manually:"
    echo "  1. Open Xcode -> File -> New -> Project -> macOS -> App"
    echo "  2. Set product name to 'PixelAgents'"
    echo "  3. Add all Swift files from macos/PixelAgents/"
    echo "  4. Set deployment target to macOS 14.0"
fi

# Step 4: Build the app (optional - only if xcodebuild is available)
echo ""
echo "--- Step 4: Building app ---"
if [ -f "$SCRIPT_DIR/PixelAgents.xcodeproj/project.pbxproj" ]; then
    xcodebuild -project "$SCRIPT_DIR/PixelAgents.xcodeproj" \
        -scheme PixelAgents \
        -configuration Debug \
        build \
        2>&1 | tail -5
    echo "Build complete!"
else
    echo "Skipping xcodebuild (no Xcode project found)"
    echo "Generate it first with: cd macos && xcodegen generate"
fi

echo ""
echo "=== Done ==="
echo ""
echo "To develop:"
echo "  1. cd macos && xcodegen generate"
echo "  2. open PixelAgents.xcodeproj"
echo "  3. Build & Run (Cmd+R)"
echo ""
echo "For development with hot-reload:"
echo "  1. cd webview-ui && npm run dev  (starts Vite dev server on :5173)"
echo "  2. Build & Run the Xcode project (it will connect to dev server)"
