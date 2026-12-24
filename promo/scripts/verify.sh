#!/bin/zsh
# Checks the finished files: format, length, loudness, and black or frozen stretches.
for f in out/*.mp4; do
  echo "== $f $(du -h $f | cut -f1)"
  ffprobe -v error -show_entries stream=codec_name,width,height,r_frame_rate,duration,pix_fmt -of csv=p=0 $f
  ffmpeg -hide_banner -nostats -i $f -vf "blackdetect=d=0.05,freezedetect=n=-60dB:d=0.8" -af ebur128=peak=true -f null - 2>&1 | grep -E "black_start|freeze_|^ +I:|Peak:"
done
