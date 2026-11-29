#!/bin/sh
# mkdeb.sh -- wrap an already-staged install tree into a .deb owned by dpkg.
#
# Our self-built components deliberately ship under a model-suffixed package
# name (NAME-tb9707f) so an apt upgrade of the distro package of the same
# utility can never silently overwrite our binary.  We still declare
# Conflicts/Replaces/Provides against the stock name so the two can never be
# installed side by side and anything depending on the stock package is
# satisfied.
#
# usage: mkdeb.sh NAME VERSION SRCDIR [STOCK_NAME] [DEPENDS]
#   NAME     our package name, e.g. qbootctl-tb9707f
#   VERSION  full Debian version, e.g. 0.1.0-1tb9707f1
#   SRCDIR   staged root containing usr/... (and optionally etc/)
#   STOCK    distro package we take over (Conflicts/Replaces/Provides); may be empty
#   DEPENDS  comma list of runtime deps; may be empty
# Output: $DEB_OUT/<NAME>_<VERSION>_arm64.deb  (DEB_OUT defaults to build/deb)
set -eu
name=${1:?name}
ver=${2:?version}
srcdir=${3:?srcdir}
stock=${4:-}
depends=${5:-}
arch=arm64
here=$(cd "$(dirname "$0")/.." && pwd)
outdir=${DEB_OUT:-$here/build/deb}
mkdir -p "$outdir"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -a "$srcdir/." "$work/"
mkdir -p "$work/DEBIAN"
{
  printf 'Package: %s\n' "$name"
  printf 'Version: %s\n' "$ver"
  printf 'Architecture: %s\n' "$arch"
  printf 'Maintainer: TB-9707F local build <dev@tb9707f.local>\n'
  [ -n "$depends" ] && printf 'Depends: %s\n' "$depends"
  if [ -n "$stock" ]; then
    printf 'Conflicts: %s\n' "$stock"
    printf 'Replaces: %s\n' "$stock"
    printf 'Provides: %s\n' "$stock"
  fi
  printf 'Section: misc\nPriority: optional\n'
  printf 'Description: %s (TB-9707F local build)\n' "$name"
  printf ' Built from rootfs-ubuntu recipes; model-suffixed so distro updates never\n'
  printf ' overwrite it.\n'
} > "$work/DEBIAN/control"
# md5sums over installed files (dpkg uses these to detect local edits).
( cd "$work" && find . -path ./DEBIAN -prune -o -type f -print | sed 's#^\./##' | sort | xargs -r md5sum > DEBIAN/md5sums )
deb="$outdir/${name}_${ver}_${arch}.deb"
rm -f "$deb"
dpkg-deb --build "$work" "$deb" >/dev/null
echo "$deb"
