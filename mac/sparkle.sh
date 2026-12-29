#!/bin/sh
# Puts Sparkle, checked against its known checksum, into a folder unless it is there already.
#   mac/sparkle.sh <folder>
set -eu
SP=$1 V=2.10.1 SUM=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
[ -d "$SP/Sparkle.framework" ] && exit 0
mkdir -p "$SP"
curl -fsSL -o "$SP/s.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$V/Sparkle-$V.tar.xz"
echo "$SUM  $SP/s.tar.xz" | shasum -a 256 -c - >/dev/null || { echo "Sparkle has a wrong checksum" >&2; rm "$SP/s.tar.xz"; exit 1; }
tar -xJf "$SP/s.tar.xz" -C "$SP"
