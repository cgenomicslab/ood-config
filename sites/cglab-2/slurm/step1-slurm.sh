#!/usr/bin/env bash
# Step 1: single-node Slurm on cglab-2.
# Run as root from any directory:   sudo bash step1-slurm.sh
#
# What it does:
#   1. installs the Ubuntu packages slurm-wlm and munge
#   2. creates Slurm's state and log directories
#   3. copies slurm.conf and cgroup.conf (next to this script) to /etc/slurm/
#   4. starts munge, slurmctld and slurmd, and enables them at boot
#   5. prints the service and node state and runs one test job
# It never overwrites a different config already in /etc/slurm.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGS="slurm.conf cgroup.conf"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }

for f in $CONFIGS; do
    [ -r "$HERE/$f" ] || { echo "Cannot read $HERE/$f"; exit 1; }
    if [ -e "/etc/slurm/$f" ] && ! cmp -s "$HERE/$f" "/etc/slurm/$f"; then
        echo "/etc/slurm/$f exists and differs from $HERE/$f. Not overwriting; stopping."
        exit 1
    fi
done

echo "== 1/5 Install packages"
apt-get update -q
DEBIAN_FRONTEND=noninteractive apt-get install -y slurm-wlm munge

echo "== 2/5 Create directories"
install -d -o root  -g root  -m 755 /etc/slurm /var/lib/slurm/slurmd
install -d -o slurm -g slurm -m 755 /var/lib/slurm/slurmctld /var/log/slurm

echo "== 3/5 Install configuration"
for f in $CONFIGS; do
    install -o root -g root -m 644 "$HERE/$f" "/etc/slurm/$f"
done

echo "== 4/5 Start services"
systemctl enable --now munge
systemctl enable slurmctld slurmd
systemctl restart slurmctld
systemctl restart slurmd
sleep 5

echo "== 5/5 Check"
failed=0
for s in munge slurmctld slurmd; do
    state="$(systemctl is-active "$s" || true)"
    echo "$s: $state"
    [ "$state" = "active" ] || failed=1
done

if [ "$failed" -eq 0 ]; then
    sinfo || failed=1
    scontrol show node cglab-2 | grep -E 'State=|CPUTot|RealMemory|Reason' || true
    echo "-- test job"
    timeout 60 srun -n1 --mem=100 hostname || { echo "Test job failed."; failed=1; }
fi

if [ "$failed" -ne 0 ]; then
    echo
    echo "== Something is not running. Last log lines:"
    tail -n 25 /var/log/slurm/slurmctld.log /var/log/slurm/slurmd.log 2>/dev/null || true
    journalctl -u slurmctld -u slurmd -n 25 --no-pager || true
    exit 1
fi

echo
echo "Step 1 finished: Slurm is running and the test job ran."
