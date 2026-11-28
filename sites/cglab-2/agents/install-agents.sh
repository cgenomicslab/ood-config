#!/usr/bin/env bash
# Set up AI agent sessions on cglab-2 (the AI Agent button of the portal, and "hibu agent").
# Run as root:   sudo bash install-agents.sh
# Run install-software.sh first: it installs hibu and the agent programs.
# It can be run again, and must be after changing the [agents] section of limits.conf.
#
# What an agent session is: a terminal session with an AI agent program in it, running as the user
# on this machine, outside Slurm. One per user, limited in CPU, memory and lifetime by the system.
#
# What this installs:
#   /usr/local/sbin/hibu-agentctl            the root helper that starts, renews and stops sessions
#   /usr/local/libexec/hibu-shell-wrapper    lets the portal's terminal open a session
#   /etc/sudoers.d/hibu-agent                every user may run the helper (it acts on their own session only)
#   /etc/systemd/system/hibu-agent@.service  one session; the limits are written into it
#   /etc/systemd/system/hibu-agent-reaper.{service,timer}   stops sessions whose time is over, every 5 minutes
#   /etc/ood/config/apps/shell/env           tells the portal's terminal about the wrapper
#   /var/log/hibu-agent/                     history of sessions (start, renew, stop, CPU time, peak memory)
# Running sessions are not touched; new limits apply to sessions started afterwards.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }
grep -q 'agent-run' /usr/local/bin/hibu 2>/dev/null \
    || { echo "/usr/local/bin/hibu is missing or too old. Run install-software.sh first."; exit 1; }
command -v tmux >/dev/null || { echo "tmux is not installed."; exit 1; }

install_copy() {   # install_copy <source file> <destination> <mode>; a copy that differs is kept as .bak-<date-time>
    local src="$1" dst="$2" mode="$3"
    [ -f "$src" ] && [ ! -L "$src" ] || { echo "$src is not a plain file"; exit 1; }
    if [ -L "$dst" ]; then
        rm "$dst"
    elif [ -e "$dst" ] && ! cmp -s "$src" "$dst"; then
        cp -a "$dst" "$dst.bak-$STAMP"
        echo "$dst: old copy saved as $dst.bak-$STAMP"
    fi
    install -D -o root -g root -m "$mode" "$src" "$dst"
    echo "$dst: installed"
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "== 1/5 Programs and limits"
# The limits file is installed here as well, so that a change to its [agents] section needs only
# this script.
install -d -m 755 /etc/hibu
install_copy "$HERE/limits.conf" /etc/hibu/limits.conf 644
install_copy "$REPO/tools/hibu-agentctl"      /usr/local/sbin/hibu-agentctl 755
install_copy "$REPO/tools/hibu-shell-wrapper" /usr/local/libexec/hibu-shell-wrapper 755
install -d -o root -g root -m 755 /var/log/hibu-agent

echo "== 2/5 Permission to use the helper"
# The helper takes the user from sudo and acts only on that user's own session.
cat > "$WORK/sudoers" << 'EOL'
# Installed by install-agents.sh. Every user may start, renew and stop their own AI agent session.
ALL ALL=(root) NOPASSWD: /usr/local/sbin/hibu-agentctl start *, /usr/local/sbin/hibu-agentctl renew, /usr/local/sbin/hibu-agentctl stop
EOL
visudo -cf "$WORK/sudoers" >/dev/null || { echo "The sudoers file did not pass visudo's check."; exit 1; }
install_copy "$WORK/sudoers" /etc/sudoers.d/hibu-agent 440

echo "== 3/5 Session unit and the timer that ends expired sessions"
/usr/local/sbin/hibu-agentctl unit > "$WORK/hibu-agent@.service"
cat > "$WORK/hibu-agent-reaper.service" << 'EOL'
# Installed by install-agents.sh.
[Unit]
Description=Stop HIBU agent sessions whose time is over

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/hibu-agentctl reap
EOL
cat > "$WORK/hibu-agent-reaper.timer" << 'EOL'
# Installed by install-agents.sh.
[Unit]
Description=Check HIBU agent sessions every 5 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
EOL
for u in hibu-agent@.service hibu-agent-reaper.service hibu-agent-reaper.timer; do
    install_copy "$WORK/$u" "/etc/systemd/system/$u" 644
done
systemctl daemon-reload
systemctl enable --now hibu-agent-reaper.timer

echo "== 4/5 The portal's terminal"
# The wrapper is used for every terminal the portal opens; for real machines it runs ssh as before.
# The terminal page stays connected for up to 12 hours, and 1 hour without any output or typing
# (the portal's defaults are 1 hour and 5 minutes). The session itself does not depend on it.
cat > "$WORK/shell-env" << 'EOL'
# Installed by install-agents.sh.
OOD_SSH_WRAPPER=/usr/local/libexec/hibu-shell-wrapper
OOD_SSHHOST_ALLOWLIST=hibu-agent:hibu-agent-*
OOD_SHELL_MAX_DURATION_MS=43200000
OOD_SHELL_INACTIVE_TIMEOUT_MS=3600000
EOL
install_copy "$WORK/shell-env" /etc/ood/config/apps/shell/env 644

echo "== 5/5 Check"
systemctl is-active hibu-agent-reaper.timer
grep -E '^(CPUQuota|MemoryMax|RuntimeMaxSec)=' /etc/systemd/system/hibu-agent@.service
echo "Sessions now: $(find /run/hibu-agent -maxdepth 1 -name '*.json' 2>/dev/null | wc -l)"
echo
echo "Agent sessions are set up. People who are logged in to the portal need Help > Restart Web Server"
echo "once before the AI Agent button opens a terminal."
