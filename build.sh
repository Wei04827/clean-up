#!/bin/sh
# 編譯 Clean UP，輸出 "Clean UP.app" 在同一個資料夾
set -e
cd "$(dirname "$0")"

APP="Clean UP.app"
BIN="$APP/Contents/MacOS/CleanUP"
# 用固定的簽署憑證，系統權限就認得是同一個 App，重新編譯後不用再給一次完整磁碟權限
IDENTITY="CleanUP Local"
VERSION="$(date +%Y.%m.%d)"
BUILD="$(date +%Y%m%d%H%M)"

# 舊名稱的編譯產物，以及拆檔前的單一原始碼
rm -rf "DiskSweep.app" "$APP"
rm -f "App.swift"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 圖標：專案資料夾裡有 AppIcon.icns 就用它（repo 不附圖標）
if [ -f "AppIcon.icns" ]; then
  cp "AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
  echo "找不到圖標檔，這次先用系統預設圖標。把 .icns 放進專案資料夾並命名為 AppIcon.icns 即可。"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CleanUP</string>
<key>CFBundleIdentifier</key><string>local.cleanup.app</string>
<key>CFBundleName</key><string>Clean UP</string>
<key>CFBundleDisplayName</key><string>Clean UP</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>讀取登入項目清單</string>
</dict></plist>
EOF

swiftc -Osize -wmo -swift-version 5 -parse-as-library Sources/*.swift -o "$BIN" -Xlinker -dead_strip
strip "$BIN"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  codesign --force -s "$IDENTITY" "$APP"
  echo "已用「$IDENTITY」憑證簽署"
else
  codesign --force -s - "$APP"
  echo "沒有找到「$IDENTITY」憑證，改用臨時簽署。每次重新編譯後要重新給完整磁碟權限，做法見 README。"
fi
touch "$APP"

echo "完成，體積："
du -sh "$APP"

# 裝到「應用程式」，登入時啟動和權限設定才會穩定
pkill -x CleanUP 2>/dev/null || true
rm -rf "/Applications/$APP"
cp -R "$APP" "/Applications/$APP"
open "/Applications/$APP"
