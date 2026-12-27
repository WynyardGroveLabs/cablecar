#!/bin/zsh
# Builds build/Cablecar.app and build/Cablecar.zip.
set -e
cd "${0:A:h}"
VERSION=1.0.0
APP=build/Cablecar.app
rm -rf build
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -target $arch-apple-macosx14.0 main.swift -o build/$arch &
done
wait
lipo -create build/arm64 build/x86_64 -output $APP/Contents/MacOS/Cablecar
rm build/arm64 build/x86_64
cp cablecar $APP/Contents/Resources/cablecar
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.wynyardgrovelabs.cablecar</string>
<key>CFBundleName</key><string>Cablecar</string>
<key>CFBundleExecutable</key><string>Cablecar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - $APP
ditto -c -k --keepParent $APP build/Cablecar.zip
echo "Built $PWD/$APP"
