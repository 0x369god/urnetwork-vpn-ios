HevSocks5Tunnel.xcframework is built here by `scripts/fetch-hev.sh`
(Mac) or by the GitHub Actions workflow, from the official
heiher/hev-socks5-tunnel source (`./build-apple.sh`). It is not
committed to the zip; the extension compiles without it and then
reports a clear runtime error instead of faking a tunnel.
