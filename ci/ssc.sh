#!/bin/bash
# Supply only shared SSC configuration. The tablet seeds its own registry.
set -euo pipefail
src=$(realpath -e "${1:?SSC data directory}")
out=${2:?empty destination}
lock=$(dirname "$0")/ssc.sha256
test ! -e "$out"
mkdir -p "$out"/{sensors/config,socinfo}
while read -r hash path; do
    case "$path" in
        sensors/config/*.json|sensors/sns_reg.conf)
            [[ $(realpath -e "$src/$path") == "$src/$path" && -f "$src/$path" ]]
            install -m644 "$src/$path" "$out/$path" ;;
    esac
done < "$lock"
printf MTP > "$out/socinfo/hw_platform"
printf 356 > "$out/socinfo/soc_id"
printf 2.1 > "$out/socinfo/revision"
for key in platform_subtype platform_subtype_id platform_version; do
    printf 0 > "$out/socinfo/$key"
done
sha=$(realpath -e "$lock")
(cd "$out"; sha256sum --strict -c "$sha")
test "$(find "$out" -type f | wc -l)" = 56
