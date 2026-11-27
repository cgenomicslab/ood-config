#!/usr/bin/env bash
# Install the software the interactive apps need on cglab-2.
# Run as root:   sudo bash install-software.sh
# It can be run again; each part is skipped if already installed.
#
# What it installs:
#   A. Shared conda          Miniforge in /opt/conda, with two environments:
#                              /opt/conda/envs/jupyter      JupyterLab for the Jupyter app
#                              /opt/conda/envs/websockify   web bridge for remote desktops
#   B. Containers            Apptainer (from its GitHub release), and one JupyterLab image:
#                              /opt/containers/jupyter-minimal.sif
#   C. Remote desktop        the XFCE desktop, TurboVNC (in /opt/TurboVNC) and ncat
#   D. VS Code               code-server, the VS Code editor served to a browser
#   E. Agents                three AI agent programs for the terminal, installed for everyone with npm:
#                              claude (Claude Code), codex (OpenAI Codex), qwen (Qwen Code)
#                            and our cluster tool, as /usr/local/bin/hibu.
#                            No accounts or keys are set up: each user logs in to an agent with their
#                            own account the first time they start it.
#
# Notes:
#   - Nothing existing is replaced: /opt/conda, /opt/TurboVNC, Apptainer and code-server are not on the
#     machine. (The desktop VS Code already installed here is a different program and is not touched.)
#   - Installing XFCE adds an "Xfce Session" choice to this computer's login screen. The default
#     session of existing users does not change.
#   - Downloads are about 1.5 GB in total and the script takes several minutes.

set -euo pipefail

MINIFORGE_URL="https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh"
APPTAINER_DEB_URL="https://github.com/apptainer/apptainer/releases/download/v1.5.5/apptainer_1.5.5_amd64.deb"
TURBOVNC_DEB_URL="https://github.com/TurboVNC/turbovnc/releases/download/3.3.2/turbovnc_3.3.2_amd64.deb"
CODE_SERVER_DEB_URL="https://github.com/coder/code-server/releases/download/v4.146.0/code-server_4.146.0_amd64.deb"
JUPYTER_IMAGE="docker://quay.io/jupyter/minimal-notebook:latest"
JUPYTER_SIF="/opt/containers/jupyter-minimal.sif"

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
[ "$(hostname -s)" = "cglab-2" ] || { echo "This script is written for cglab-2, not $(hostname -s)."; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export DEBIAN_FRONTEND=noninteractive

echo "== A. Shared conda"
if [ -x /opt/conda/bin/conda ]; then
    echo "/opt/conda already exists, keeping it."
else
    wget -q -O "$WORK/miniforge.sh" "$MINIFORGE_URL"
    bash "$WORK/miniforge.sh" -b -p /opt/conda
fi
if [ -x /opt/conda/envs/jupyter/bin/jupyter-lab ]; then
    echo "Environment jupyter already exists, keeping it."
else
    nice -n 10 /opt/conda/bin/conda create -y -q --prefix /opt/conda/envs/jupyter python=3.12 jupyterlab ipykernel
fi
if [ -x /opt/conda/envs/websockify/bin/websockify ]; then
    echo "Environment websockify already exists, keeping it."
else
    nice -n 10 /opt/conda/bin/conda create -y -q --prefix /opt/conda/envs/websockify python=3.12 pip numpy
    /opt/conda/envs/websockify/bin/pip install -q 'websockify>=0.13.0'
fi

echo "== B. Containers"
if command -v apptainer >/dev/null 2>&1; then
    echo "Apptainer already installed, keeping it."
else
    wget -q -O "$WORK/apptainer.deb" "$APPTAINER_DEB_URL"
    apt-get install -y "$WORK/apptainer.deb"
fi
if [ -s "$JUPYTER_SIF" ]; then
    echo "$JUPYTER_SIF already exists, keeping it."
else
    install -d -m 755 /opt/containers
    nice -n 10 apptainer pull "$JUPYTER_SIF" "$JUPYTER_IMAGE"
    chmod 644 "$JUPYTER_SIF"
fi

echo "== C. Remote desktop"
apt-get install -y xfce4 xfce4-terminal dbus-x11 ncat
if [ -x /opt/TurboVNC/bin/vncserver ]; then
    echo "TurboVNC already installed, keeping it."
else
    wget -q -O "$WORK/turbovnc.deb" "$TURBOVNC_DEB_URL"
    apt-get install -y "$WORK/turbovnc.deb"
fi

echo "== D. VS Code"
if command -v code-server >/dev/null 2>&1; then
    echo "code-server already installed, keeping it."
else
    wget -q -O "$WORK/code-server.deb" "$CODE_SERVER_DEB_URL"
    apt-get install -y "$WORK/code-server.deb"
fi

echo "== E. Agents"
# Installed system-wide from the npm registry, latest versions. Run again to update them.
npm install --global --no-audit --no-fund @anthropic-ai/claude-code @openai/codex @qwen-code/qwen-code
# Our cluster tool: a link into this repository (copy it on a production site).
HIBU="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/tools/hibu"
[ -x "$HIBU" ] || { echo "Cannot find $HIBU"; exit 1; }
ln -sfn "$HIBU" /usr/local/bin/hibu

echo
echo "== Check"
echo "conda:       $(/opt/conda/bin/conda --version 2>&1)"
echo "jupyterlab:  $(/opt/conda/envs/jupyter/bin/jupyter-lab --version 2>&1)"
echo "websockify:  $(/opt/conda/envs/websockify/bin/websockify --version 2>&1 | head -1)"
echo "apptainer:   $(apptainer --version 2>&1)"
echo "image:       $(ls -lh "$JUPYTER_SIF" 2>&1 | awk '{print $5, $9}')"
echo "in image:    $(apptainer exec "$JUPYTER_SIF" jupyter-lab --version 2>&1 | tail -1)"
echo "turbovnc:    $(/opt/TurboVNC/bin/vncserver -version 2>&1 | head -1)"
echo "xfce:        $(command -v xfce4-session || echo missing)"
echo "ncat:        $(command -v ncat || echo missing)"
echo "code-server: $(code-server --version 2>&1 | head -1)"
echo "claude:      $(claude --version 2>&1 | head -1)   ($(command -v claude))"
echo "codex:       $(codex --version 2>&1 | head -1)"
echo "qwen:        $(qwen --version 2>&1 | head -1)"
echo "hibu:        $(hibu --version 2>&1 | head -1)   ($(readlink -f /usr/local/bin/hibu))"
echo
echo "Software installed."
