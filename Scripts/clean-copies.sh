#!/bin/bash
# Удаляет промежуточные сборки EnglishBar/Polyglot, чтобы в Launchpad и Spotlight
# оставалась одна актуальная копия — EnglishBar.app в корне проекта.
set -u
cd "$(dirname "$0")/.."
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for d in ios/build ios/build-sim polyglot/ios/build polyglot/ios/build-sim \
         ~/Library/Developer/Xcode/DerivedData/EnglishBar* \
         ~/Library/Developer/Xcode/DerivedData/Polyglot*; do
  [ -e "$d" ] || continue
  find "$d" -name "*.app" -maxdepth 6 -exec "$LSREG" -u {} \; 2>/dev/null
  rm -rf "$d"
done
"$LSREG" -gc 2>/dev/null
"$LSREG" -f EnglishBar.app 2>/dev/null
echo "Осталась одна копия: $(pwd)/EnglishBar.app"
