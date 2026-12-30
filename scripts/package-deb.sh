#!/usr/bin/env bash
# package-deb.sh — build fmd2_<version>_amd64.deb from the already-built
# bin/x86_64-linux/fmd, mirroring the Arch package layout:
#   /usr/lib/fmd2/fmd, /usr/bin/fmd launcher, /usr/share/fmd2 data.
# Run inside a Debian container (the binary must be linked against
# Debian's library sonames — an Arch-built binary needs libcrypto.so.4
# and will not run on Debian).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="${VERSION:-$(sed -n 's/^pkgver=//p' packaging/arch/PKGBUILD)-2}"
BIN="bin/x86_64-linux/fmd"
[ -x "$BIN" ] || { echo "binary not found: $BIN (build first)"; exit 1; }
command -v dpkg-deb >/dev/null || { echo "dpkg-deb not found (run on Debian)"; exit 1; }

STAGE="$(mktemp -d)/fmd2-deb"
mkdir -p "$STAGE/DEBIAN"

install -Dm755 "$BIN" "$STAGE/usr/lib/fmd2/fmd"
install -Dm755 bin/x86_64-linux/pb.so "$STAGE/usr/lib/fmd2/pb.so" # MangaPlus protobuf module
install -Dm755 packaging/arch/fmd "$STAGE/usr/bin/fmd"
install -Dm644 packaging/arch/fmd2.desktop "$STAGE/usr/share/applications/fmd2.desktop"
for size in 48 64 128 256; do
  install -Dm644 "packaging/arch/icons/hicolor/${size}x${size}/apps/fmd2.png" \
    "$STAGE/usr/share/icons/hicolor/${size}x${size}/apps/fmd2.png"
done
mkdir -p "$STAGE/usr/share/fmd2"
cp -a images languages lua "$STAGE/usr/share/fmd2/"
install -Dm644 changelog.txt readme.rtf -t "$STAGE/usr/share/fmd2/"
install -Dm644 license.txt "$STAGE/usr/share/doc/fmd2/license.txt"
cp -a licenses/. "$STAGE/usr/share/doc/fmd2/"
# Debian policy: compressed changelog + copyright file
gzip -9cn changelog.txt > "$STAGE/usr/share/doc/fmd2/changelog.gz"
cp license.txt "$STAGE/usr/share/doc/fmd2/copyright"

INSTALLED_KB="$(du -sk "$STAGE" | cut -f1)"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: fmd2
Version: $VERSION
Section: net
Priority: optional
Architecture: amd64
Maintainer: FMD2 Linux Port <fmd2@localhost>
Installed-Size: $INSTALLED_KB
Depends: libqt6pas6, liblua5.4-0, libduktape207, libpcre2-8-0, libwebp7, libbrotli1, libzstd1, libsqlite3-0, libssl3t64, 7zip, xdg-utils, hicolor-icon-theme
Recommends: imagemagick
Homepage: https://github.com/callmedark44/fmd2-linux-port
Description: Free Manga Downloader 2 (Linux port)
 Manage and download manga from various websites. Native Linux port
 of FMD2 (Free Manga Downloader 2) using the Qt6 widgetset, with
 XDG config/data directories.
EOF

OUT="$ROOT/fmd2_${VERSION}_amd64.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
ls -lh "$OUT"
dpkg-deb --info "$OUT" | head -20
