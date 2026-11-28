#!/usr/bin/env bash
# Install the software the interactive apps need on cglab-2.
# Run as root:   sudo bash install-software.sh
# It can be run again; each part is skipped if already installed.
#
# What it installs:
#   A. Shared conda          Miniforge in /opt/conda, with these environments:
#                              /opt/conda/envs/jupyter      JupyterLab for the Jupyter app
#                              /opt/conda/envs/websockify   web bridge for remote desktops
#                              /opt/conda/envs/bio          everyday command-line tools (samtools, bcftools,
#                                                           bedtools, seqkit, FastQC, MultiQC)
#                              /opt/conda/envs/flow-r       R with flowCore, for the flow cytometry example
#                              /opt/conda/envs/analyses     Python with Scanpy, for the single-cell examples
#                            the flow example file in /opt/hibu/examples,
#                            and /etc/profile.d/hibu-conda.sh, which makes "conda" known in login shells.
#   B. Containers            Apptainer (from its GitHub release), and two images:
#                              /opt/containers/jupyter-minimal.sif    JupyterLab
#                              /opt/containers/rocker-rstudio-4.sif   RStudio Server
#   C. Remote desktop        the XFCE desktop, TurboVNC (in /opt/TurboVNC) and ncat
#   D. VS Code               code-server, the VS Code editor served to a browser
#   E. Agents                four AI agent programs for the terminal, installed for everyone with npm:
#                              claude (Claude Code), codex (OpenAI Codex), qwen (Qwen Code), opencode (OpenCode)
#                            and our cluster tool, copied to /usr/local/bin/hibu, with this
#                            machine's settings in /etc/hibu (limits, rules for agents, site.conf with
#                            the help address and storage places, the reference data list).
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
RSTUDIO_IMAGE="docker://rocker/rstudio:4"
RSTUDIO_SIF="/opt/containers/rocker-rstudio-4.sif"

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

# A shared environment with everyday command-line tools, for terminals, notebooks and agents:
#   conda activate bio
# /etc/profile.d makes the "conda" command known in every login shell; it activates nothing.
if [ -x /opt/conda/envs/bio/bin/samtools ]; then
    echo "Environment bio already exists, keeping it."
else
    # A failure here must not stop the rest of this script.
    nice -n 10 /opt/conda/bin/conda create -y -q --prefix /opt/conda/envs/bio \
        --override-channels -c conda-forge -c bioconda \
        python=3.12 samtools bcftools bedtools seqkit fastqc multiqc \
        || echo "WARNING: the bio environment could not be created; the rest continues. Run this script again later."
fi
# Shared R environment for the flow cytometry example (apps/flow-report). The job calls
# /opt/conda/envs/flow-r/bin/Rscript by its full path. Only flowCore beyond base R.
# Versions checked on anaconda.org (linux-64), 2026-11-28: flowCore 2.24.0 needs R >=4.5,<4.6.
# Package lists with comments: software/analyses/*.yml.
if [ -x /opt/conda/envs/flow-r/bin/Rscript ]; then
    echo "Environment flow-r already exists, keeping it."
elif nice -n 10 /opt/conda/bin/conda create -y -q --prefix /opt/conda/envs/flow-r \
        --override-channels -c conda-forge -c bioconda \
        r-base=4.5 bioconductor-flowcore=2.24.0; then
    /opt/conda/envs/flow-r/bin/Rscript --vanilla -e 'library(flowCore); cat("flowCore", as.character(packageVersion("flowCore")), "\n")' \
        || echo "WARNING: flow-r was created but flowCore does not load."
else
    echo "WARNING: could not create the flow-r environment; the flow cytometry app will not run."
fi

# Shared Python environment for the two single-cell examples (apps/singlecell-report,
# apps/species-compare). The jobs call /opt/conda/envs/analyses/bin/python by its full path.
if [ -x /opt/conda/envs/analyses/bin/python ]; then
    echo "Environment analyses already exists, keeping it."
elif nice -n 10 /opt/conda/bin/conda create -y -q --prefix /opt/conda/envs/analyses \
        --override-channels -c conda-forge -c bioconda \
        python=3.12 scanpy=1.11.5 anndata=0.12 h5py python-igraph umap-learn numpy scipy pandas matplotlib; then
    /opt/conda/envs/analyses/bin/python -I -c 'import scanpy, anndata, h5py, igraph; print("scanpy", scanpy.__version__, "anndata", anndata.__version__)' \
        || echo "WARNING: analyses was created but scanpy does not import."
else
    echo "WARNING: could not create the analyses environment; the single-cell apps will not run."
fi

# The example file of the flow cytometry app, from the lab's public repository, in a folder only
# root can write to.
if [ -s /opt/hibu/examples/flow/sample.fcs ]; then
    echo "/opt/hibu/examples/flow/sample.fcs already exists, keeping it."
else
    git clone -q --depth 1 https://github.com/cgenomicslab/flow "$WORK/flow" \
        && [ -f "$WORK/flow/data/sample.fcs" ] && [ ! -L "$WORK/flow/data/sample.fcs" ] \
        && install -d -m 755 /opt/hibu/examples/flow \
        && install -m 644 "$WORK/flow/data/sample.fcs" /opt/hibu/examples/flow/sample.fcs \
        || echo "WARNING: could not install the flow example file."
fi

cat > "$WORK/hibu-conda.sh" << 'EOL'
# Installed by install-software.sh: the shared conda of this machine (/opt/conda).
# Shared environments: jupyter, bio. Use: conda activate bio
[ -r /opt/conda/etc/profile.d/conda.sh ] && . /opt/conda/etc/profile.d/conda.sh
EOL
install -o root -g root -m 644 "$WORK/hibu-conda.sh" /etc/profile.d/hibu-conda.sh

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
# The images are pulled from their registry into a folder only root can write to, never copied
# from a shared folder: a session runs whatever is in the image.
if [ -s "$RSTUDIO_SIF" ]; then
    echo "$RSTUDIO_SIF already exists, keeping it."
else
    install -d -m 755 /opt/containers
    nice -n 10 apptainer pull "$RSTUDIO_SIF" "$RSTUDIO_IMAGE"
    chmod 644 "$RSTUDIO_SIF"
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
npm install --global --no-audit --no-fund @anthropic-ai/claude-code @openai/codex @qwen-code/qwen-code opencode-ai
# Our cluster tool and this machine's limits and rules: copied, owned by root. Run again after
# changing tools/hibu or sites/cglab-2/agents/.
SITE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HIBU="$(cd "$SITE/../.." && pwd)/tools/hibu"
[ -x "$HIBU" ] || { echo "Cannot find $HIBU"; exit 1; }
STAMP="$(date +%Y%m%d-%H%M%S)"
install_copy() {   # install_copy <source file> <destination> <mode>; a copy that differs is kept as .bak-<date-time>
    local src="$1" dst="$2" mode="$3"
    [ -f "$src" ] && [ ! -L "$src" ] || { echo "$src is not a plain file"; exit 1; }
    if [ -L "$dst" ]; then
        rm "$dst"
    elif [ -e "$dst" ] && ! cmp -s "$src" "$dst"; then
        cp -a "$dst" "$dst.bak-$STAMP"
        echo "$dst: old copy saved as $dst.bak-$STAMP"
    fi
    install -o root -g root -m "$mode" "$src" "$dst"
}
install -d -m 755 /etc/hibu
install_copy "$HIBU" /usr/local/bin/hibu 755
install_copy "$SITE/agents/limits.conf" /etc/hibu/limits.conf 644
install_copy "$SITE/agents/rules.md" /etc/hibu/rules.md 644
install_copy "$SITE/agents/site.conf" /etc/hibu/site.conf 644
install_copy "$SITE/agents/reference.tsv" /etc/hibu/reference.tsv 644

echo
echo "== Check"
echo "conda:       $(/opt/conda/bin/conda --version 2>&1)"
echo "jupyterlab:  $(/opt/conda/envs/jupyter/bin/jupyter-lab --version 2>&1)"
echo "bio env:     $(/opt/conda/envs/bio/bin/samtools --version 2>&1 | head -1)"
echo "websockify:  $(/opt/conda/envs/websockify/bin/websockify --version 2>&1 | head -1)"
echo "apptainer:   $(apptainer --version 2>&1)"
echo "image:       $(ls -lh "$JUPYTER_SIF" 2>&1 | awk '{print $5, $9}')"
echo "image:       $(ls -lh "$RSTUDIO_SIF" 2>&1 | awk '{print $5, $9}')"
echo "in image:    $(apptainer exec "$JUPYTER_SIF" jupyter-lab --version 2>&1 | tail -1)"
echo "turbovnc:    $(/opt/TurboVNC/bin/vncserver -version 2>&1 | head -1)"
echo "xfce:        $(command -v xfce4-session || echo missing)"
echo "ncat:        $(command -v ncat || echo missing)"
echo "code-server: $(code-server --version 2>&1 | head -1)"
echo "claude:      $(claude --version 2>&1 | head -1)   ($(command -v claude))"
echo "codex:       $(codex --version 2>&1 | head -1)"
echo "qwen:        $(qwen --version 2>&1 | head -1)"
echo "opencode:    $(opencode --version 2>&1 | head -1)"
echo "hibu:        $(hibu --version 2>&1 | head -1)   ($(stat -c "%U %a" /usr/local/bin/hibu), settings in /etc/hibu)"
echo
echo "Software installed."
