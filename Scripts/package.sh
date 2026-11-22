#!/bin/bash
# Сборка EnglishBar.app без Xcode
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
BIN=.build/release
APP=EnglishBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/EnglishBar" "$APP/Contents/MacOS/"
cp Icon.icns "$APP/Contents/Resources/AppIcon.icns"
cp ios/Shared/Fonts/*.ttf "$APP/Contents/Resources/"
cp -R "$BIN/EnglishBar_EnglishBarCore.bundle" "$APP/Contents/Resources/"
cp Sources/EnglishBar/Resources/kokoro_tts.py Sources/EnglishBar/Resources/chrome_cookies.py "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.emil.englishbar</string>
  <key>CFBundleName</key><string>EnglishBar</string>
  <key>CFBundleExecutable</key><string>EnglishBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSLocalNetworkUsageDescription</key><string>Чтобы синхронизировать слова и прогресс с iPhone по Wi‑Fi.</string>
  <key>NSBonjourServices</key><array><string>_englishbar._tcp</string></array>
  <key>NSMicrophoneUsageDescription</key><string>Чтобы проверять ответы голосом в тестах.</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
echo "Готово: $(pwd)/$APP"
./Scripts/clean-copies.sh
