#!/usr/bin/env bash
# Step 2: install Open OnDemand 4.2 on cglab-2 from its official package repository.
# Run as root:   sudo bash step2-install.sh
#
# What it does:
#   1. installs the "ondemand-release-web" package, which adds two apt sources:
#        - apt.osc.edu (Open OnDemand)
#        - deb.nodesource.com (Node.js 22, which Open OnDemand requires)
#   2. installs ondemand (the portal) and ondemand-dex (its login service).
#      This pulls in Apache, Ruby and Node.js 22, none of which are on the machine now.
#   3. starts Apache and enables it at boot
#   4. prints versions and what is listening on the web ports
# After this step the portal is installed but not yet configured: no login, no HTTPS.

set -euo pipefail

RELEASE_DEB_URL="https://apt.osc.edu/ondemand/4.2/ondemand-release-web_4.2.0-noble_all.deb"
RELEASE_DEB="/tmp/ondemand-release-web_4.2.0-noble_all.deb"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }

if ss -ltn | awk '{print $4}' | grep -qE ':(80|443)$' && ! dpkg -s apache2 >/dev/null 2>&1; then
    echo "Something other than Apache is already listening on port 80 or 443. Stopping."
    ss -ltnp | grep -E ':(80|443)\s'
    exit 1
fi

echo "== 1/4 Add the package repository"
apt-get install -y apt-transport-https ca-certificates wget
wget -q -O "$RELEASE_DEB" "$RELEASE_DEB_URL"
apt-get install -y "$RELEASE_DEB"
apt-get update -q

echo "== 2/4 Install Open OnDemand and its login service"
DEBIAN_FRONTEND=noninteractive apt-get install -y ondemand ondemand-dex

echo "== 3/4 Start Apache"
systemctl enable apache2
systemctl restart apache2
sleep 3

echo "== 4/4 Check"
dpkg -l ondemand ondemand-dex apache2 nodejs ruby | awk '/^ii/ {print $2, $3}'
echo "apache2: $(systemctl is-active apache2 || true)"
ss -ltnp | grep -E ':(80|443)\s' || echo "Nothing is listening on port 80 or 443."
ls -l /etc/ood/config/

echo
echo "Step 2 finished: Open OnDemand is installed. It is not configured yet."
