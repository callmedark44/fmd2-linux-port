#!/usr/bin/env bash
# package-appimage.sh — build FMD2-<version>-x86_64.AppImage from the
# already-built bin/x86_64-linux/fmd. Bundles the binary's shared-library
# closure (minus core glibc/libstdc++, per AppImage excludelist practice)
# and the Qt6 platform/imageformat/tls plugins, plus the read-only data
# tree. AppRun sets FMD_DIRECTORY to the bundled data, like the Arch
# launcher does for /usr/share/fmd2.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="${VERSION:-$(sed -n 's/^pkgver=//p' packaging/arch/PKGBUILD)}"
BIN="bin/x86_64-linux/fmd"
[ -x "$BIN" ] || { echo "binary not found: $BIN (build first)"; exit 1; }

APPDIR="$(mktemp -d)/FMD2.AppDir"
mkdir -p "$APPDIR/usr/lib/fmd2" "$APPDIR/usr/lib/qt6/plugins" \
         "$APPDIR/usr/share/fmd2" "$APPDIR/usr/share/applications" \
         "$APPDIR/usr/share/icons/hicolor/256x256/apps"

install -Dm755 "$BIN" "$APPDIR/usr/lib/fmd2/fmd"
install -Dm755 bin/x86_64-linux/pb.so "$APPDIR/usr/lib/fmd2/pb.so" # MangaPlus protobuf module
cp -a images languages lua "$APPDIR/usr/share/fmd2/"
install -Dm644 changelog.txt readme.rtf -t "$APPDIR/usr/share/fmd2/"
install -Dm644 license.txt "$APPDIR/usr/share/licenses/fmd2/license.txt"
cp -a licenses/. "$APPDIR/usr/share/licenses/fmd2/"
install -Dm644 packaging/arch/fmd2.desktop "$APPDIR/usr/share/applications/fmd2.desktop"
install -Dm644 packaging/arch/icons/hicolor/256x256/apps/fmd2.png \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps/fmd2.png"
# AppImage root needs the desktop file + icon next to AppRun
cp "$APPDIR/usr/share/applications/fmd2.desktop" "$APPDIR/fmd2.desktop"
cp "$APPDIR/usr/share/icons/hicolor/256x256/apps/fmd2.png" "$APPDIR/fmd2.png"

cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
export FMD_DIRECTORY="${FMD_DIRECTORY:-$HERE/usr/share/fmd2}"
export LD_LIBRARY_PATH="$HERE/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export QT_PLUGIN_PATH="$HERE/usr/lib/qt6/plugins${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}"
exec "$HERE/usr/lib/fmd2/fmd" "$@"
EOF
chmod 755 "$APPDIR/AppRun"

# Qt plugins: xcb (real desktops), offscreen (headless/CI), image formats,
# TLS backend for QSslSocket. Paths are Arch layout; tolerate absence.
for sub in platforms imageformats iconengines tls; do
  if [ -d "/usr/lib/qt6/plugins/$sub" ]; then
    cp -a "/usr/lib/qt6/plugins/$sub" "$APPDIR/usr/lib/qt6/plugins/"
  else
    echo "warn: /usr/lib/qt6/plugins/$sub not found, skipping"
  fi
done
# keep only the platform plugins we can support (drop eglfs/vnc/etc. if any)
find "$APPDIR/usr/lib/qt6/plugins/platforms" -name '*.so' \
  ! -name 'libqxcb.so' ! -name 'libqoffscreen.so' ! -name 'libqminimal.so' \
  -delete 2>/dev/null || true

# Bundle the shared-library closure of the binary + bundled plugins,
# iterating until no new library appears. Core system libs stay on host.
EXCLUDE='^(libc|libm|libdl|libpthread|librt|libresolv|libstdc\+\+|libgcc_s|ld-linux.*)\.so'
copy_deps() {
  ldd "$1" 2>/dev/null | awk '/=> \// {print $3}' | while read -r lib; do
    base="$(basename "$lib")"
    if echo "$base" | grep -qE "$EXCLUDE"; then continue; fi
    if [ ! -e "$APPDIR/usr/lib/$base" ]; then
      cp -L "$lib" "$APPDIR/usr/lib/$base"
      echo "bundle $base"
    fi
  done
}
for _ in 1 2 3 4 5; do
  before="$(ls "$APPDIR/usr/lib" | wc -l)"
  copy_deps "$APPDIR/usr/lib/fmd2/fmd"
  find "$APPDIR/usr/lib/qt6/plugins" -name '*.so' | while read -r so; do
    copy_deps "$so"
  done
  for lib in "$APPDIR"/usr/lib/*.so*; do copy_deps "$lib"; done
  after="$(ls "$APPDIR/usr/lib" | wc -l)"
  [ "$before" = "$after" ] && break
done

# appimagetool: use $APPIMAGETOOL if set, else download the continuous build
TOOL="${APPIMAGETOOL:-}"
if [ -z "$TOOL" ]; then
  TOOL="$(mktemp -d)/appimagetool-x86_64.AppImage"
  curl -fL --retry 3 -o "$TOOL" \
    https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
  chmod +x "$TOOL"
fi

OUT="$ROOT/FMD2-$VERSION-x86_64.AppImage"
ARCH=x86_64 "$TOOL" --appimage-extract-and-run "$APPDIR" "$OUT"
ls -lh "$OUT"
