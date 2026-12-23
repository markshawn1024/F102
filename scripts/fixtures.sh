#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
make_movie(){
  dir="artifacts/Samples/B/$1"
  mkdir -p "$dir"
  file="$dir/C0041.MP4"
  if [ ! -e "$file" ]; then
    ffmpeg -nostdin -loglevel error -f lavfi -i "$2=size=640x360:rate=$3:duration=8" -f lavfi -i anullsrc=r=48000:cl=stereo -t 8 -c:v libx264 -pix_fmt yuv420p -preset veryfast -c:a aac -timecode "$4" -movflags +faststart "$file"
    printf '<clip />\n' > "$dir/C0041.XML"
  fi
}
make_movie "数字人-带货-20261223-Jack/PRIVATE" testsrc2 25 01:00:00:00
make_movie "数字人-带货-20261224-Mark/PRIVATE" testsrc 25 00:00:00:00
make_movie "非规范 & 29.97" testsrc2 30000/1001 '01:00:00;00'
