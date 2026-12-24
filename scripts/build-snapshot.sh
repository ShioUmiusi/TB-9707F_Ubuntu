#!/usr/bin/env bash
# Cross-build the verified GNOME Snapshot preview patch from a clean Git tree.
set -euo pipefail
if (( $# != 4 )); then
    echo "usage: $0 SNAPSHOT_GIT UBUNTU_DEB ARM64_LIBDIR CARGO_VENDOR" >&2
    exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
inputs=$root/platform/sources/snapshot
src=$(realpath -e "$1")
base=$(realpath -e "$2")
libs=$(realpath -e "$3")
vendor=$(realpath -e "$4")
rev=79cc14698813eb067d7042c3ab4e5bfdf99f204d
target=aarch64-unknown-linux-gnu
version=50.0-0ubuntu1+tb9707f1
out=$(realpath -m "${OUT:-$root/build/snapshot}")
verify() {
    printf "%s  %s\n" "$1" "$2" | sha256sum --check --status - || {
        echo "SHA256 mismatch: $2" >&2
        exit 1
    }
}
verify b408152d36e58dd550924f9539b23575a9146dd3e04060b4b828fda9b0ae2585 "$base"
git -C "$src" cat-file -e "$rev^{commit}"
work=$(mktemp -d "${TMPDIR:-/tmp}/snapshot.XXXXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work"/{src,lib,pc,cargo}
git -C "$src" archive "$rev" | tar -xf - -C "$work/src"
cd "$work/src"
git apply "$inputs/patches/0001-tb9707f-preview-orientation.patch"
# Only expose the audited target ABI. Do not fall back to host pkg-config files.
while read -r name abi soname digest; do
    [[ $name == "#"* || -z $name ]] && continue
    verify "$digest" "$libs/$soname"
    link=${soname%%.so.*}
    ln -sf "$libs/$soname" "$work/lib/$link.so"
    cat > "$work/pc/$name.pc" <<EOF
Name: $name
Description: TB9707F target ABI
Version: $abi
Libs: -L$work/lib -l${link#lib}
EOF
done < "$inputs/abi.tsv"
sed -e 's|@APP_ID@|"org.gnome.Snapshot"|g;s|@GETTEXT_PACKAGE@|"snapshot"|g;s|@LOCALEDIR@|"/usr/share/locale"|g;s|@PKGDATADIR@|"/usr/share/snapshot"|g;s|@PROFILE@|""|g;s|@IS_DEVEL@|false|g;s|@VERSION@|"50.0"|g' src/config.rs.in > src/config.rs
export CARGO_HOME=$work/cargo
export CARGO_TARGET_DIR=$work/target
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-C link-arg=-Wl,--allow-shlib-undefined"
export CC_aarch64_unknown_linux_gnu=aarch64-linux-gnu-gcc AR_aarch64_unknown_linux_gnu=aarch64-linux-gnu-ar
export PKG_CONFIG_ALLOW_CROSS=1 PKG_CONFIG_LIBDIR_aarch64_unknown_linux_gnu=$work/pc
export CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_DEV_INCREMENTAL=false
export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_OPT_LEVEL=2
export CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 CARGO_PROFILE_RELEASE_STRIP=debuginfo
python3 - "$vendor" > "$CARGO_HOME/config.toml" <<'PY'
import json, sys
print('[source.crates-io]\nreplace-with = "vendored-sources"\n[source.vendored-sources]')
print("directory =", json.dumps(sys.argv[1]))
PY
args=(--locked --offline --target "$target" -j "${JOBS:-4}")
cargo build "${args[@]}" --release
cargo test "${args[@]}" -p aperture --lib --no-run --message-format=json > "$work/tests.json"
test_bin=$(python3 - "$work/tests.json" <<'PY'
import json, sys
records = (json.loads(line) for line in open(sys.argv[1]))
binary, = [r["executable"] for r in records if r.get("executable")
           and r["target"]["name"] == "aperture" and r["profile"]["test"]]
print(binary)
PY
)
pkg=$work/package
dpkg-deb -R "$base" "$pkg"
aarch64-linux-gnu-strip -o "$pkg/usr/bin/snapshot" "$CARGO_TARGET_DIR/$target/release/snapshot"
chmod 755 "$pkg/usr/bin/snapshot"
cd "$pkg"
sed -i -e "s/^Version:.*/Version: $version/" \
       -e "s/^Provides: snapshot (= .*/Provides: snapshot (= $version)/" \
       -e "s/^Installed-Size:.*/Installed-Size: $(du -sk usr | cut -f1)/" DEBIAN/control
sed -i '\|  usr/bin/snapshot$|d' DEBIAN/md5sums
md5sum usr/bin/snapshot >> DEBIAN/md5sums
md5sum --quiet -c DEBIAN/md5sums
deb=gnome-snapshot_${version}_arm64.deb
dpkg-deb --root-owner-group --build "$pkg" "$work/$deb"
aarch64-linux-gnu-strip -o "$work/rotation-tests" "$test_bin"
install -Dm644 "$work/$deb" "$out/$deb"
install -Dm755 "$work/rotation-tests" "$out/rotation-tests"
sha256sum "$out/$deb" usr/bin/snapshot "$out/rotation-tests"
