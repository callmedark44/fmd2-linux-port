#!/bin/sh
# Linux equivalent of git2revision.bat — writes revision.inc for FMDOptions.pas {$i revision.inc}
# Usage: git2revision.sh <output-file>
set -eu

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: $0 <output-file>" >&2
  exit 1
fi

# Resolve a relative output path against the caller's cwd BEFORE cd'ing to
# the repo root (md.lpi invokes this from mangadownloader/).
case "$1" in
  /*) revfile="$1" ;;
  *)  revfile="$PWD/$1" ;;
esac

# Always query git in the repo this script lives in, not the caller's cwd.
cd "$(dirname "$0")/.."

revnumber=''
revsha=''
if git --version >/dev/null 2>&1; then
  revnumber=$(git rev-list --count --first-parent HEAD 2>/dev/null || echo '')
  revsha=$(git log --pretty=%H -1 2>/dev/null || echo '')
fi

# Atomic write: parallel build modes must not see a half-written file.
tmp="$revfile.tmp.$$"
trap 'rm -f "$tmp"' EXIT
{
  echo "const"
  echo "  REVISION_NUMBER = '$revnumber';"
  echo "  REVISION_SHA = '$revsha';"
} > "$tmp"
mv "$tmp" "$revfile"
trap - EXIT
