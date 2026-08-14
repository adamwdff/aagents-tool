#!/bin/bash

# Configuration
APP_NAME="AudioAgent"
APP_PATH="build/${APP_NAME}.app"
DMG_NAME="build/${APP_NAME}.dmg"
VOL_NAME="${APP_NAME} Installer"
TMP_DIR="build/dmg_tmp"

echo "🚀 Starting DMG creation for ${APP_NAME}..."

# 1. Check if App exists
if [ ! -d "$APP_PATH" ]; then
    echo "❌ Error: ${APP_PATH} not found. Run ./make-app.sh first."
    exit 1
fi

# 2. Cleanup previous
rm -f "$DMG_NAME"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

# 3. Copy App to source folder
echo "📁 Copying App to staging area..."
cp -R "$APP_PATH" "$TMP_DIR/"

# 4. Create symlink to Applications
echo "🔗 Creating Applications shortcut..."
ln -s /Applications "$TMP_DIR/Applications"

# 5. Create compressed read-only DMG directly from staging folder
echo "📦 Creating compressed read-only DMG..."
hdiutil create -volname "${VOL_NAME}" -srcfolder "$TMP_DIR" -ov -format UDZO -imagekey zlib-level=9 "$DMG_NAME"
rm -rf "$TMP_DIR"

echo "✅ DMG Created successfully!"
echo "📍 Location: ${DMG_NAME}"
echo "📊 Size: $(du -sh "$DMG_NAME" | cut -f1)"
