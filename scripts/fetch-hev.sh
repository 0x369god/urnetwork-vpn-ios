#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ ! -d Frameworks/HevSocks5Tunnel.xcframework ]; then
  tmp="$(mktemp -d)"
  git clone --recursive --depth 1 https://github.com/heiher/hev-socks5-tunnel "$tmp/hev"
  (cd "$tmp/hev" && ./build-apple.sh)
  echo "=== xcframework search ==="
  find "$tmp/hev" -name "*.xcframework" -maxdepth 4
  src="$(find "$tmp/hev" -name "HevSocks5Tunnel.xcframework" -maxdepth 4 | head -1)"
  if [ -z "$src" ]; then echo "ERROR: xcframework not produced"; ls -la "$tmp/hev"; exit 1; fi
  mkdir -p Frameworks
  cp -R "$src" Frameworks/
  rm -rf "$tmp"
fi
echo "=== Frameworks contents ==="
ls -la Frameworks/ Frameworks/HevSocks5Tunnel.xcframework/
