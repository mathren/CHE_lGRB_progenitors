#!/bin/bash

#SBATCH --job-name=GRID_NAME
#SBATCH --account=binboom
#SBATCH --partition=standard
#SBATCH --error=error_%A_%a.err
#SBATCH --array=1-N_STARS
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --mail-type=END
#SBATCH --mail-user=mrenzo@arizona.edu
#SBATCH --time=48:00:00


#define parameters
mass_pars=(LIST_MASS)
rot_pars=(LIST_ROT)

#find number of elements and check array indexing
num_mass=${#mass_pars[@]}
num_rot=${#rot_pars[@]}
num_runs=$((num_mass * num_rot))
echo "total runs" $num_runs

task_id=$((SLURM_ARRAY_TASK_ID - 1)) #0 versus 1 based indexing
if [ $task_id -ge $num_runs ]; then
    echo "task_id $task_id out of range (max $((num_runs - 1)))"
    exit 1
fi

#map 1D array index to (mass, rotation) pair
mass_id=$((task_id / num_rot))
rot_id=$((task_id % num_rot))
MASS_VALUE=${mass_pars[$mass_id]}
ROT_VALUE=${rot_pars[$rot_id]}

echo "SLURM_JOB_ID=$SLURM_JOB_ID - $SLURM_ARRAY_TASK_ID"
echo "Starting job: M = $MASS_VALUE, omega/omega_crit = $ROT_VALUE"

#folder structure from the python setup script: <mass>/rot_<rot>/
FOLDER_NAME=$MASS_VALUE/rot_$ROT_VALUE/


cd WHERE_TO_RUN$FOLDER_NAME || exit 1
export OMP_NUM_THREADS=8
export MESASDK_ROOT=/home/u20/mrenzo/codes/mesa/mesa-CHE/mesasdk/
source $MESASDK_ROOT/bin/mesasdk_init.sh
export MESA_DIR=/home/u20/mrenzo/codes/mesa/mesa-CHE/mesa-r24.03.1/

echo "-------------"
hostname
echo "Run is in " WHERE_TO_RUN$FOLDER_NAME
echo "MESA_DIR=" $MESA_DIR
echo "SDK ROOT=" $MESASDK_ROOT
gfortran --version
pwd
echo "-------------"

./clean
./mk
./rn
./clean # remove executables after run
