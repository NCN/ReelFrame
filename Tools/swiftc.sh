#!/bin/bash
# Build with Command Line Tools or Xcode. Run from the project directory.
set -eu
mkdir -p .build/cache
include="$(dirname "$(xcrun --find swiftc)")/../include/swift"
flags=()
# Some upgraded CLT installations contain two definitions of SwiftBridging.
# Hide only the legacy module map for this compiler invocation.
if [[ -f "$include/bridging.modulemap" && -f "$include/module.modulemap" ]] &&
   grep -q "module SwiftBridging" "$include/module.modulemap"; then
    include="$(cd "$include" && pwd -P)"
    touch .build/empty.modulemap
    printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/.build/empty.modulemap"}]}\n' \
        "$include" "$PWD" > .build/clt-overlay.json
    flags+=(-vfsoverlay "$PWD/.build/clt-overlay.json" -Xcc -ivfsoverlay -Xcc "$PWD/.build/clt-overlay.json")
fi
exec xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos15.0" -module-cache-path "$PWD/.build/cache" \
    ${flags[@]+"${flags[@]}"} "$@"
