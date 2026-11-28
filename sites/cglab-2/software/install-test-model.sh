#!/usr/bin/env bash
# Install a free test model on cglab-2: a small open AI model served on this machine's CPU, so that the
# agents (OpenCode, Qwen Code) can be tried without any account. It is slow and only for testing.
#
# Run as root:   sudo bash install-test-model.sh
# Remove:        sudo bash install-test-model.sh uninstall     (keeps the model file; says how to delete it)
# It can be run again; what is already there and correct is kept.
#
# What it downloads (about 3.1 GB):
#   llama.cpp build b12774 (release v1.1.0), CPU build for Ubuntu x64      23 MB   github.com/ggml-org/llama.cpp
#   Qwen3.5-4B, 4-bit (Q4_K_M), text only, Apache-2.0 licence            3.0 GB   huggingface.co/ggml-org/Qwen3.5-4B-GGUF
#   Both are checked against the sha256 written below.
#
# What it adds to the system:
#   /opt/llama.cpp/b12774/                    the llama.cpp programs (llama-server, llama-bench, ...)
#   /opt/llama.cpp/current                    link to the version in use
#   /var/lib/hibu-model/Qwen3.5-4B-Q4_K_M.gguf the model, read-only
#   /etc/systemd/system/hibu-model.service    the server, enabled at boot
# No user account is created (systemd gives the server a temporary one), no packages are installed, nothing
# else is changed. The server listens on 127.0.0.1:9931 only, has no network access beyond this machine, and is
# kept to 4 CPUs (the E-cores 12-15), 7 GB of memory and no swap. It unloads the model after 15 minutes
# without requests and loads it again (about half a minute) on the next one.
#
# Every user of this machine can use it (localhost, no key). Requests are handled one at a time.

set -euo pipefail

LLAMA_BUILD="b12774"
LLAMA_URL="https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_BUILD}/llama-${LLAMA_BUILD}-bin-ubuntu-x64.tar.gz"
LLAMA_SHA256="ab5837cca2317cfb7ecb5f85b550934e7355cd9df74cdde6e106581457034dbb"
MODEL_REPO="ggml-org/Qwen3.5-4B-GGUF"
MODEL_REV="8d43d974efc48399cb58957ad49c8b26bf5a109c"
MODEL_FILE="Qwen3.5-4B-Q4_K_M.gguf"
MODEL_URL="https://huggingface.co/${MODEL_REPO}/resolve/${MODEL_REV}/${MODEL_FILE}"
MODEL_SHA256="217002fa8008ef4fc6d548353a3aebef055a96e6ff8e0e2c0953ef8254a89c14"
MODEL_BYTES=3032091584
# The name agents use for it (site.conf [model] model = ...).
MODEL_ALIAS="qwen3.5-4b"

# Limits. CTX is the context in tokens (the agent's working memory): 65536, which OpenCode asks for, needs
# about 6.5 GB; 32768 would need about 5 GB (then MEM_MAX=6G is enough). CPUS 12-15 are the slower E-cores, which leaves the P-cores to people;
# "2,4,6,8" would be one thread on each of four P-cores, about twice as fast.
PORT=9931
CTX=65536
PARALLEL=1
THREADS=4
CPUS="12-15"
MEM_MAX="7G"
PROMPT_CACHE_MB=512
IDLE_SECONDS=900

OPT=/opt/llama.cpp
DATA=/var/lib/hibu-model
UNIT=/etc/systemd/system/hibu-model.service

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }

if [ "${1:-}" = "uninstall" ]; then
    systemctl disable --now hibu-model.service 2>/dev/null || true
    [ -f "$UNIT" ] && mv "$UNIT" "$UNIT.removed-$(date +%Y%m%d-%H%M%S)" && echo "$UNIT: moved aside"
    systemctl daemon-reload
    rm -f "$OPT/current"
    [ -d "$OPT/$LLAMA_BUILD" ] && rm -rf "$OPT/$LLAMA_BUILD" && echo "$OPT/$LLAMA_BUILD: removed"
    rmdir "$OPT" 2>/dev/null || true
    echo "The model file is kept. To delete it as well:  sudo rm -r $DATA"
    echo "Set enabled = no in the [model] section of site.conf, so the portal stops offering it."
    exit 0
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Not on a busy or short machine: the model needs about 6.5 GB once loaded.
avail_gb=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1048576 ))
# (Not asked when the model is already running: its own memory is then counted as in use.)
if [ "$avail_gb" -lt 8 ] && [ "${FORCE:-}" != "1" ] && ! systemctl is-active --quiet hibu-model.service; then
    echo "Only $avail_gb GB of memory is available now; the model needs about 6.5 GB."
    echo "Run again when the machine is quieter, or with FORCE=1 to go ahead."
    exit 1
fi
free_disk_gb=$(( $(df --output=avail -k /var/lib | tail -1) / 1048576 ))
[ -f "$DATA/$MODEL_FILE" ] || [ "$free_disk_gb" -ge 5 ] || { echo "Less than 5 GB free on /var/lib."; exit 1; }

echo "== 1/4 llama.cpp $LLAMA_BUILD"
if [ -x "$OPT/$LLAMA_BUILD/llama-server" ]; then
    echo "$OPT/$LLAMA_BUILD already exists, keeping it."
else
    wget -q -O "$WORK/llama.tar.gz" "$LLAMA_URL"
    echo "$LLAMA_SHA256  $WORK/llama.tar.gz" | sha256sum -c --quiet
    mkdir "$WORK/llama"
    tar -xzf "$WORK/llama.tar.gz" -C "$WORK/llama" --no-same-owner
    # The programs and their libraries are in one folder of the archive; take that folder.
    server="$(find "$WORK/llama" -type f -name llama-server | head -1)"
    [ -n "$server" ] || { echo "llama-server is not in the archive."; exit 1; }
    install -d -m 755 "$OPT"
    # Copied under a temporary name and renamed, so an interrupted run leaves nothing half-installed.
    rm -rf "$OPT/$LLAMA_BUILD" "$OPT/.$LLAMA_BUILD.tmp"
    cp -a "$(dirname "$server")" "$OPT/.$LLAMA_BUILD.tmp"
    chown -R root:root "$OPT/.$LLAMA_BUILD.tmp"
    chmod -R go-w "$OPT/.$LLAMA_BUILD.tmp"
    mv "$OPT/.$LLAMA_BUILD.tmp" "$OPT/$LLAMA_BUILD"
fi
ln -sfn "$OPT/$LLAMA_BUILD" "$OPT/current"
missing="$(ldd "$OPT/current/llama-server" 2>&1 | grep 'not found' || true)"
if [ -n "$missing" ] || [ ! -x "$OPT/current/llama-server" ]; then
    echo "$missing"
    echo "llama-server is not there or is missing the libraries above."; exit 1
fi

echo "== 2/4 Model $MODEL_FILE (3.0 GB)"
install -d -o root -g root -m 755 "$DATA"
if [ -f "$DATA/$MODEL_FILE" ] && [ "$(stat -c %s "$DATA/$MODEL_FILE")" = "$MODEL_BYTES" ]; then
    echo "$DATA/$MODEL_FILE already exists, keeping it."
else
    # Downloaded next to its final place, so a broken download never replaces a good file.
    nice -n 10 wget -q --show-progress -c -O "$DATA/$MODEL_FILE.part" "$MODEL_URL"
    echo "$MODEL_SHA256  $DATA/$MODEL_FILE.part" | nice -n 10 sha256sum -c --quiet \
        || { echo "The download is damaged. Delete $DATA/$MODEL_FILE.part and run again."; exit 1; }
    chmod 644 "$DATA/$MODEL_FILE.part"
    mv "$DATA/$MODEL_FILE.part" "$DATA/$MODEL_FILE"
fi

echo "== 3/4 Service hibu-model"
cat > "$WORK/hibu-model.service" << EOL
# Installed by install-test-model.sh. Change the script and run it again rather than editing this.
[Unit]
Description=HIBU free test model ($MODEL_ALIAS on llama.cpp $LLAMA_BUILD, CPU, localhost only)
After=network.target

[Service]
Type=simple
ExecStart=$OPT/current/llama-server --offline \\
    --model $DATA/$MODEL_FILE --alias $MODEL_ALIAS \\
    --host 127.0.0.1 --port $PORT \\
    --ctx-size $CTX --parallel $PARALLEL --threads $THREADS --threads-batch $THREADS --threads-http 2 \\
    --jinja --reasoning off --cache-ram $PROMPT_CACHE_MB \\
    --sleep-idle-seconds $IDLE_SECONDS --no-webui
# A user that exists only while the server runs; it can read the model and nothing in /home.
DynamicUser=yes
Environment=HOME=/tmp
PrivateTmp=yes
PrivateDevices=yes
ProtectSystem=strict
ProtectHome=yes
NoNewPrivileges=yes
# Only this machine can talk to it, and it can talk to nothing else.
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
IPAddressDeny=any
IPAddressAllow=localhost
# What it may use. People, jobs and agent sessions come first.
AllowedCPUs=$CPUS
CPUQuota=$((THREADS * 100))%
CPUWeight=20
Nice=10
IOWeight=20
MemoryMax=$MEM_MAX
MemorySwapMax=0
TasksMax=64
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
EOL
changed=no
if [ -f "$UNIT" ] && cmp -s "$WORK/hibu-model.service" "$UNIT"; then
    echo "$UNIT unchanged."
else
    if [ -f "$UNIT" ]; then
        cp -a "$UNIT" "$UNIT.bak-$STAMP"
        echo "$UNIT: old copy saved as $UNIT.bak-$STAMP"
    fi
    install -o root -g root -m 644 "$WORK/hibu-model.service" "$UNIT"
    changed=yes
fi
systemctl daemon-reload
systemctl enable hibu-model.service
if [ "$changed" = yes ]; then systemctl restart hibu-model.service; else systemctl start hibu-model.service; fi

echo "== 4/4 Check"
echo "llama.cpp:  $("$OPT/current/llama-server" --version 2>&1 | grep -m1 -i version)"
echo "service:    $(systemctl is-active hibu-model.service), $(grep -E '^(AllowedCPUs|CPUQuota|MemoryMax)=' "$UNIT" | tr '\n' ' ')"
echo -n "loading:    "
for _ in $(seq 1 120); do
    if curl -sf "http://127.0.0.1:$PORT/health" >/dev/null; then echo "ready"; break; fi
    sleep 2
done
curl -sf "http://127.0.0.1:$PORT/health" >/dev/null || { echo "not ready after 4 minutes; see: journalctl -u hibu-model"; exit 1; }
echo "listening:  $(ss -ltnH "sport = :$PORT" | awk '{print $4}' | tr '\n' ' ')"
echo "models:     $(curl -s "http://127.0.0.1:$PORT/v1/models" | python3 -c 'import json,sys; print(", ".join(m["id"] for m in json.load(sys.stdin)["data"]))')"
echo "test:       one short question, this takes a little while on 4 CPUs..."
curl -s "http://127.0.0.1:$PORT/v1/chat/completions" -H 'Content-Type: application/json' \
    -d "{\"model\": \"$MODEL_ALIAS\", \"max_tokens\": 40, \"messages\": [{\"role\": \"user\", \"content\": \"In one sentence: what does the Linux command ls do?\"}]}" \
    -w '\n%{time_total}\n' > "$WORK/reply"
python3 - "$WORK/reply" << 'EOL'
import json, sys
body, seconds = open(sys.argv[1]).read().rsplit("\n", 2)[:2]
r = json.loads(body)
t = r.get("timings", {})
print("answer:    ", r["choices"][0]["message"]["content"].strip().replace("\n", " ")[:200])
print(f"time:        {float(seconds):.1f} s in total; prompt {t.get('prompt_n', '?')} tokens at "
      f"{t.get('prompt_per_second', 0):.1f}/s, answer {t.get('predicted_n', '?')} tokens at {t.get('predicted_per_second', 0):.1f}/s")
EOL
echo "memory:     $(systemctl show -p MemoryCurrent --value hibu-model.service | awk '{printf "%.1f GB in use now", $1/1e9}')"
echo
echo "The test model is running at http://127.0.0.1:$PORT/v1 as \"$MODEL_ALIAS\"."
echo "The portal offers it as \"Free test model\" on the AI agent page while enabled = yes in the [model]"
echo "section of /etc/hibu/site.conf (from sites/cglab-2/agents/site.conf, installed by install-software.sh)."
echo "Speed on these CPUs, measured once:  sudo -u nobody nice -n 10 taskset -c $CPUS $OPT/current/llama-bench -m $DATA/$MODEL_FILE -t $THREADS"
