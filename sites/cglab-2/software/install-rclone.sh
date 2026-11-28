#!/usr/bin/env bash
# Install a current rclone for the portal's Files app and for "hibu storage", next to Ubuntu's.
# Run as root:   sudo bash install-rclone.sh
# It can be run again; change VERSION to update.
#
# Why: Ubuntu 24.04 has rclone 1.60.1 (2022). It has no chunked uploads to Nextcloud (single files
# above about 1 GiB may be refused by the institute cloud), older SMB code, and the OneDrive notes of
# rclone say v1.76 or later is needed from 1 April 2027.
#
# What it does:
#   1. downloads the official static build of rclone VERSION for linux-amd64 from
#      downloads.rclone.org, and checks it against the sha256 written in this script
#   2. installs the binary as /usr/local/bin/rclone (root:root 755); a different copy that was there is
#      kept as /usr/local/bin/rclone.bak-<date-time>
#   3. leaves /usr/bin/rclone (the Ubuntu package) as it is
#   4. prints both versions
# The per-user web servers find /usr/local/bin first on their PATH; set "rclone = /usr/local/bin/rclone"
# in [connections] of site.conf so that hibu uses the same one, and restart the web servers
# (apply-portal-config.sh does).

set -euo pipefail

VERSION="v1.76.0"
DEST="/usr/local/bin/rclone"
STAMP="$(date +%Y%m%d-%H%M%S)"
BASE="https://downloads.rclone.org/$VERSION"
ZIP="rclone-$VERSION-linux-amd64.zip"
# sha256 of that zip, as published in the release's SHA256SUMS on downloads.rclone.org and on
# GitHub (the same on both, checked 2026-11-28). Change it together with VERSION.
ZIP_SHA256="b00f00b3266c3764413afe599d3ec316f6f43b3e0ea8a0bc1d186d2133e46df7"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }
command -v unzip >/dev/null || { echo "unzip is not installed."; exit 1; }

if [ -x "$DEST" ] && "$DEST" version 2>/dev/null | head -1 | grep -q "rclone $VERSION\$"; then
    echo "$DEST is already rclone $VERSION."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "== 1/4 Download and check"
curl -fsSL -o "$WORK/$ZIP" "$BASE/$ZIP"
# Checked against the value written in this script, not one fetched from the same place as the file.
echo "$ZIP_SHA256  $WORK/$ZIP" | sha256sum -c -

echo "== 2/4 Unpack"
unzip -q "$WORK/$ZIP" -d "$WORK"
NEW="$WORK/rclone-$VERSION-linux-amd64/rclone"
[ -f "$NEW" ] && [ ! -L "$NEW" ] || { echo "The zip does not hold rclone where expected."; exit 1; }
"$NEW" version | head -1

echo "== 3/4 Install"
if [ -e "$DEST" ] && ! cmp -s "$NEW" "$DEST"; then
    cp -a "$DEST" "$DEST.bak-$STAMP"
    echo "$DEST: old copy saved as $DEST.bak-$STAMP"
fi
install -o root -g root -m 755 "$NEW" "$DEST"
echo "$DEST: installed"

echo "== 4/4 Check"
echo "new:    $("$DEST" version | head -1)"
echo "Ubuntu: $(/usr/bin/rclone version 2>/dev/null | head -1 || echo 'not installed')"
echo
echo "Now set 'rclone = $DEST' in [connections] of site.conf, run install-software.sh, and"
echo "apply-portal-config.sh (which restarts the per-user web servers)."
