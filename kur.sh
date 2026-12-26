#!/bin/bash
# Derler, test eder, Centik.app oluşturur ve açar. Tüm çıktı kurulum.log dosyasına da yazılır.
set -eo pipefail
cd "$(dirname "$0")"
exec > >(tee kurulum.log) 2>&1
sw_vers -productVersion

# Xcode gerekmiyor, komut satırı araçları varsa onları kullan.
[ -d /Library/Developer/CommandLineTools ] && export DEVELOPER_DIR=/Library/Developer/CommandLineTools

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple geliştirici araçları eksik. Açılan pencereden kur, sonra bu betiği tekrar çalıştır."
  xcode-select --install
  exit 1
fi

APP="Centik.app"
mkdir -p "$APP/Contents/MacOS"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Centik</string>
  <key>CFBundleIdentifier</key><string>local.centik.app</string>
  <key>CFBundleName</key><string>Centik</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.9</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Spotify ve Apple Music'i kontrol etmek için.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Sıradaki toplantını çentikte göstermek için.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Klavye ve fare gibi cihazların pilini okumak için.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Hava durumunu bulunduğun şehre göre göstermek için.</string>
  <key>NSLocationUsageDescription</key><string>Hava durumunu bulunduğun şehre göre göstermek için.</string>
  <key>NSCameraUsageDescription</key><string>Ayna sekmesinde kendini görmen için.</string>
</dict>
</plist>
EOF

echo "Derleniyor..."
swiftc Uygulama.swift Servisler.swift Sekmeler.swift Test.swift CanliTest.swift Sistem.swift Izleme.swift Araclar.swift Pil.swift Samsung.swift VeriSayaci.swift PilAyar.swift -parse-as-library -swift-version 5 -O \
  -target arm64-apple-macos14.0 -o "$APP/Contents/MacOS/Centik"
codesign --force --sign - "$APP"

mkdir -p testler
echo "Test ediliyor..."
"$APP/Contents/MacOS/Centik" --test "$PWD/testler" || echo "Bazı testler kaldı, ayrıntı yukarıda."

pkill -x Centik 2>/dev/null || true
open "$APP"
echo "Hazır. Fareyi çentiğin üstüne götür."
