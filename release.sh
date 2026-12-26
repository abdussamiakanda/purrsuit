#!/bin/zsh
# Makes the two downloads, for Mac and Windows, in the dist folder. Runs on a Mac.
# Needs the Command Line Tools (xcode-select --install) and Zig (brew install zig).
set -euo pipefail
cd "${0:A:h}"
mkdir -p dist
mac/build.sh universal
ditto -c -k --keepParent mac/build/Purrsuit.app dist/Purrsuit-mac.zip
windows/build-on-mac.sh
cp windows/build/Purrsuit.exe dist/
ls -lh dist
