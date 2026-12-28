#!/bin/bash
# Build HevSocks5Tunnel.xcframework from the official source (Mac only).
set -euo pipefail
cd "$(dirname "$0")/.."
if [ ! -d Frameworks/HevSocks5Tunnel.xcframework ]; then
  tmp="$(mktemp -d)"
  git clone --recursive --depth 1 https://github.com/heiher/hev-socks5-tunnel "$tmp/hev"
  (cd "$tmp/hev" && ./build-apple.sh)
  mkdir -p Frameworks
  cp -R "$tmp/hev/HevSocks5Tunnel.xcframework" Frameworks/
  rm -rf "$tmp"
fi
echo "HevSocks5Tunnel.xcframework ready in Frameworks/"
