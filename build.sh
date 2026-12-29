#!/bin/zsh
# KENT=1 ./build.sh собирает версию для кента: пляма ещё и крутит косяк.
# Собирает Monobrow.app рядом со скриптом. ./build.sh debug добавляет хуки для проверки.
set -e
cd "${0:A:h}"
APP=${APP:-Monobrow.app}
rm -rf "$APP" && mkdir -p "$APP"/Contents/{MacOS,Resources}
[[ -f Monobrow.icns ]] && cp Monobrow.icns "$APP"/Contents/Resources/
flags=(-O); [[ $1 == debug ]] && flags=(-Onone -D DEBUG)
[[ -n $KENT ]] && flags+=(-D KENT)
swiftc $flags -swift-version 5 -target arm64-apple-macos15.0 Sources/*.swift -o "$APP"/Contents/MacOS/Monobrow
cat > "$APP"/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.monobrow</string>
<key>CFBundleName</key><string>Monobrow</string>
<key>CFBundleExecutable</key><string>Monobrow</string>
<key>CFBundleIconFile</key><string>Monobrow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Чтобы показывать и переключать треки прямо из чёлки. В браузере бровь смотрит только адреса и названия вкладок, чтобы отличить музыку от роликов.</string>
<key>NSAudioCaptureUsageDescription</key><string>Чтобы точки в чёлке прыгали в такт музыке. Звук не записывается и никуда не отправляется.</string>
</dict></plist>
P
# Подпись сертификатом с этого мака, чтобы разрешения не слетали после каждой пересборки. Нет сертификата: временная подпись.
id=$(security find-identity -v -p codesigning | awk '/^ *1\)/{print $2}')
codesign --force --sign "${SIGN:-${id:--}}" "$APP"
echo "Готово: $APP"
