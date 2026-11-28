#!/usr/bin/env bash
# Give the lab's LDAP primary group (gid 1000001) a name that is unique on this machine.
# Run as root:   sudo bash fix-primary-group-name.sh
#
# Why: two groups are called "users" here.
#   - the local Ubuntu group "users", gid 100
#   - the LDAP group "users", gid 1000001, which is every lab user's primary group
# Open OnDemand starts each user's web server by group NAME. It looks up the name of gid 1000001
# ("users"), and the system then resolves "users" back to the local gid 100. The user is not a
# member of gid 100, so the portal's app runner fails to start and the dashboard returns 403.
#
# What this does: adds one local group entry, "ldapusers", with gid 1000001. Local entries are
# looked up before LDAP, so gid 1000001 is from now on shown as "ldapusers" on this machine,
# and that name resolves back to 1000001. Nobody's group membership or file ownership changes
# (those are stored as numbers). Only the displayed name changes, e.g. in "ls -l" and "id".
#
# To undo:   sudo groupdel ldapusers && sudo nscd -i group

set -euo pipefail

GID_NUM=1000001
NEW_NAME=ldapusers

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }

echo "== Before"
echo "gid $GID_NUM is named: $(getent group "$GID_NUM" | cut -d: -f1)"
echo "name 'users' is gid:   $(getent group users | cut -d: -f3)"

if grep -qE "^$NEW_NAME:" /etc/group; then
    echo "Local group $NEW_NAME already exists; not adding it again."
elif grep -qE "^[^:]+:[^:]*:$GID_NUM:" /etc/group; then
    echo "A local group with gid $GID_NUM already exists under another name. Stopping."
    exit 1
else
    groupadd --non-unique --gid "$GID_NUM" "$NEW_NAME"
    echo "Added local group $NEW_NAME (gid $GID_NUM)."
fi

# Drop the cached group lookups so the new name is used immediately.
nscd -i group 2>/dev/null || true
sleep 1

echo "== After"
echo "gid $GID_NUM is named: $(getent group "$GID_NUM" | cut -d: -f1)"
echo "name '$NEW_NAME' is gid: $(getent group "$NEW_NAME" | cut -d: -f3)"
id "${SUDO_USER:-root}"

echo "== Stop the running per-user web servers so they restart with the new group name"
/opt/ood/nginx_stage/sbin/nginx_stage nginx_clean --force || true

echo
echo "Done. Reload https://139.91.66.55 in the browser."
