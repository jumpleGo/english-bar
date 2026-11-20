#!/bin/bash
# Запуск тестов без Xcode: подключаем Swift Testing из Command Line Tools
D=/Library/Developer/CommandLineTools/Library/Developer
exec swift test -Xswiftc -F$D/Frameworks -Xlinker -F$D/Frameworks -Xlinker -rpath -Xlinker $D/Frameworks -Xlinker -rpath -Xlinker $D/usr/lib "$@"
