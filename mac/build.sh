#!/bin/zsh
# Builds mac/build/Purrsuit.app. Needs only the Command Line Tools: xcode-select --install
#   ./build.sh             for this Mac
#   ./build.sh universal   for Apple silicon and Intel
set -euo pipefail
cd "${0:A:h}"

app=build/Purrsuit.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Sounds"
cp ../Sounds/*.wav ../Sounds/CREDITS.md "$app/Contents/Resources/Sounds/"
cp Purrsuit.icns "$app/Contents/Resources/"

archs=($(uname -m))
[[ "${1:-}" == universal ]] && archs=(arm64 x86_64)
parts=()
for arch in $archs; do
  swiftc -O -target "$arch-apple-macosx14.0" Sources/*.swift -o "build/Purrsuit-$arch"
  parts+="build/Purrsuit-$arch"
done
lipo -create $parts -output "$app/Contents/MacOS/Purrsuit"
rm $parts

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Purrsuit</string>
  <key>CFBundleIdentifier</key><string>io.github.abdussamiakanda.purrsuit</string>
  <key>CFBundleExecutable</key><string>Purrsuit</string>
  <key>CFBundleIconFile</key><string>Purrsuit</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# An ad-hoc signature: enough to run, but not notarised by Apple.
codesign --force --sign - "$app"
echo "Built mac/$app"
