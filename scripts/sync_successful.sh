#!/bin/bash

# Usage: ./sync_successful.sh <DESTINATION>
#   threads for xz: NCPU=8 ./sync_successful.sh <DESTINATION>   (default 4)
#   <DESTINATION> is anything rsync accepts, e.g. user@host:/path/to/dir/ or /local/path/
# Tars every successfully completed run to <BASE>/<mass>_rot<rot>.tar.xz (same naming as
# restart_grid.sh; existing tarballs are reused) and rsyncs those tarballs to <DESTINATION>.

DEST=$1
if [ -z "$DEST" ]; then
    echo "usage: $0 <DESTINATION>"
    exit 1
fi

BASE=${BASE:-/xdisk/mrenzo/mrenzo/CHE_lGRB_progenitors/data/ST_fixed}
SUCCESS_CODE=fe_core_infall_limit
OUTPUT_FILE=output.txt
NCPU=${NCPU:-4}
LIST=$BASE/successful_tarballs.txt   # tarballs sent in this pass (relative to BASE)

# last termination code in a MESA output (read from stdin)
get_code() {
    grep "termination code:" | tail -n 1 | sed 's/.*termination code:[[:space:]]*//' | awk '{print $1}'
}

: > "$LIST"
n_ok=0; n_fail=0

# candidate runs "<mass> <rot>" (folder names, e.g. "30.00 0.50"):
# run folders <BASE>/<mass>/rot_<rot>/ plus tarballs <BASE>/<mass>_rot<rot>.tar.xz whose folder is gone
declare -A runs
for d in "$BASE"/*/rot_*/; do
    [ -d "$d" ] || continue
    d=${d%/}; rot=${d##*/rot_}; mass=$(basename "$(dirname "$d")")
    [[ "$mass" =~ ^[0-9]+\.[0-9]+$ && "$rot" =~ ^[0-9]+\.[0-9]+$ ]] && runs["$mass $rot"]=1
done
for t in "$BASE"/*_rot*.tar.xz; do
    [ -f "$t" ] || continue
    b=$(basename "$t" .tar.xz); mass=$(printf "%.2f" "${b%%_rot*}"); rot=${b##*_rot}
    runs["$mass $rot"]=1
done

for key in $(printf "%s\n" "${!runs[@]}" | sort -n -k1,1 -k2,2 | tr ' ' '|'); do
        mass=${key%|*}; rot=${key#*|}
        name=$(printf "%.1f_rot%.2f.tar.xz" "$mass" "$rot")
        tarball=$BASE/$name
        rel=$mass/rot_$rot

        # termination code: from the folder if present, otherwise from inside the tarball
        if [ -f "$BASE/$rel/$OUTPUT_FILE" ]; then
            code=$(get_code < "$BASE/$rel/$OUTPUT_FILE")
        elif [ -f "$tarball" ]; then
            code=$(tar -xJOf "$tarball" "$rel/$OUTPUT_FILE" 2>/dev/null | get_code)
        else
            continue
        fi
        [ "$code" == "$SUCCESS_CODE" ] || continue

        if [ ! -f "$tarball" ]; then
            if XZ_OPT="-T$NCPU" tar -cJf "$tarball" -C "$BASE" \
                   --exclude="$rel/.mesa_temp_cache" --exclude="$rel/caches" "$rel" \
               && tar -tJf "$tarball" > /dev/null; then
                echo "compressed $rel -> $name"
            else
                echo "compression FAILED for $rel, skipping"
                rm -f "$tarball"
                n_fail=$((n_fail + 1))
                continue
            fi
        fi
        echo "$name" >> "$LIST"
        n_ok=$((n_ok + 1))
done

echo "successful runs to transfer: $n_ok (compression failures: $n_fail)"
[ $n_ok -eq 0 ] && exit 0

# --partial: resume interrupted transfers; unchanged files already at DEST are skipped
rsync -av --partial --files-from="$LIST" "$BASE/" "$DEST"
status=$?
echo "rsync exit code: $status"
exit $status
