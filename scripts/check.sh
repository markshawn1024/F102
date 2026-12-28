#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if find F102 Tests scripts F102.xcodeproj -iname 'API key.txt' | grep -q .; then echo "凭证不能放入构建目录"; exit 1; fi
stage=$1
dir="artifacts/$stage"
mkdir -p "$dir" .build
work=$(mktemp -d "$PWD/.build/check.XXXXXX")
cleanup_check_build() {
  [[ "$work" == "$PWD"/.build/check.?????? && -d "$work" && ! -L "$work" ]] || return 0
  local registry=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  local product
  for product in "$work"/Build/Products/*/F102.app "$work/F102.app"; do
    if [[ -x "$registry" && -d "$product" && ! -L "$product" ]]; then
      "$registry" -u "$product" >/dev/null 2>&1 || true
    fi
  done
  /bin/rm -rf -- "$work"
}
trap cleanup_check_build EXIT
shift
if [ "$#" = 0 ]; then set -- clean build test; fi
if ! xcodebuild -project F102.xcodeproj -scheme F102 -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work" "$@" > "$dir/xcodebuild.log" 2>&1; then
  grep -E 'error:|failed|warning:' "$dir/xcodebuild.log" | head -60 || true
  tail -12 "$dir/xcodebuild.log"; exit 1
fi
grep -E ' warning:|SUCCEEDED|Executed .*test' "$dir/xcodebuild.log" | tail -15
if [[ "$stage" =~ ^[ABCD]$ ]]; then
  # Never move an older installed app or publish another searchable debug app.
  app="$work/F102.app"
  ditto "$work/Build/Products/Debug/F102.app" "$app"
  if [ -d "$app/Contents/PlugIns/F102Tests.xctest" ]; then
    mv "$app/Contents/PlugIns/F102Tests.xctest" "$work/F102Tests.xctest"
    codesign --force --sign - "$app"
  fi
  codesign --verify --deep --strict "$app"
  stamp="$(date +%Y%m%d-%H%M%S)-${work##*.}"
  ditto -c -k --keepParent "$app" "$work/F102.zip"
  mv "$work/F102.zip" "$dir/F102-$stamp.zip"
  echo "$dir/F102-$stamp.zip"
  sources=(F102 Tests scripts F102.xcodeproj F102-Codex-macOS-Full.zh-CN.md)
  if [ -f README.md ]; then sources+=(README.md); fi
  if [ -d artifacts/Samples/B ]; then sources+=(artifacts/Samples/B); fi
  source_zip="$dir/source.zip"
  if [[ -e "$source_zip" || -L "$source_zip" ]]; then source_zip="$dir/source-$stamp.zip"; fi
  python3 - "$source_zip" "${sources[@]}" <<'PYTHON'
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
