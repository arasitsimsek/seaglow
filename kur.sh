#!/bin/bash
# Builds, tests, creates and opens Dynamic Island.app. All output also goes to kurulum.log.
set -eo pipefail
cd "$(dirname "$0")"
exec > >(tee kurulum.log) 2>&1
sw_vers -productVersion

# Xcode is not needed: use the Command Line Tools when they are installed.
[ -d /Library/Developer/CommandLineTools ] && export DEVELOPER_DIR=/Library/Developer/CommandLineTools

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's Command Line Tools are missing. Install them from the window that opens, then run this script again."
  xcode-select --install
  exit 1
fi

APP="Dynamic Island.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/tr.lproj" testler

KEYS=(NSAppleEventsUsageDescription NSCalendarsFullAccessUsageDescription NSBluetoothAlwaysUsageDescription NSLocationWhenInUseUsageDescription NSLocationUsageDescription NSCameraUsageDescription)
EN=("To control Spotify and Apple Music and to switch dark mode." "To show your next meeting in the notch." "To read the battery level of headphones, keyboards and mice." "To show the weather for the city you are in." "To show the weather for the city you are in." "To show you in the Mirror tool.")
TR=("Spotify ve Apple Music'i kontrol etmek, karanlık modu değiştirmek için." "Sıradaki toplantını çentikte göstermek için." "Kulaklık, klavye ve fare gibi cihazların pilini okumak için." "Hava durumunu bulunduğun şehre göre göstermek için." "Hava durumunu bulunduğun şehre göre göstermek için." "Ayna aracında kendini görmen için.")
for l in "en:Dynamic Island" "tr:Dinamik Ada"; do
  printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n' "${l#*:}" "${l#*:}" > "$APP/Contents/Resources/${l%%:*}.lproj/InfoPlist.strings"
done
USAGE=""
for i in "${!KEYS[@]}"; do
  echo "\"${KEYS[$i]}\" = \"${EN[$i]}\";" >> "$APP/Contents/Resources/en.lproj/InfoPlist.strings"
  echo "\"${KEYS[$i]}\" = \"${TR[$i]}\";" >> "$APP/Contents/Resources/tr.lproj/InfoPlist.strings"
  USAGE+="  <key>${KEYS[$i]}</key><string>${EN[$i]}</string>"$'\n'
done

# The identifier keeps the old working name (centik, "notch"), so that settings and notes survive the rename.
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>DynamicIsland</string>
  <key>CFBundleIdentifier</key><string>local.centik.app</string>
  <key>CFBundleName</key><string>Dynamic Island</string>
  <key>CFBundleDisplayName</key><string>Dynamic Island</string>
  <key>LSHasLocalizedDisplayName</key><true/>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.3</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>tr</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
$USAGE</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist" "$APP"/Contents/Resources/*.lproj/InfoPlist.strings

echo "Building..."
swiftc *.swift -parse-as-library -swift-version 5 -O \
  -target arm64-apple-macos14.0 -o "$APP/Contents/MacOS/DynamicIsland"
codesign --force --sign - "$APP"

echo "Testing..."
"$APP/Contents/MacOS/DynamicIsland" --test "$PWD/testler" || echo "Some tests failed, see above."

pkill -x DynamicIsland 2>/dev/null || true
open "$APP"
echo "Ready. Move the pointer to the notch."
