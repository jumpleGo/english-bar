#!/bin/bash
# Запуск тестов: с полным Xcode — обычный swift test, без него — Swift Testing из Command Line Tools
if [[ "$(xcode-select -p)" == *Xcode.app* ]]; then
  exec swift test "$@"
fi
D=/Library/Developer/CommandLineTools/Library/Developer
exec swift test -Xswiftc -F$D/Frameworks -Xlinker -F$D/Frameworks -Xlinker -rpath -Xlinker $D/Frameworks -Xlinker -rpath -Xlinker $D/usr/lib "$@"
