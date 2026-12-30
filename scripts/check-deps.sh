#!/usr/bin/env bash
# check-deps.sh — verify FMD2 Linux build/runtime dependencies (tasks T004/T005)
set -u

ok=0; miss=0; warn=0
have_pacman=0
command -v pacman >/dev/null 2>&1 && have_pacman=1

check() { # check <type> <name>
  local type="$1" name="$2" esc
  case "$type" in
    cmd)
      if command -v "$name" >/dev/null 2>&1; then
        printf 'OK   cmd    %-14s %s\n' "$name" "$(command -v "$name")"; ok=$((ok+1))
      else
        printf 'MISS cmd    %s\n' "$name"; miss=$((miss+1))
      fi ;;
    pkg)
      if [ "$have_pacman" -eq 0 ]; then
        printf 'SKIP pkg    %-14s (no pacman: not Arch, check your distro packages)\n' "$name"
      elif pacman -Qi "$name" 2>/dev/null | grep -q "^Name"; then
        printf 'OK   pkg    %-14s %s\n' "$name" "$(pacman -Qi "$name" 2>/dev/null | awk -F': ' '/^Version/{print $2}')"; ok=$((ok+1))
      else
        printf 'MISS pkg    %s\n' "$name"; miss=$((miss+1))
      fi ;;
    so)
      # Anchored match: ldconfig lines are "<soname> (libc6,...) => <path>".
      # An unanchored grep for libwebp.so also matches libwebp.so.7 and
      # reports OK for a library the binary cannot actually load.
      esc=$(printf '%s' "$name" | sed 's/\./\\./g')
      if ldconfig -p 2>/dev/null | grep -Eq "^[[:space:]]*${esc}[[:space:]]"; then
        printf 'OK   so     %s\n' "$name"; ok=$((ok+1))
      else
        printf 'MISS so     %s\n' "$name"; miss=$((miss+1))
      fi ;;
  esac
}

# version_ge <version> <minimum>
version_ge() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

echo "== Commands =="
check cmd fpc
check cmd lazbuild
check cmd 7z

echo "== Versions =="
if command -v fpc >/dev/null 2>&1; then
  fpc_ver=$(fpc -iV 2>/dev/null || echo '')
  if [ -n "$fpc_ver" ] && version_ge "$fpc_ver" 3.2.2; then
    printf 'OK   ver    fpc %s (>= 3.2.2)\n' "$fpc_ver"; ok=$((ok+1))
    if [ "$fpc_ver" != "3.2.2" ]; then
      # Not a hard failure: the build itself is the test, and CI must get
      # far enough to surface the real compiler error.
      printf 'WARN ver    fpc %s: port validated on 3.2.2; 3.2.4 currently breaks pinned InternetTools (bbutils.pas) — see docs/LINUX_PORT.md\n' "$fpc_ver"
      warn=$((warn+1))
    fi
  else
    printf 'MISS ver    fpc %s (< 3.2.2)\n' "${fpc_ver:-unknown}"; miss=$((miss+1))
  fi
fi
if command -v lazbuild >/dev/null 2>&1; then
  laz_ver=$(lazbuild --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1)
  if [ -n "$laz_ver" ] && version_ge "$laz_ver" 4.8; then
    printf 'OK   ver    lazbuild %s (>= 4.8)\n' "$laz_ver"; ok=$((ok+1))
  else
    printf 'MISS ver    lazbuild %s (< 4.8)\n' "${laz_ver:-unknown}"; miss=$((miss+1))
  fi
fi

echo "== Arch packages =="
if [ "$have_pacman" -eq 0 ]; then
  echo "NOTE: pacman not found — this is not Arch. Package checks skipped;"
  echo "      install the equivalents of: fpc lazarus qt6pas openssl sqlite"
  echo "      pcre2 libwebp brotli zstd lua54 duktape 7zip"
fi
for p in fpc lazarus qt6pas openssl sqlite pcre2 libwebp brotli zstd lua54 7zip duktape; do
  check pkg "$p"
done

echo "== Shared libraries =="
# liblua5.4.so.5.4 and libQt6Pas.so.6 are the two whose absence actually
# broke startup historically — they must be checked by exact soname.
for so in libssl.so.3 libcrypto.so.3 libsqlite3.so libpcre2-8.so libwebp.so libbrotlidec.so libzstd.so libduktape.so liblua5.4.so.5.4 libQt6Pas.so.6; do
  check so "$so"
done

echo "== Optional =="
for c in magick Xvfb xdotool; do
  if command -v "$c" >/dev/null 2>&1; then
    printf 'OK   opt    %s\n' "$c"
  else
    printf 'MISS opt    %s (optional)\n' "$c"
  fi
done
# lazarus-qt6 is a package name, not a command: checking it with
# command -v was a permanent false MISS.
if [ "$have_pacman" -eq 1 ]; then
  if pacman -Qi lazarus-qt6 >/dev/null 2>&1; then
    printf 'OK   opt    lazarus-qt6 (package)\n'
  else
    printf 'MISS opt    lazarus-qt6 (optional package; base lazarus compiles Qt6 LCL units on demand)\n'
  fi
fi

echo
echo "Result: $ok ok, $miss missing, $warn warnings"
[ "$miss" -eq 0 ]
