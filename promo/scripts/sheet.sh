#!/bin/zsh
# Contact sheet of a composition, from the bundle in out/bundle (npm run bundle):
#   scripts/sheet.sh Wide 5 out/sheet.png [frames, e.g. 0-1859] [every nth frame]
set -e
D=$(mktemp -d)/frames
npx remotion render out/bundle $1 $D --sequence --every-nth-frame=${5:-60} --frames=${4:-0-1859} --scale=0.35 --concurrency=4 --muted --log=error
N=$(ls $D | wc -l)
ffmpeg -y -v error -pattern_type glob -i "$D/*.jpeg" -vf "tile=$2x$(( (N + $2 - 1) / $2 )):padding=6" -frames:v 1 $3
