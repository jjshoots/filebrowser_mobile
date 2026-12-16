#!/usr/bin/env bash
# Rebuild the Android resources from the full-size mascot with FFmpeg.
set -euo pipefail
cd "$(dirname "$0")/../.."
res=android/app/src/main/res
mkdir -p "$res/drawable-nodpi"
render_icon() {
  ffmpeg -loglevel error -y -i assets/ametsuyu-files.png \
    -vf "scale=$1:$1:flags=lanczos" -frames:v 1 "$2"
}
render_icon 512 "$res/drawable-nodpi/ametsuyu.png"
cp "$res/drawable-nodpi/ametsuyu.png" tool/brand/ic_launcher_playstore_512.png
for pair in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  render_icon "${pair##*:}" "$res/mipmap-${pair%:*}/ic_launcher.png"
done
