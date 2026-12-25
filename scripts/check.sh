#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if find F102 Tests scripts F102.xcodeproj -iname 'API key.txt' | grep -q .; then echo "凭证不能放入构建目录"; exit 1; fi
stage=$1
dir="artifacts/$stage"
mkdir -p "$dir"
shift
if [ "$#" = 0 ]; then set -- clean build test; fi
if ! xcodebuild -project F102.xcodeproj -scheme F102 -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build" "$@" > "$dir/xcodebuild.log" 2>&1; then
  grep -E 'error:|failed|warning:' "$dir/xcodebuild.log" | head -60 || true
  tail -12 "$dir/xcodebuild.log"; exit 1
fi
grep -E ' warning:|SUCCEEDED|Executed .*test' "$dir/xcodebuild.log" | tail -15
if [[ "$stage" =~ ^[ABCD]$ ]]; then
  mkdir -p "$dir"
  app="$dir/F102.app"
  if [ -e "$app" ]; then mv "$app" "$dir/previous-$(date +%s).app"; fi
  ditto .build/Build/Products/Debug/F102.app "$app"
  if [ -d "$app/Contents/PlugIns/F102Tests.xctest" ]; then
    mv "$app/Contents/PlugIns/F102Tests.xctest" "$dir/Tests-$(date +%s).xctest"
    codesign --force --sign - "$app"
  fi
  codesign --verify --deep --strict "$app"
  sources=(F102 Tests scripts F102.xcodeproj F102-Codex-macOS-Full.zh-CN.md)
  if [ -f README.md ]; then sources+=(README.md); fi
  if [ -d artifacts/Samples/B ]; then sources+=(artifacts/Samples/B); fi
  if [ -e "$dir/source.zip" ]; then mv "$dir/source.zip" "$dir/previous-source-$(date +%s).zip"; fi
  python3 - "$dir/source.zip" "${sources[@]}" <<'PYTHON'
from pathlib import Path
from sys import argv
from zipfile import ZipFile, ZIP_DEFLATED
with ZipFile(argv[1], 'x', ZIP_DEFLATED) as archive:
    for path in map(Path, argv[2:]):
        for file in (path.rglob('*') if path.is_dir() else [path]):
            if not file.is_symlink() and file.name.casefold() != "api key.txt" and file.is_file() and 'xcuserdata' not in file.parts and file.name != '.DS_Store':
                archive.write(file)
PYTHON
fi
