#!/bin/bash

# Run on the LOCAL machine (the one receiving the data).
# Usage: ./sync_successful.sh <user@host:/remote/grid/folder> <LOCAL_DESTINATION>
#   parallel compression jobs on the remote: NCPU=8 ./sync_successful.sh ...   (default and minimum 4)
#   parallel rsync transfers on the local side: NSYNC=8 ./sync_successful.sh ... (default 4)
# On the remote host: for every successfully completed run, tars the whole run folder
#   <mass>/rot_<rot>/ (minus .mesa_temp_cache and caches), keeping in LOGS/ only
#   history.data and CHE_*collapse*data,
# into <grid>/<mass>_rot<rot>_trim.tar.xz, several runs at once. A tarball is rebuilt
# when the run's files (or its restart_grid.sh tarball) are newer than it.
# restart_grid.sh tarballs (<mass>_rot<rot>.tar.xz) are only read, never modified.
# Each tarball is rsynced to <LOCAL_DESTINATION> as soon as it is ready, while the
# remote keeps compressing the others; out-of-date local copies are replaced.

if [ $# -ne 2 ] || [[ "$1" != *:* ]]; then
    echo "usage: $0 <user@host:/remote/grid/folder> <LOCAL_DESTINATION>"
    exit 1
fi
HOST=${1%%:*}
RBASE=${1#*:}; RBASE=${RBASE%/}
DEST=${2%/}
SUCCESS_CODE=fe_core_infall_limit
NCPU=${NCPU:-4}
NSYNC=${NSYNC:-4}

mkdir -p "$DEST" || exit 1
LTMP=$(mktemp -d) || exit 1
trap 'rm -rf "$LTMP"' EXIT
: > "$LTMP/sync_fail"

# reuse one ssh connection for everything (single login / 2FA prompt)
CTRL=$HOME/.ssh/cm-sync-%r@%h:%p
SSH_OPTS=(-o ControlMaster=auto -o ControlPath="$CTRL" -o ControlPersist=10m)

# pull one tarball; a partial transfer goes to .rsync-partial/, so a good local copy is
# only replaced once the new one is complete
sync_one() {
    if rsync -a --partial-dir=.rsync-partial -e "ssh ${SSH_OPTS[*]}" \
             "$HOST:$RBASE/$1" "$DEST/" < /dev/null; then
        echo "synced $1"
    else
        echo "rsync FAILED for $1"
        echo "$1" >> "$LTMP/sync_fail"
    fi
}

# read the remote output: "READY <tarball>" starts a transfer (at most NSYNC at once),
# any other line is printed
consume() {
    local line
    while IFS= read -r line; do
        case $line in
            "READY "*)
                while [ "$(jobs -rp | wc -l)" -ge "$NSYNC" ]; do sleep 0.5; done
                sync_one "${line#READY }" < /dev/null &
                ;;
            *) echo "$line" ;;
        esac
    done
    wait
}

# ---- on the remote host: find successful runs, tar them in parallel, announce each one ----
ssh "${SSH_OPTS[@]}" "$HOST" bash -s -- "$RBASE" "$SUCCESS_CODE" "$NCPU" <<'REMOTE' | consume
BASE=$1
SUCCESS_CODE=$2
NJOBS=$3
OUTPUT_FILE=output.txt
LIST=$BASE/successful_tarballs.txt   # tarballs to send (relative to BASE)

[ -d "$BASE" ] || { echo "grid folder not found on remote: $BASE"; exit 1; }

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
: > "$TMP/ok"; : > "$TMP/fail"

# last termination code in a MESA output (read from stdin)
get_code() {
    grep "termination code:" | tail -n 1 | sed 's/.*termination code:[[:space:]]*//' | awk '{print $1}'
}

# list (NUL-separated) the members of run <rel> under <root>: everything except
# .mesa_temp_cache, caches, and LOGS/ entries other than history.data and CHE_*collapse*data
list_members() {
    local root=$1 rel=$2
    ( cd "$root" && find "$rel" \
        \( -path "$rel/.mesa_temp_cache" -o -path "$rel/caches" \) -prune -o \
        \( -path "$rel/LOGS/*" ! -name history.data ! -name 'CHE_*collapse*data' \) -prune -o \
        -print0 )
}

# check one run and (re)build its trimmed tarball if needed; runs in the background
process_run() {
    local mass=$1 rot=$2
    local stem; stem=$(printf "%.1f_rot%.2f" "$mass" "$rot")
    local full=$BASE/$stem.tar.xz          # full-run tarball from restart_grid.sh
    local name=${stem}_trim.tar.xz
    local out=$BASE/$name
    local rel=$mass/rot_$rot
    local code src root=$BASE rebuild=0

    # termination code: from the folder if present, otherwise from the full tarball
    if [ -f "$BASE/$rel/$OUTPUT_FILE" ]; then
        code=$(get_code < "$BASE/$rel/$OUTPUT_FILE"); src=dir
    elif [ -f "$full" ]; then
        code=$(tar -xJOf "$full" "$rel/$OUTPUT_FILE" 2>/dev/null | get_code); src=tar
    else
        return
    fi
    [ "$code" == "$SUCCESS_CODE" ] || return

    # rebuild if missing or older than its sources
    [ -f "$out" ] || rebuild=1
    if [ $rebuild -eq 0 ]; then
        if [ "$src" == dir ]; then
            [ -n "$(find "$BASE/$rel" \( -path "$BASE/$rel/.mesa_temp_cache" -o -path "$BASE/$rel/caches" \) \
                    -prune -o -newer "$out" -print -quit)" ] && rebuild=1
        else
            [ "$full" -nt "$out" ] && rebuild=1
        fi
    fi

    if [ $rebuild -eq 1 ]; then
        local ok=1
        if [ "$src" == tar ]; then
            # folder is gone: unpack the full tarball to a temporary folder
            root=$TMP/$stem; mkdir -p "$root"
            tar -xJf "$full" -C "$root" "$rel" || ok=0
        fi
        # write to .part and rename when verified, so an interrupted run leaves no bad tarball
        if [ $ok -eq 1 ] && list_members "$root" "$rel" > "$TMP/$stem.lst" \
           && XZ_OPT=-T1 tar -cJf "$out.part" -C "$root" --null --no-recursion -T "$TMP/$stem.lst" \
           && tar -tJf "$out.part" > /dev/null && mv "$out.part" "$out"; then
            echo "compressed $rel -> $name"
        else
            echo "compression FAILED for $rel, skipping"
            rm -f "$out.part"
            [ "$root" != "$BASE" ] && rm -rf "$root"
            echo "$rel" >> "$TMP/fail"
            return
        fi
        [ "$root" != "$BASE" ] && rm -rf "$root"
    fi
    echo "$name" >> "$TMP/ok"
    echo "READY $name"                     # tells the local side to start the transfer
}

# candidate runs "<mass> <rot>" (folder names, e.g. "30.00 0.50"):
# run folders <BASE>/<mass>/rot_<rot>/ plus full tarballs <BASE>/<mass>_rot<rot>.tar.xz whose folder is gone
declare -A runs
for d in "$BASE"/*/rot_*/; do
    [ -d "$d" ] || continue
    d=${d%/}; rot=${d##*/rot_}; mass=$(basename "$(dirname "$d")")
    [[ "$mass" =~ ^[0-9]+\.[0-9]+$ && "$rot" =~ ^[0-9]+\.[0-9]+$ ]] && runs["$mass $rot"]=1
done
for t in "$BASE"/*_rot*.tar.xz; do
    [ -f "$t" ] || continue
    [[ "$t" == *_trim.tar.xz ]] && continue
    b=$(basename "$t" .tar.xz); mass=$(printf "%.2f" "${b%%_rot*}"); rot=${b##*_rot}
    runs["$mass $rot"]=1
done

# process runs in parallel, at most NJOBS at a time
for key in $(printf "%s\n" "${!runs[@]}" | sort -n -k1,1 -k2,2 | tr ' ' '|'); do
    process_run "${key%|*}" "${key#*|}" &
    while [ "$(jobs -rp | wc -l)" -ge "$NJOBS" ]; do sleep 0.5; done
done
wait

sort "$TMP/ok" > "$LIST"
echo "successful runs: $(wc -l < "$TMP/ok") (compression failures: $(wc -l < "$TMP/fail"))"
REMOTE
rstatus=${PIPESTATUS[0]}
ssh "${SSH_OPTS[@]}" -O exit "$HOST" 2>/dev/null

nfail=$(wc -l < "$LTMP/sync_fail")
echo "rsync failures: $nfail"
[ "$nfail" -gt 0 ] && sed 's/^/  /' "$LTMP/sync_fail"
[ "$rstatus" -eq 0 ] || { echo "remote step failed (exit $rstatus)"; exit 1; }
[ "$nfail" -eq 0 ]
