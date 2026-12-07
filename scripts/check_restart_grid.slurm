#!/bin/bash

#SBATCH --job-name=check_grid
#SBATCH --account=binboom
#SBATCH --partition=standard
#SBATCH --output=check_%A_%a.out
#SBATCH --error=check_%A_%a.err
#SBATCH --array=1-781
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --mail-type=END
#SBATCH --mail-user=mrenzo@arizona.edu
#SBATCH --time=48:00:00


# Submit from the top grid folder (where the slurm *.out files live).
BASE=${BASE:-/xdisk/mrenzo/mrenzo/CHE_lGRB_progenitors/data/ST_fixed}
SUCCESS_CODE=fe_core_infall_limit
OUT_GLOB="$BASE/*.out"   # slurm stdout files of previous jobs (slurm-*.out, check_*.out, ...)

#define parameters
mass_pars=(30.00 31.00 32.00 33.00 34.00 35.00 36.00 37.00 38.00 39.00 40.00 41.00 42.00 43.00 44.00 45.00 46.00 47.00 48.00 49.00 50.00 51.00 52.00 53.00 54.00 55.00 56.00 57.00 58.00 59.00 60.00 61.00 62.00 63.00 64.00 65.00 66.00 67.00 68.00 69.00 70.00 71.00 72.00 73.00 74.00 75.00 76.00 77.00 78.00 79.00 80.00 81.00 82.00 83.00 84.00 85.00 86.00 87.00 88.00 89.00 90.00 91.00 92.00 93.00 94.00 95.00 96.00 97.00 98.00 99.00 100.00)
rot_pars=(0.50 0.55 0.60 0.65 0.70 0.74 0.79 0.84 0.89 0.94 0.99)

num_mass=${#mass_pars[@]}
num_rot=${#rot_pars[@]}
num_runs=$((num_mass * num_rot))

task_id=$((SLURM_ARRAY_TASK_ID - 1))
if [ $task_id -ge $num_runs ]; then
    echo "task_id $task_id out of range (max $((num_runs - 1)))"
    exit 1
fi

mass_id=$((task_id / num_rot))
rot_id=$((task_id % num_rot))
MASS_VALUE=${mass_pars[$mass_id]}
ROT_VALUE=${rot_pars[$rot_id]}

MASS_DIR=$BASE/$MASS_VALUE
RUN_NAME=rot_$ROT_VALUE
RUN_DIR=$MASS_DIR/$RUN_NAME

echo "SLURM_JOB_ID=$SLURM_JOB_ID - $SLURM_ARRAY_TASK_ID"
echo "M = $MASS_VALUE, omega/omega_crit = $ROT_VALUE"

# guard: skip if another job of this grid with the same array index is pending/running.
# Relies on all grid jobs using the same index -> (mass, rot) mapping.
GRID_JOB_NAMES="reset_grid check_grid"
if ! queue=$(squeue -h -r -u "$USER" -o "%F|%K|%j|%T"); then
    echo "STATUS $MASS_VALUE $ROT_VALUE squeue_failed (skipping to be safe)"
    exit 1
fi
while IFS='|' read -r jid tid jname jstate; do
    [ "$jid" == "$SLURM_ARRAY_JOB_ID" ] && continue      # this job
    [ "$tid" == "$SLURM_ARRAY_TASK_ID" ] || continue
    [[ " $GRID_JOB_NAMES " == *" $jname "* ]] || continue
    echo "STATUS $MASS_VALUE $ROT_VALUE busy ($jname ${jid}_${tid} $jstate), skipping"
    exit 0
done <<< "$queue"

# already compressed by a previous pass
if [ ! -d "$RUN_DIR" ]; then
    if [ -f "$RUN_DIR.tar.gz" ]; then
        echo "STATUS $MASS_VALUE $ROT_VALUE already_compressed"
        exit 0
    fi
    echo "STATUS $MASS_VALUE $ROT_VALUE missing_folder"
    exit 1
fi

# 1) look for the termination code in previous slurm outputs of this run (newest first).
#    Every job prints "Run is in <BASE>/<mass>/rot_<rot>/", which identifies the run.
term_code=""
src=""
for f in $(ls -t $OUT_GLOB 2>/dev/null); do
    [[ -n "$SLURM_ARRAY_JOB_ID" && "$f" == *"_${SLURM_ARRAY_JOB_ID}_"* ]] && continue  # skip this job
    grep -qF "$RUN_DIR/" "$f" || continue
    line=$(grep "termination code:" "$f" | tail -n 1)
    if [ -n "$line" ]; then
        term_code=$(echo "$line" | sed 's/.*termination code:[[:space:]]*//' | awk '{print $1}')
        src=$f
        break
    fi
done

if [ -n "$term_code" ]; then
    if [ "$term_code" == "$SUCCESS_CODE" ]; then status=successful; else status=failed; fi
    echo "STATUS $MASS_VALUE $ROT_VALUE $status $term_code ($src)"

    # 2) completed: erase cache, compress, remove folder only if the archive is readable
    rm -rf "$RUN_DIR/.mesa_temp_cache"
    rm -rf "$RUN_DIR/caches/"
    cd "$MASS_DIR" || exit 1
    if tar -czf "$RUN_NAME.tar.gz" "$RUN_NAME" && tar -tzf "$RUN_NAME.tar.gz" > /dev/null; then
        # rm -rf "$RUN_NAME"
        echo "compressed to $MASS_DIR/$RUN_NAME.tar.gz"
    else
        echo "compression FAILED, keeping $RUN_DIR"
        rm -f "$RUN_NAME.tar.gz"
        exit 1
    fi
    exit 0
fi

# 3) not completed: restart
echo "STATUS $MASS_VALUE $ROT_VALUE restarted"
cd "$RUN_DIR" || exit 1
export OMP_NUM_THREADS=8
export MESASDK_ROOT=/home/u20/mrenzo/codes/mesa/mesa-CHE/mesasdk/
source $MESASDK_ROOT/bin/mesasdk_init.sh
export MESA_DIR=/home/u20/mrenzo/codes/mesa/mesa-CHE/mesa-r24.03.1/

echo "-------------"
hostname
echo "Run is in " $RUN_DIR/   # needed: next pass finds this run's output by this path
echo "MESA_DIR=" $MESA_DIR
echo "SDK ROOT=" $MESASDK_ROOT
echo "-------------"

./mk
./re
./clean # rm executable at the end
