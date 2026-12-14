#!/bin/bash

# Run on the LOCAL machine (the one receiving the data).
# Usage: ./sync_successful.sh <user@host:/remote/grid/folder> <LOCAL_DESTINATION>
#   threads for xz on the remote: NCPU=8 ./sync_successful.sh ...   (default 4)
# On the remote host: tars every successfully completed run to
#   <grid>/<mass>_rot<rot>.tar.xz (same naming as restart_grid.sh; existing tarballs are reused)
# then rsyncs those tarballs from the remote host to <LOCAL_DESTINATION>.

if [ $# -ne 2 ] || [[ "$1" != *:* ]]; then
    echo "usage: $0 <user@host:/remote/grid/folder> <LOCAL_DESTINATION>"
    exit 1
fi
HOST=${1%%:*}
RBASE=${1#*:}; RBASE=${RBASE%/}
DEST=${2%/}
SUCCESS_CODE=fe_core_infall_limit
NCPU=${NCPU:-4}

mkdir -p "$DEST" || exit 1

# reuse one ssh connection for both steps (single login / 2FA prompt)
CTRL=$HOME/.ssh/cm-sync-%r@%h:%p
SSH_OPTS=(-o ControlMaster=auto -o ControlPath="$CTRL" -o ControlPersist=10m)

# ---- step 1: on the remote host, find successful runs and tar them ----
ssh "${SSH_OPTS[@]}" "$HOST" bash -s -- "$RBASE" "$SUCCESS_CODE" "$NCPU" <<'REMOTE'
BASE=$1
SUCCESS_CODE=$2
NCPU=$3
OUTPUT_FILE=output.txt
LIST=$BASE/successful_tarballs.txt   # tarballs to send (relative to BASE)

[ -d "$BASE" ] || { echo "grid folder not found on remote: $BASE"; exit 1; }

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
        # write to .part and rename when verified, so an interrupted run leaves no bad tarball
        if XZ_OPT="-T$NCPU" tar -cJf "$tarball.part" -C "$BASE" \
               --exclude="$rel/.mesa_temp_cache" --exclude="$rel/caches" "$rel" \
           && tar -tJf "$tarball.part" > /dev/null && mv "$tarball.part" "$tarball"; then
            echo "compressed $rel -> $name"
        else
            echo "compression FAILED for $rel, skipping"
            rm -f "$tarball.part"
            n_fail=$((n_fail + 1))
            continue
        fi
    fi
    echo "$name" >> "$LIST"
    n_ok=$((n_ok + 1))
done

echo "successful runs to transfer: $n_ok (compression failures: $n_fail)"
REMOTE
[ $? -eq 0 ] || { echo "remote step failed"; exit 1; }

# ---- step 2: pull the tarballs (file list is read on the remote host) ----
# --partial: resume interrupted transfers; files already in DEST are skipped
rsync -av --partial -e "ssh ${SSH_OPTS[*]}" \
      --files-from=:"$RBASE/successful_tarballs.txt" "$HOST:$RBASE/" "$DEST/"
status=$?
ssh "${SSH_OPTS[@]}" -O exit "$HOST" 2>/dev/null
echo "rsync exit code: $status"
exit $status
