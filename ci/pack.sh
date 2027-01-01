#!/bin/bash
# Package only a fresh staging directory from this runner.
set -euo pipefail
root=$(realpath -e "${1:?root}")
name=${2:?name}
[[ $EUID == 0 && $name =~ ^TB-9707F-[A-Za-z0-9._-]+$ && $root == /mnt/tb9707f-*/root ]]
test -f "$root/usr/lib/os-release"
test -d "$root/usr/lib/systemd"
test -z "$(find "$root" -type f \( -name 'ssh_host_*_key' -o -name authorized_keys -o -name '*.nmconnection' -o -name '.bash_history' \) -print -quit)"
dest=$PWD/dist
mkdir "$dest"
img=${root%/root}/userdata.ext4
test ! -e "$img"
used=$(du -sm "$root" | cut -f1)
size=$((used + used / 4 + 2048))
truncate -s "${size}M" "$img"
mkfs.ext4 -q -m 1 -L userdata -d "$root" "$img"
e2fsck -fn "$img"
debugfs -R 'cat /usr/lib/os-release' "$img" | cmp - "$root/usr/lib/os-release"
cd "$dest"
zstd -T2 -6 -c "$img" | split -b 1800M -d -a 3 - "$name.ext4.zst."
cat "$name".ext4.zst.* | zstd -dc | cmp - "$img"
sha256sum "$name".ext4.zst.* > SHA256SUMS
sha256sum -c SHA256SUMS
printf 'Concatenate all numbered parts in order, then decompress with zstd. Verify the raw ext4 SHA-256 before use.\n' > REASSEMBLY.txt
sha256sum "$img" | sed "s|  .*|  $name.ext4|" > IMAGE.sha256
