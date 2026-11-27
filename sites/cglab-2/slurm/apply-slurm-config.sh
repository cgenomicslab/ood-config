#!/usr/bin/env bash
# Install the Slurm config files next to this script into /etc/slurm and restart Slurm.
# Run as root:   sudo bash apply-slurm-config.sh
#
# For each of slurm.conf and cgroup.conf that differs from the installed copy, the installed copy
# is first saved as /etc/slurm/<name>.bak-<date-time>. Then slurmctld and slurmd are restarted.
# Restarting does not kill running jobs.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGS="slurm.conf cgroup.conf"
STAMP="$(date +%Y%m%d-%H%M%S)"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }

changed=0
for f in $CONFIGS; do
    [ -r "$HERE/$f" ] || { echo "Cannot read $HERE/$f"; exit 1; }
    if cmp -s "$HERE/$f" "/etc/slurm/$f"; then
        echo "$f: unchanged"
        continue
    fi
    if [ -e "/etc/slurm/$f" ]; then
        cp -a "/etc/slurm/$f" "/etc/slurm/$f.bak-$STAMP"
        echo "$f: old copy saved as /etc/slurm/$f.bak-$STAMP"
        diff -u "/etc/slurm/$f" "$HERE/$f" || true
    fi
    install -o root -g root -m 644 "$HERE/$f" "/etc/slurm/$f"
    changed=1
done

if [ "$changed" -eq 0 ]; then
    echo "Nothing to do."
    exit 0
fi

systemctl restart slurmctld
systemctl restart slurmd
sleep 5

failed=0
for s in munge slurmctld slurmd; do
    state="$(systemctl is-active "$s" || true)"
    echo "$s: $state"
    [ "$state" = "active" ] || failed=1
done
sinfo || failed=1

if [ "$failed" -ne 0 ]; then
    echo
    echo "== Something is not running. Last log lines:"
    tail -n 25 /var/log/slurm/slurmctld.log /var/log/slurm/slurmd.log 2>/dev/null || true
    exit 1
fi

echo
echo "Config applied and Slurm restarted."
