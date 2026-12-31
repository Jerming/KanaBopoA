#!/bin/bash
# Generate the two looping GIFs, reduced-motion stills and a silent 1080p film.
# Requires Xcode 27, a logged-in desktop and FFmpeg with libx264.
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="${1:-docs/demo}"
mkdir -p "$dest"
dest=$(cd "$dest" && pwd -P)
command -v ffmpeg >/dev/null || { echo "FFmpeg required" >&2; exit 1; }
demo=$(mktemp -d "${TMPDIR:-/tmp}/guBopomofo.XXXXXXXX")
trap 'rm -rf -- "$demo"' EXIT
bash Artwork/Demo/capture.sh "$demo/settings"
xcrun swiftc -swift-version 5 -D TESTS -target arm64-apple-macosx27.0 \
  -module-cache-path "$demo/cache" Sources/*.swift Artwork/Demo/*.swift -o "$demo/render"

for name in typing ui end; do
 "$demo/render" "$name" 30 1920 | ffmpeg -hide_banner -v error -y \
   -f rawvideo -pixel_format bgra -video_size 1920x1080 -framerate 30 -i pipe:0 \
   -c:v libx264rgb -preset ultrafast -crf 0 -an -threads 5 "$demo/$name.mkv"
 ls -lh "$demo/$name.mkv"
done

for name in typing ui; do
  width=1120; at=4.1
  if [ "$name" = ui ]; then width=1280; at=10.9; fi
  ffmpeg -hide_banner -v error -y -i "$demo/$name.mkv" \
  -filter_complex "fps=15,scale=$width:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full:max_colors=256:reserve_transparent=1[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" -an -loop 0 "$dest/$name.gif"
  ffmpeg -hide_banner -v error -y -ss $at -i "$demo/$name.mkv" -vf scale=$width:-1:flags=lanczos -frames:v 1 -compression_level 9 "$dest/$name.png"
  ls -lh "$dest/$name."*
done

ffmpeg -hide_banner -v error -y -filter_complex_threads 4 -i "$demo/typing.mkv" -i "$demo/ui.mkv" -i "$demo/end.mkv" \
  -filter_complex "[0:v]format=gbrp[one];[1:v]format=gbrp[two];[2:v]format=gbrp,tpad=stop_mode=clone:stop_duration=0.5[three];[one][two]xfade=transition=fade:duration=0.23333:offset=11.2[ab];[ab][three]xfade=transition=fade:duration=0.3:offset=25.5,scale=out_color_matrix=bt709:flags=lanczos,format=yuv420p[m]" \
  -map "[m]" -t 30 -c:v libx264 -crf 15 -preset medium -movflags +faststart \
  -colorspace bt709 -color_primaries bt709 -color_trc bt709 -threads 5 -an -metadata title='小古注音 guBopomofo · 四組快捷鍵與新版設定導覽' "$dest/guBopomofo.mp4"
ls -lh "$dest/guBopomofo.mp4"
