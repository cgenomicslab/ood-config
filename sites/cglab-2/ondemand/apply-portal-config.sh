#!/usr/bin/env bash
# Install the Open OnDemand configuration for cglab-2 from this folder and restart the portal.
# Run as root:   sudo bash apply-portal-config.sh
# It can be run again whenever a config file in this folder changes.
#
# What it does:
#   1. creates a self-signed certificate for 139.91.66.55 (only if none exists yet)
#   2. installs into /etc/ood/config:
#        ood_portal.yml                      address, HTTPS, LDAP login, proxy to running sessions
#        clusters.d/cglab2.yml               how to reach Slurm, and settings for interactive apps
#      An installed file that differs is first saved as <name>.bak-<date-time>.
#      Files listed in RETIRED_FILES are renamed so the portal ignores them.
#   3. enables Apache's SSL module and disables Ubuntu's default placeholder site
#   4. enables app development for the users listed in DEV_USERS (a symlink per user),
#      and links the portal to the branding folder of this repo (name, palettes, marks)
#   5. regenerates the Apache and login-service configuration from ood_portal.yml
#   6. restarts the login service and Apache, and stops the per-user web servers so they reload
#   7. prints service state and tests the portal and login endpoints

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
ADDRESS="139.91.66.55"
CERT="/etc/ssl/certs/ood-cglab-2.crt"
KEY="/etc/ssl/private/ood-cglab-2.key"
SECRET_FILE="/etc/ood/oidc_crypto_passphrase"
DEV_USERS="apittis"
REPO="$(cd "$HERE/../../.." && pwd)"
# The identity (name, palettes, marks, landing page) this site shows: a folder under branding/.
BRANDING="$REPO/branding/hibu"
# Apps from apps/ in this repo that every user gets.
SYSTEM_APPS="jupyter rstudio desktop vscode"

# Files copied as they are: <path under this folder>  ->  /etc/ood/config/<same path>
PLAIN_FILES="
clusters.d/cglab2.yml
"

# Files this script installed in the past and that must no longer be active. Each one found is
# renamed to <name>.retired-<date-time>, which the portal ignores. Nothing is deleted.
# The built-in Desktop app is retired: on a machine where people also log in at the screen, it
# shares their live desktop session and rewrites their ~/.config/autostart. apps/desktop in this
# repo replaces it.
RETIRED_FILES="
apps/bc_desktop/cglab2.yml
apps/bc_desktop/submit/cglab2.yml.erb
"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }
for f in ood_portal.yml $PLAIN_FILES; do
    [ -r "$HERE/$f" ] || { echo "Cannot read $HERE/$f"; exit 1; }
done

install_config() {   # install_config <source file> <destination> <mode>
    local src="$1" dst="$2" mode="$3"
    if [ -e "$dst" ] && cmp -s "$src" "$dst"; then
        echo "$dst: unchanged"
        return
    fi
    if [ -e "$dst" ]; then
        cp -a "$dst" "$dst.bak-$STAMP"
        echo "$dst: old copy saved as $dst.bak-$STAMP"
    fi
    install -D -o root -g root -m "$mode" "$src" "$dst"
    echo "$dst: installed"
}

echo "== 1/7 Self-signed certificate"
if [ -e "$CERT" ] && [ -e "$KEY" ]; then
    echo "Certificate already exists, keeping it."
else
    openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
        -subj "/CN=$ADDRESS" -addext "subjectAltName=IP:$ADDRESS" \
        -keyout "$KEY" -out "$CERT"
    chmod 600 "$KEY"
    chmod 644 "$CERT"
fi

echo "== 2/7 Install configuration"
# The session-cookie secret is generated once and kept outside the repo.
if [ ! -s "$SECRET_FILE" ]; then
    (umask 077; openssl rand -hex 32 > "$SECRET_FILE")
    echo "$SECRET_FILE: generated"
fi
RENDERED="$(mktemp)"
trap 'rm -f "$RENDERED"' EXIT
sed "s/@OIDC_CRYPTO_PASSPHRASE@/$(cat "$SECRET_FILE")/" "$HERE/ood_portal.yml" > "$RENDERED"
# ood_portal.yml holds the secret, so it is readable by root only.
install_config "$RENDERED" /etc/ood/config/ood_portal.yml 600
for f in $PLAIN_FILES; do
    install_config "$HERE/$f" "/etc/ood/config/$f" 644
done
for f in $RETIRED_FILES; do
    if [ -e "/etc/ood/config/$f" ]; then
        mv "/etc/ood/config/$f" "/etc/ood/config/$f.retired-$STAMP"
        echo "/etc/ood/config/$f: retired (renamed to $f.retired-$STAMP)"
    fi
done

echo "== 3/7 Apache modules and sites"
a2enmod -q ssl
a2dissite -q 000-default || true

echo "== 4/7 App development mode"
for u in $DEV_USERS; do
    home="$(getent passwd "$u" | cut -d: -f6)"
    [ -n "$home" ] || { echo "User $u not found; skipping."; continue; }
    mkdir -p "/var/www/ood/apps/dev/$u"
    if [ ! -e "/var/www/ood/apps/dev/$u/gateway" ]; then
        ln -s "$home/ondemand/dev" "/var/www/ood/apps/dev/$u/gateway"
        echo "$u: development apps are read from $home/ondemand/dev"
    else
        echo "$u: already enabled"
    fi
done

echo "== Branding"
# On this test machine the stylesheet, script, palettes and marks are LINKED, not copied, so
# changes to them in the repo show up on a page reload without another root step.
# On a production site copy the files instead: with links, whoever can write to the repo can
# change the pages every user sees.
[ -d "$BRANDING/public" ] && [ -r "$BRANDING/ondemand.d/hibu.yml" ] || { echo "Cannot read $BRANDING"; exit 1; }
make_link() {   # make_link <target> <link>
    local target="$1" link="$2"
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]; then
        echo "$link: already linked"
    elif [ -e "$link" ] || [ -L "$link" ]; then
        mv "$link" "$link.bak-$STAMP"
        ln -s "$target" "$link"
        echo "$link: previous entry saved as $link.bak-$STAMP, now linked to $target"
    else
        ln -s "$target" "$link"
        echo "$link: linked to $target"
    fi
}
mkdir -p /etc/ood/config/ondemand.d
make_link "$BRANDING/public" /var/www/ood/public/hibu
# The dashboard settings file must be a real file owned by root: the portal ignores settings
# files not owned by root, and a link to the repo counts as owned by the repo's owner.
if [ -L /etc/ood/config/ondemand.d/hibu.yml ]; then
    rm /etc/ood/config/ondemand.d/hibu.yml
    echo "/etc/ood/config/ondemand.d/hibu.yml: removed the old link"
fi
install_config "$BRANDING/ondemand.d/hibu.yml" /etc/ood/config/ondemand.d/hibu.yml 644
# Our own landing-page blocks and the code behind them (also linked on this test machine).
# A change to these needs Help > Restart Web Server in the portal, not another root step.
mkdir -p /etc/ood/config/apps/dashboard
make_link "$BRANDING/dashboard/views"        /etc/ood/config/apps/dashboard/views
make_link "$BRANDING/dashboard/initializers" /etc/ood/config/apps/dashboard/initializers

# The login page's theme, read by the login service.
make_link "$BRANDING/login-theme" /usr/share/ondemand-dex/web/themes/hibu

echo "== System apps"
# Make our apps available to every user (until now they were sandbox apps of the developer).
# Linked for the same reason as the branding; copy them on a production site.
for app in $SYSTEM_APPS; do
    [ -r "$REPO/apps/$app/manifest.yml" ] || { echo "Cannot read $REPO/apps/$app"; exit 1; }
    make_link "$REPO/apps/$app" "/var/www/ood/apps/sys/$app"
done

echo "== 5/7 Regenerate portal configuration"
/opt/ood/ood-portal-generator/sbin/update_ood_portal

echo "== 6/7 Restart services"
apache2ctl configtest
systemctl enable ondemand-dex
systemctl restart ondemand-dex
systemctl restart apache2
/opt/ood/nginx_stage/sbin/nginx_stage nginx_clean --force || true
sleep 5

echo "== 7/7 Check"
failed=0
for s in apache2 ondemand-dex; do
    state="$(systemctl is-active "$s" || true)"
    echo "$s: $state"
    [ "$state" = "active" ] || failed=1
done
echo "portal front page:   HTTP $(curl -k -s -o /dev/null -w '%{http_code}' "https://$ADDRESS/" || true)   (302 = redirect to login, expected)"
echo "login service:       HTTP $(curl -k -s -o /dev/null -w '%{http_code}' "https://$ADDRESS/dex/.well-known/openid-configuration" || true)   (200 expected)"

if [ "$failed" -ne 0 ]; then
    echo
    echo "== Something is not running. Last log lines:"
    journalctl -u ondemand-dex -u apache2 -n 30 --no-pager || true
    tail -n 20 /var/log/apache2/error.log 2>/dev/null || true
    exit 1
fi

echo
echo "Portal configuration applied. Reload https://$ADDRESS in the browser."
