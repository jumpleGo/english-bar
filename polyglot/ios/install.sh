#!/bin/bash
# Сборка и установка на iPhone (бесплатная подпись живёт 7 дней — запускать раз в неделю)
set -euo pipefail
cd "$(dirname "$0")"
xcodegen generate -q
DEVICE=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && (/connected/ || /available/) {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)
[ -z "$DEVICE" ] && { echo "iPhone не подключён"; exit 1; }
# Новый номер сборки при каждой установке — иначе iOS держит старый набор виджетов и настроек
BUILD=$(date +%Y%m%d%H%M)
xcodebuild -project Polyglot.xcodeproj -scheme Polyglot -destination "id=$DEVICE" -derivedDataPath build \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration CURRENT_PROJECT_VERSION=$BUILD build > build.log 2>&1 || { grep error: build.log | sort -u; exit 1; }
xcrun devicectl device install app --device "$DEVICE" build/Build/Products/Debug-iphoneos/Polyglot.app >/dev/null
xcrun devicectl device process launch --device "$DEVICE" dev.emil.polyglot.app >/dev/null 2>&1 || true
echo "«Полиглот» установлен на iPhone"
