#!/bin/bash
# Prepares a Linux CI runner for visual/record-demo.mjs. Called by visual.yml
# and pages.yml, so the clip looks the same on a pull request and on the site.
#
# The runner image has no ffmpeg, and the one Playwright brings cannot write an
# .mp4 or a .gif. Its default font is much wider than the one a Mac shows the
# report in; Inter comes close.
set -euo pipefail

sudo apt-get install -y --no-install-recommends ffmpeg fonts-inter

# The report asks for `system-ui`. fontconfig decides what that is, or, if the
# browser asks for its default font instead, what `sans` is.
config="${XDG_CONFIG_HOME:-$HOME/.config}/fontconfig/conf.d"
mkdir -p "$config"
{
  echo '<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig>'
  for name in system-ui sans sans-serif; do
    echo "<match target=\"pattern\"><test name=\"family\"><string>$name</string></test>"
    echo '<edit name="family" mode="prepend" binding="strong"><string>Inter</string></edit></match>'
  done
  echo '</fontconfig>'
} > "$config/10-recording.conf"
fc-cache -f

# Spelled with `:family=`, because `fc-match system-ui` means the font "system"
# in the size "ui".
font="$(fc-match -f '%{family}' ':family=system-ui')"
if [[ "$font" != *Inter* ]]; then
  echo "::error::system-ui is '$font', not Inter"
  exit 1
fi
