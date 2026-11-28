#!/usr/bin/env bash
# Read-only diagnostics for the Open OnDemand install on cglab-2. Changes nothing.
# Run as root:   sudo bash diagnose.sh [username]     (username defaults to whoever ran sudo)
# It prints the state of the portal services, the per-user web server of that user, and recent logs.
# No passwords or secrets are printed.

set -uo pipefail
PUN_USER="${1:-${SUDO_USER:-root}}"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }

section() { echo; echo "===== $1"; }

section "Services"
for s in apache2 ondemand-dex munge slurmctld slurmd; do
    echo "$s: $(systemctl is-active "$s")"
done

section "Portal processes"
ps -eo user:12,pid,ppid,args | grep -E 'nginx|Passenger' | grep -v grep | cut -c1-180

section "Directory permissions"
stat -c '%A %U:%G %n' \
    /var/lib/ondemand-nginx /var/lib/ondemand-nginx/config /var/lib/ondemand-nginx/config/puns \
    /var/lib/ondemand-nginx/config/apps /var/lib/ondemand-nginx/config/apps/sys \
    /var/lib/ondemand-nginx/tmp /var/log/ondemand-nginx "/var/log/ondemand-nginx/$PUN_USER" \
    /var/run/ondemand-nginx "/var/run/ondemand-nginx/$PUN_USER" \
    /var/www/ood/apps/sys/dashboard "/home/$PUN_USER" 2>&1

section "App configs present"
ls -la /var/lib/ondemand-nginx/config/apps/sys/ 2>&1

section "Per-user web server config for $PUN_USER"
cat "/var/lib/ondemand-nginx/config/puns/$PUN_USER.conf" 2>&1

section "Dashboard app config"
cat /var/lib/ondemand-nginx/config/apps/sys/dashboard.conf 2>&1

section "Per-user web server error log (last 40 lines)"
tail -n 40 "/var/log/ondemand-nginx/$PUN_USER/error.log" 2>&1

section "Per-user web server access log (last 10 lines)"
tail -n 10 "/var/log/ondemand-nginx/$PUN_USER/access.log" 2>&1

section "Apache portal error log (last 20 lines)"
tail -n 20 /var/log/apache2/*139.91.66.55*error*.log /var/log/apache2/error.log 2>&1

section "Apache portal access log (last 10 lines)"
tail -n 10 /var/log/apache2/*139.91.66.55*access*.log 2>&1 | sed -E 's/(code|state|id_token|session)=[^& "]+/\1=.../g'

section "Login service log (last 15 lines)"
journalctl -u ondemand-dex -n 15 --no-pager 2>&1

section "nginx_stage settings that are not default"
grep -vE '^\s*(#|$)' /etc/ood/config/nginx_stage.yml 2>&1
