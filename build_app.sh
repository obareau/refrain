#!/bin/bash
# Refrain — construit Refrain.app avec les seuls Command Line Tools.
#   bash build_app.sh            → build/Refrain.app
#   bash build_app.sh --install  → copie aussi dans ~/Applications
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$HERE/build"; APP="$BUILD/Refrain.app"; VERSION="1.6.0"

echo "▸ compilation (arm64 + x86_64)"
# Deux compilations puis lipo : une seule passe universelle demanderait Xcode.
# Les Command Line Tools ne livrent les bibliothèques de compatibilité Swift
# qu'en arm64 ; la part Intel s'en passe (Refrain n'utilise pas async/await).
ARM=(-c release --package-path "$HERE" --arch arm64 --scratch-path "$HERE/.build/arm64")
X86=(-c release --package-path "$HERE" --arch x86_64 --scratch-path "$HERE/.build/x86_64" -Xswiftc -runtime-compatibility-version -Xswiftc none)
swift build "${ARM[@]}"
swift build "${X86[@]}"
ARMBIN="$(swift build "${ARM[@]}" --show-bin-path)/Refrain"
X86BIN="$(swift build "${X86[@]}" --show-bin-path)/Refrain"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$ARMBIN" "$X86BIN" -output "$APP/Contents/MacOS/Refrain"

echo "▸ icône"
ICONSET="$BUILD/AppIcon.iconset"; rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swiftc -O "$HERE/scripts/make_icon.swift" -o "$BUILD/make_icon"
"$BUILD/make_icon" "$BUILD/icon.png"
for s in 16 32 128 256 512; do
    sips -z $s $s "$BUILD/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$BUILD/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cp "$HERE/Sources/CLame/COPYING" "$APP/Contents/Resources/LAME-COPYING.txt"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Refrain</string>
    <key>CFBundleExecutable</key><string>Refrain</string>
    <key>CFBundleIdentifier</key><string>com.robotariis.refrain</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>NSHumanReadableCopyright</key><string>Encodage MP3 : LAME 3.100 (LGPL), lame.sourceforge.io</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>fr</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDownloadsFolderUsageDescription</key><string>Refrain lit et renomme les morceaux rangés dans Téléchargements.</string>
    <key>UTExportedTypeDeclarations</key><array><dict>
        <key>UTTypeIdentifier</key><string>com.robotariis.refrain.track</string>
        <key>UTTypeDescription</key><string>Morceau Refrain</string>
        <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$HOME/Applications"; rm -rf "$HOME/Applications/Refrain.app"
    cp -R "$APP" "$HOME/Applications/"; echo "✓ installé : ~/Applications/Refrain.app"
fi
echo "✓ $APP"
