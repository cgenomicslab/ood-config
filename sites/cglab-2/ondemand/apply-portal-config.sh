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
#      Apps listed in HIDDEN_APPS (Open OnDemand's own desktop app) are hidden from the list of apps.
#   3. enables Apache's SSL module and disables Ubuntu's default placeholder site
#   4. enables app development for the users listed in DEV_USERS (a symlink per user),
#      and copies the branding (name, palettes, marks, landing page, login theme), our apps and the
#      example notebooks (to /opt/hibu/notebooks) into folders owned by root. A folder that
#      differs is first moved to /var/backups/ood-config/<date-time>/.
#      Adds one line to Open OnDemand's terminal page so that a tap opens the keyboard on phones.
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
SYSTEM_APPS="jupyter rstudio desktop vscode agent"
# The example notebooks (notebooks/ in this repo, with catalogue.tsv), read by the apps' forms,
# the Notebooks page and "hibu notebook get", which copies one to the user's own folder.
NOTEBOOKS="$REPO/notebooks"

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
# Open OnDemand's own desktop app: ours (apps/desktop) replaces it, see docs/lessons.md.
HIDDEN_APPS="bc_desktop"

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
# Substituted inside the shell, so the secret never appears on a command line.
TEMPLATE="$(< "$HERE/ood_portal.yml")"
SECRET="$(< "$SECRET_FILE")"
printf '%s\n' "${TEMPLATE//@OIDC_CRYPTO_PASSPHRASE@/"$SECRET"}" > "$RENDERED"
unset TEMPLATE SECRET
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
# Apps that come with Open OnDemand and are not offered here. They are not removed (they belong to
# its package): their folder is closed to everyone but root, which is Open OnDemand's own way of
# hiding an app, so they no longer show under "All Apps". A package update may open the folder
# again; running this script closes it again.
for app in $HIDDEN_APPS; do
    dir="/var/www/ood/apps/sys/$app"
    if [ -d "$dir" ] && [ ! -L "$dir" ] && [ "$(stat -c %a "$dir")" != "700" ]; then
        chmod 700 "$dir"
        echo "$dir: hidden (closed to everyone but root)"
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
# Everything the portal reads is COPIED into folders owned by root. The repo is on a network share
# that other people can write to, so the portal must not read from it directly.
# After changing styles, landing-page blocks, the login theme or an app, run this script again.
[ -d "$BRANDING/public" ] && [ -r "$BRANDING/ondemand.d/hibu.yml" ] || { echo "Cannot read $BRANDING"; exit 1; }
BACKUPS="/var/backups/ood-config/$STAMP"
# Folders are first copied to a staging folder, checked and given to root, and only then moved
# into place, so a run that fails halfway leaves the portal as it was.
STAGE="$(mktemp -d /var/tmp/ood-config.XXXXXX)"
trap 'rm -f "$RENDERED"; rm -rf "$STAGE"' EXIT
TREES=()
stage_tree() {   # stage_tree <source folder> <destination folder>
    local src="$1" dst="$2" odd staged
    [ -d "$src" ] && [ ! -L "$src" ] || { echo "$src is not a real folder"; exit 1; }
    # Only plain files and folders are accepted: a link would let the portal read from outside.
    odd="$(find "$src" ! -type f ! -type d -print -quit)"
    [ -z "$odd" ] || { echo "$src contains something that is not a plain file or folder: $odd"; exit 1; }
    staged="$STAGE/${#TREES[@]}"
    cp -r "$src" "$staged"
    odd="$(find "$staged" ! -type f ! -type d -print -quit)"
    [ -z "$odd" ] || { echo "The copy of $src contains something that is not a plain file or folder: $odd"; exit 1; }
    chown -R root:root "$staged"
    chmod -R u+rwX,go+rX,go-w "$staged"
    TREES+=("$staged|$dst")
}
place_trees() {
    local entry staged dst
    for entry in "${TREES[@]}"; do
        staged="${entry%%|*}"; dst="${entry#*|}"
        if [ -L "$dst" ]; then
            rm "$dst"
            echo "$dst: removed the old link"
        elif [ -d "$dst" ] && diff -rq --no-dereference "$staged" "$dst" >/dev/null 2>&1; then
            echo "$dst: unchanged"
            continue
        elif [ -e "$dst" ]; then
            mkdir -p "$BACKUPS$(dirname "$dst")"
            mv "$dst" "$BACKUPS$dst"
            echo "$dst: old copy saved as $BACKUPS$dst"
        fi
        mv "$staged" "$dst"
        echo "$dst: installed"
    done
}
mkdir -p /etc/ood/config/ondemand.d /etc/ood/config/apps/dashboard
stage_tree "$BRANDING/public" /var/www/ood/public/hibu
# Our own landing-page blocks and the code behind them.
stage_tree "$BRANDING/dashboard/views"        /etc/ood/config/apps/dashboard/views
stage_tree "$BRANDING/dashboard/initializers" /etc/ood/config/apps/dashboard/initializers
# The login page's theme, read by the login service.
stage_tree "$BRANDING/login-theme" /usr/share/ondemand-dex/web/themes/hibu
# Announcements shown on the landing page (see the README.txt in that folder).
stage_tree "$HERE/announcements.d" /etc/ood/config/announcements.d
# The example notebooks. Users never open these: each gets a copy of their own.
[ -r "$NOTEBOOKS/catalogue.tsv" ] || { echo "Cannot read $NOTEBOOKS/catalogue.tsv"; exit 1; }
install -d -o root -g root -m 755 /opt/hibu
stage_tree "$NOTEBOOKS" /opt/hibu/notebooks
# Our apps, for every user.
for app in $SYSTEM_APPS; do
    [ -r "$REPO/apps/$app/manifest.yml" ] || { echo "Cannot read $REPO/apps/$app"; exit 1; }
    stage_tree "$REPO/apps/$app" "/var/www/ood/apps/sys/$app"
done
place_trees

# The terminal on phones and tablets: a tap did not open the keyboard. This is the one place where a
# file of Open OnDemand's own package is changed (the terminal has no setting for it): one line is
# added to its page, loading our shell-touch.js from the branding folder. The line carries the file's
# checksum, so phones do not keep using an old copy. A package update puts the original page back;
# running this script again adds the line again.
SHELL_APP=/var/www/ood/apps/sys/shell
SHELL_PAGE="$SHELL_APP/views/index.hbs"
TOUCH_JS="$BRANDING/public/shell-touch.js"
if [ -f "$SHELL_PAGE" ] && [ ! -L "$SHELL_PAGE" ] && [ -r "$TOUCH_JS" ] && grep -q 'javascripts/ood_shell\.2\.js"></script>' "$SHELL_PAGE"; then
    TOUCH_SUM="$(sha256sum "$TOUCH_JS" | cut -c1-12)"
    grep -v 'hibu/shell-touch\.js' "$SHELL_PAGE" \
        | sed "/javascripts\/ood_shell\.2\.js\"><\/script>/a\\  <script src=\"/public/hibu/shell-touch.js?v=$TOUCH_SUM\"></script>" > "$STAGE/index.hbs"
    if cmp -s "$STAGE/index.hbs" "$SHELL_PAGE"; then
        echo "$SHELL_PAGE: unchanged"
    else
        mkdir -p "$BACKUPS$(dirname "$SHELL_PAGE")"
        cp -p "$SHELL_PAGE" "$BACKUPS$SHELL_PAGE"
        install -o root -g root -m 644 "$STAGE/index.hbs" "$SHELL_PAGE"
        echo "$SHELL_PAGE: keyboard on touch screens added (old copy in $BACKUPS)"
    fi
else
    echo "$SHELL_PAGE: not as expected, left alone (no keyboard on touch screens in the terminal)"
fi
# An earlier version of this script added the lines to the terminal's own script instead: taken out.
SHELL_JS="$SHELL_APP/public/javascripts/ood_shell.2.js"
if [ -f "$SHELL_JS" ] && [ ! -L "$SHELL_JS" ] && grep -q '^// HIBU-BEGIN$' "$SHELL_JS"; then
    sed '/^\/\/ HIBU-BEGIN$/,/^\/\/ HIBU-END$/d' "$SHELL_JS" > "$STAGE/ood_shell.js"
    install -o root -g root -m 644 "$STAGE/ood_shell.js" "$SHELL_JS"
    echo "$SHELL_JS: our lines removed (the file is the package's own again)"
fi

# The dashboard settings file goes in last, because it names the blocks and apps installed above.
# It must be a real file owned by root: the portal ignores settings files not owned by root.
if [ -L /etc/ood/config/ondemand.d/hibu.yml ]; then
    rm /etc/ood/config/ondemand.d/hibu.yml
    echo "/etc/ood/config/ondemand.d/hibu.yml: removed the old link"
fi
install_config "$BRANDING/ondemand.d/hibu.yml" /etc/ood/config/ondemand.d/hibu.yml 644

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
