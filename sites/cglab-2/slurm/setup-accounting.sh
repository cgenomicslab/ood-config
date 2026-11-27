#!/usr/bin/env bash
# Add job accounting to the Slurm install on cglab-2, so usage per user and per group is recorded.
# Run as root:   sudo bash setup-accounting.sh
# It can be run again; each part is skipped if already done.
#
# What it does:
#   1. installs MariaDB (a small database server) and slurmdbd (Slurm's accounting service)
#   2. creates the accounting database and a database user for Slurm, with a random password.
#      The password is written only to /etc/slurm/slurmdbd.conf (readable by the slurm user only).
#   3. installs the slurm.conf next to this script (which switches accounting on), saving the
#      current one as a dated backup
#   4. starts slurmdbd and registers the cluster, one Slurm account per lab group, and the
#      members of each group
#   5. restarts Slurm so it starts recording. Restarting does not kill running jobs.
#   6. runs a test job and shows that it was recorded
#
# Usage is recorded from now on. Jobs that ran before this point have no record.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
CLUSTER="cglab2"
DB_NAME="slurm_acct_db"
DB_USER="slurm"
DBD_CONF="/etc/slurm/slurmdbd.conf"

# One Slurm account per lab group: "<account name>:<LDAP group id>".
# The group id is used, not the name, because the name "cglab" also exists as a local group here.
# A user in several groups gets the first one as default account.
ACCOUNT_GROUPS="cglab:1000003 cglab-friends:1000010"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }
[ -r "$HERE/slurm.conf" ] || { echo "Cannot read $HERE/slurm.conf"; exit 1; }
grep -q '^AccountingStorageType=accounting_storage/slurmdbd' "$HERE/slurm.conf" \
    || { echo "$HERE/slurm.conf does not switch accounting on. Stopping."; exit 1; }

echo "== 1/6 Install packages"
apt-get update -q
DEBIAN_FRONTEND=noninteractive apt-get install -y mariadb-server slurmdbd
systemctl enable --now mariadb

echo "== 2/6 Database"
if [ -s "$DBD_CONF" ] && grep -q '^StoragePass=' "$DBD_CONF"; then
    DB_PASS="$(sed -n 's/^StoragePass=//p' "$DBD_CONF")"
    echo "$DBD_CONF already exists, keeping its password."
else
    DB_PASS="$(openssl rand -hex 24)"
    (
        umask 077
        cat > "$DBD_CONF" << EOL
# Slurm accounting service. Written by setup-accounting.sh. Contains the database password.
AuthType=auth/munge
DbdHost=localhost
SlurmUser=slurm
LogFile=/var/log/slurm/slurmdbd.log
StorageType=accounting_storage/mysql
StorageHost=localhost
StorageUser=$DB_USER
StoragePass=$DB_PASS
StorageLoc=$DB_NAME
EOL
    )
    echo "$DBD_CONF: written"
fi
chown slurm:slurm "$DBD_CONF"
chmod 600 "$DBD_CONF"

mariadb << EOL
CREATE DATABASE IF NOT EXISTS $DB_NAME;
CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
ALTER USER '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
GRANT ALL PRIVILEGES ON $DB_NAME.* TO '$DB_USER'@'localhost';
FLUSH PRIVILEGES;
EOL
echo "Database $DB_NAME and user $DB_USER are ready."

echo "== 3/6 Install the Slurm config that switches accounting on"
# This comes before the accounting service is used: the sacctmgr command further down reads
# slurm.conf to learn that accounting exists. Slurm itself is restarted in step 5.
if cmp -s "$HERE/slurm.conf" /etc/slurm/slurm.conf; then
    echo "slurm.conf: unchanged"
else
    cp -a /etc/slurm/slurm.conf "/etc/slurm/slurm.conf.bak-$STAMP"
    echo "slurm.conf: old copy saved as /etc/slurm/slurm.conf.bak-$STAMP"
    diff -u /etc/slurm/slurm.conf "$HERE/slurm.conf" || true
    install -o root -g root -m 644 "$HERE/slurm.conf" /etc/slurm/slurm.conf
fi

echo "== 4/6 Start the accounting service and register cluster, accounts and users"
systemctl enable slurmdbd
systemctl restart slurmdbd
ready=0
for _ in $(seq 1 30); do
    if sacctmgr -n -P show cluster > /dev/null 2>&1; then ready=1; break; fi
    sleep 1
done
if [ "$ready" -ne 1 ]; then
    echo "slurmdbd did not answer within 30 seconds. Last log lines:"
    tail -n 30 /var/log/slurm/slurmdbd.log 2>/dev/null || journalctl -u slurmdbd -n 30 --no-pager
    exit 1
fi
echo "slurmdbd: $(systemctl is-active slurmdbd)"

sacctmgr -i add cluster "$CLUSTER" > /dev/null 2>&1 || true
for entry in $ACCOUNT_GROUPS; do
    account="${entry%%:*}"
    gid="${entry##*:}"
    members="$(getent group "$gid" | cut -d: -f4 | tr ',' ' ')"
    sacctmgr -i add account "$account" Cluster="$CLUSTER" Description="Lab group $account" Organization="$account" > /dev/null 2>&1 || true
    for user in $members; do
        id "$user" > /dev/null 2>&1 || { echo "  $user: not a known user, skipped"; continue; }
        sacctmgr -i add user "$user" Account="$account" Cluster="$CLUSTER" > /dev/null 2>&1 || true
    done
    echo "account $account: $(echo $members | wc -w) member(s)"
done
sacctmgr -n -P show assoc format=Account,User | sort | awk -F'|' '$2 != "" {n[$1]++} END {for (a in n) print "  " a ": " n[a] " user(s) registered"}'

echo "== 5/6 Restart Slurm with accounting"
systemctl restart slurmctld
systemctl restart slurmd
sleep 6

echo "== 6/6 Check"
failed=0
for s in mariadb slurmdbd munge slurmctld slurmd; do
    state="$(systemctl is-active "$s" || true)"
    echo "$s: $state"
    [ "$state" = "active" ] || failed=1
done
sinfo || failed=1
sacctmgr -n -P show cluster format=Cluster,ControlHost | sed 's/^/registered cluster: /'
echo "-- test job"
timeout 60 srun -n1 --mem=100 hostname || { echo "Test job failed."; failed=1; }
sleep 3
sacct -X -n -S now-5minutes --format=JobID,User,Account,State,Elapsed | tail -n 3

if [ "$failed" -ne 0 ]; then
    echo
    echo "== Something is not running. Last log lines:"
    tail -n 25 /var/log/slurm/slurmdbd.log /var/log/slurm/slurmctld.log 2>/dev/null || true
    exit 1
fi

echo
echo "Accounting is on. Usage is recorded from now."
