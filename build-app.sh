#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ "$#" -eq 0 ]; then
    cargo build --release --locked
    set -- target/release/webtorrent-rs
fi
app=Haven.app/Contents
mkdir -p "$app/MacOS" "$app/Resources" target
cp "$1" "$app/MacOS/webtorrent-rs"
swiftc -module-cache-path target/swift-cache -parse-as-library -O src/Haven.swift src/Catalog.swift -o "$app/MacOS/Haven"
cp assets/Haven-v2.icns "$app/Resources/Haven-v2.icns"
cp assets/haven-logo-v2.png "$app/Resources/HavenMark-v2.png"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Haven</string>
<key>CFBundleIdentifier</key><string>local.webtorrent.haven</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>Haven</string>
<key>CFBundleIconFile</key><string>Haven-v2.icns</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>BitTorrent</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSItemContentTypes</key><array><string>org.bittorrent.torrent</string></array>
</dict></array>
<key>UTImportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>org.bittorrent.torrent</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
<key>UTTypeTagSpecification</key><dict>
<key>public.filename-extension</key><array><string>torrent</string></array>
<key>public.mime-type</key><string>application/x-bittorrent</string>
</dict></dict></array>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>Magnet-link</string>
<key>CFBundleURLSchemes</key><array><string>magnet</string></array>
</dict></array>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
</dict></plist>
PLIST
printf 'APPL????' > "$app/PkgInfo"
codesign --force --sign - "$app/MacOS/webtorrent-rs"
codesign --force --sign - Haven.app
codesign --verify --deep --strict Haven.app
if [ "${GITHUB_ACTIONS:-}" != "true" ]; then
    open Haven.app
fi
