#!/usr/bin/env bash
set -euo pipefail

# Use the actual cell size, including the line spacing in this WezTerm profile.
size=$(wezterm cli --no-auto-start list --format json |
  jq -er --argjson cols "$2" --argjson rows "$3" '
    .[] | select((.pane_id | tostring) == env.WEZTERM_PANE) | .size |
    "\((.pixel_width / .cols * $cols) | floor):\((.pixel_height / .rows * $rows) | floor)"')

read_image() {
  if [[ $1 == https://* ]]; then
    curl -q --globoff --proto '=https' --fail --silent --show-error --location \
      --max-time 15 --max-filesize 12582912 -- "$1"
  else
    cat -- "$1"
  fi
}

# Fit one frame to the float. WezTerm can otherwise ignore the requested height.
read_image "$1" | ffmpeg -v error -f image2pipe -i pipe:0 -frames:v 1 \
  -vf "format=rgba,scale=$size:force_original_aspect_ratio=decrease,pad=$size:(ow-iw)/2:(oh-ih)/2:color=black@0" \
  -c:v png -f image2pipe pipe:1
