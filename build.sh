#!/bin/bash
set -eu
cd "$(dirname "$0")"
root="$(pwd)"
cache="${FILEDESK_BUILD_DIR:-$(mktemp -d)}"
mkdir -p "$cache/FileDesk.iconset"
if [ -z "${FILEDESK_BUILD_DIR:-}" ]; then trap 'rm -rf "$cache"' EXIT; fi
root="${FILEDESK_OUTPUT_DIR:-$root}"
target="$root/FileDesk.app/Contents"
mkdir -p "$target/MacOS" "$target/Resources"
compiler=(/usr/bin/swiftc -swift-version 5 -module-cache-path "$cache/MC" -target "$(uname -m)-apple-macosx14.0")
"${compiler[@]}" -parse-as-library Desktop.swift Station.swift Access.swift WeChat.swift Advisor.swift -o "$target/MacOS/FileDesk"
"${compiler[@]}" PDFText.swift -o "$target/Resources/pdftext"
"${compiler[@]}" Icon.swift -o "$cache/DrawIcon"
"$cache/DrawIcon" "$cache/FileDesk.iconset"
/usr/bin/python3 - "$cache/FileDesk.iconset" "$target/Resources/FileDesk.icns" <<'PY'
import sys,struct,pathlib
folder=pathlib.Path(sys.argv[1])
def record(tag, data):
    return tag.encode()+struct.pack('>I',len(data)+8)+data
a=b''
for code,x,retina in [('icp4',16,0),('icp5',32,0),('icp6',32,1),('ic07',128,0),('ic08',256,0),('ic09',512,0),('ic10',512,1)]:
    key=f"icon_{x}x{x}"+('@2x' if retina else '')+'.png'
    a+=record(code,(folder/key).read_bytes())
pathlib.Path(sys.argv[2]).write_bytes(record("icns",a))
PY
cp advisor.py "$target/Resources/advisor.py"
cp inbox.py "$target/Resources/inbox.py"
cp services.py "$target/Resources/services.py"
cp station.py "$target/Resources/station.py"
cp engine.py "$target/Resources/engine.py"
cp Info.plist "$target/Info.plist"
/usr/bin/plutil -lint "$target/Info.plist"
/usr/bin/codesign --force --sign - "$target/Resources/pdftext"
/usr/bin/codesign --force --sign - "$root/FileDesk.app"
/usr/bin/codesign --verify --deep --strict "$root/FileDesk.app"
echo "$root/FileDesk.app"
