#!/bin/bash
# 다마고치 리모컨 아이콘 만들기: tools/make_remote.sh ~/Applications/모찌.app [놓을 폴더, 기본 ~/Desktop]
# 더블클릭하면 다마고치 앱을 켜고(꺼져 있으면) 리모컨 창을 연다.
set -euo pipefail
PET="${1:?사용법: tools/make_remote.sh <다마고치.app> [폴더]}"
ID=$(defaults read "$(cd "$PET" && pwd)/Contents/Info" CFBundleIdentifier)
APP="${2:-$HOME/Desktop}/$(basename "$PET" .app) 리모컨.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$PET/Contents/Resources/AppIcon.icns" "$APP/Contents/Resources/"
printf '#!/bin/bash\nexec /usr/bin/open -b %s desktoppet://remote\n' "$ID" > "$APP/Contents/MacOS/remote"
chmod +x "$APP/Contents/MacOS/remote"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID.remote</string>
  <key>CFBundleExecutable</key><string>remote</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
  <key>LSArchitecturePriority</key><array><string>arm64</string><string>x86_64</string></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null
echo "완성: $APP"
