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
#                            the Jupyter kernels "Python (analyses)" and "R (flow)" in
#                            /usr/local/share/jupyter/kernels, for the example notebooks,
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
#   F. Reports               Quarto (with its own Pandoc and Typst; no LaTeX), unpacked as
#                            /opt/quarto-<version> and linked as /opt/quarto, and the report
#                            style in /opt/hibu/report, for "hibu report" (140 MB to download).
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
QUARTO_VERSION="1.11.9"
QUARTO_URL="https://github.com/quarto-dev/quarto-cli/releases/download/v${QUARTO_VERSION}/quarto-${QUARTO_VERSION}-linux-amd64.tar.gz"
# From quarto-1.11.9-checksums.txt of the same release (checked 2026-11-28).
QUARTO_SHA256="9d037baa3b38ffac7217edca1d2e53760b0fab4d5749220740a32056e03a1530"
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
# Shared R environment for the flow cytometry notebook (notebooks/flow-cytometry).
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
    echo "WARNING: could not create the flow-r environment; the flow cytometry notebook will not run."
fi

# Shared Python environment for the two single-cell notebooks (notebooks/single-cell-basics,
# notebooks/cross-species-cell-types).
if [ -x /opt/conda/envs/analyses/bin/python ]; then
    echo "Environment analyses already exists, keeping it."
elif nice -n 10 /opt/conda/bin/conda create -y -q --prefix /opt/conda/envs/analyses \
        --override-channels -c conda-forge -c bioconda \
        python=3.12 scanpy=1.11.5 anndata=0.12 h5py python-igraph umap-learn numpy scipy pandas matplotlib; then
    /opt/conda/envs/analyses/bin/python -I -c 'import scanpy, anndata, h5py, igraph; print("scanpy", scanpy.__version__, "anndata", anndata.__version__)' \
        || echo "WARNING: analyses was created but scanpy does not import."
else
    echo "WARNING: could not create the analyses environment; the single-cell notebooks will not run."
fi

# Kernels for the example notebooks: the two shared environments, as kernels of every JupyterLab on
# this machine (the lab one, a user's own, the container, which is given this folder) and of VS Code.
# /usr/local/share/jupyter/kernels is one of Jupyter's standard places, so nothing has to be set.
# Each kernel starts its environment's interpreter by full path; nothing is activated.
# Packages checked on anaconda.org (linux-64/noarch), 2026-11-28:
#   conda-forge/ipykernel    7.4.0   noarch, python >=3.11
#   conda-forge/r-irkernel   1.3.2   noarch, build r45h785f33e_3 (r-base >=4.5,<4.6)
#   conda-forge/r-rmarkdown  2.32    noarch, build r45hacb3a79_0   (to knit the R notebook in RStudio)
#   conda-forge/r-knitr      1.52    noarch, build r45hacb3a79_0
if /opt/conda/envs/analyses/bin/python -I -c 'import ipykernel' 2>/dev/null; then
    echo "ipykernel already in analyses, keeping it."
else
    nice -n 10 /opt/conda/bin/conda install -y -q --prefix /opt/conda/envs/analyses \
        --override-channels -c conda-forge -c bioconda ipykernel \
        || echo "WARNING: could not add ipykernel to analyses; its Jupyter kernel will not start."
fi
if /opt/conda/envs/flow-r/bin/Rscript --vanilla -e 'library(IRkernel); library(rmarkdown)' >/dev/null 2>&1; then
    echo "IRkernel and rmarkdown already in flow-r, keeping them."
else
    nice -n 10 /opt/conda/bin/conda install -y -q --prefix /opt/conda/envs/flow-r \
        --override-channels -c conda-forge -c bioconda r-irkernel r-rmarkdown r-knitr \
        || echo "WARNING: could not add IRkernel/rmarkdown to flow-r; its Jupyter kernel will not start."
    /opt/conda/envs/flow-r/bin/Rscript --vanilla -e 'library(flowCore); library(IRkernel); library(rmarkdown)' >/dev/null \
        || echo "WARNING: flow-r no longer loads flowCore, IRkernel or rmarkdown."
fi
KERNELS_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/kernels"
for k in analyses flow-r; do
    [ -f "$KERNELS_SRC/$k/kernel.json" ] && [ ! -L "$KERNELS_SRC/$k/kernel.json" ] \
        || { echo "Cannot read $KERNELS_SRC/$k/kernel.json"; exit 1; }
    install -d -o root -g root -m 755 "/usr/local/share/jupyter/kernels/$k"
    install -o root -g root -m 644 "$KERNELS_SRC/$k/kernel.json" "/usr/local/share/jupyter/kernels/$k/kernel.json"
done
# Two more packages for the single-cell notebook: scikit-image (Scrublet's automatic threshold), and
# pynndescent below 0.7, because 0.7 returns a matrix type that scanpy 1.11.5's neighbour search
# cannot read (it fails on datasets above about 8,000 cells).
if /opt/conda/envs/analyses/bin/python -I -c 'import skimage, pynndescent, sys; sys.exit(0 if tuple(int(x) for x in pynndescent.__version__.split(".")[:2]) < (0, 7) else 1)' 2>/dev/null; then
    echo "scikit-image and pynndescent < 0.7 already in analyses, keeping them."
else
    nice -n 10 /opt/conda/bin/conda install -y -q --prefix /opt/conda/envs/analyses \
        --override-channels -c conda-forge -c bioconda scikit-image 'pynndescent<0.7' \
        || echo "WARNING: could not add scikit-image / pin pynndescent in analyses; the notebook works around both."
fi

# The example file of the flow cytometry notebook, from the lab's public repository, in a folder only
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

# The example data of the single-cell notebook (notebooks/single-cell-basics): "PBMC 3k" from
# 10x Genomics (3k PBMCs from a Healthy Donor, Cell Ranger 1.1.0, hg19; licence CC BY 4.0), the
# dataset of the Scanpy and Seurat tutorials, in a folder only root can write to.
# Checked 2026-11-28: 7,621,991 bytes, sha256 below.
PBMC3K_URL="https://cf.10xgenomics.com/samples/cell-exp/1.1.0/pbmc3k/pbmc3k_filtered_gene_bc_matrices.tar.gz"
PBMC3K_SHA256="847d6ebd9a1ec9a768f2be7e40ca42cbfe75ebeb6d76a4c24167041699dc28b5"
PBMC3K_DIR=/opt/hibu/examples/single-cell/pbmc3k/filtered_gene_bc_matrices/hg19
if [ -s "$PBMC3K_DIR/matrix.mtx" ]; then
    echo "$PBMC3K_DIR already exists, keeping it."
else
    wget -q -O "$WORK/pbmc3k.tar.gz" "$PBMC3K_URL" \
        && echo "$PBMC3K_SHA256  $WORK/pbmc3k.tar.gz" | sha256sum -c --quiet \
        && mkdir "$WORK/pbmc3k" \
        && tar -xzf "$WORK/pbmc3k.tar.gz" -C "$WORK/pbmc3k" --no-same-owner \
        && [ -z "$(find "$WORK/pbmc3k" -type l)" ] \
        && install -d -m 755 "$PBMC3K_DIR" \
        && install -m 644 "$WORK/pbmc3k/filtered_gene_bc_matrices/hg19/matrix.mtx" \
                          "$WORK/pbmc3k/filtered_gene_bc_matrices/hg19/genes.tsv" \
                          "$WORK/pbmc3k/filtered_gene_bc_matrices/hg19/barcodes.tsv" "$PBMC3K_DIR/" \
        || echo "WARNING: could not install the PBMC 3k example data; the single-cell notebook will not find its input."
fi

cat > "$WORK/hibu-conda.sh" << 'EOL'
# Installed by install-software.sh: the shared conda of this machine (/opt/conda).
# Shared environments: jupyter, bio, analyses, flow-r. Use: conda activate bio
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
apt-get install -y xfce4 xfce4-terminal dbus-x11 ncat tmux git unzip openssh-client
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

echo "== F. Reports"
# Quarto turns a notebook into a PDF (through Typst, which comes inside Quarto) and into one HTML file.
# The release archive is unpacked as it is, into a folder of its own; a newer version goes next to it
# and /opt/quarto is pointed at it. About 140 MB to download, 420 MB on disk.
if [ -x "/opt/quarto-${QUARTO_VERSION}/bin/quarto" ]; then
    echo "Quarto ${QUARTO_VERSION} already installed, keeping it."
elif wget -q -O "$WORK/quarto.tar.gz" "$QUARTO_URL" \
        && echo "$QUARTO_SHA256  $WORK/quarto.tar.gz" | sha256sum -c --quiet - \
        && mkdir -p "$WORK/quarto" && tar -C "$WORK/quarto" -xzf "$WORK/quarto.tar.gz" \
        && [ -x "$WORK/quarto/quarto-${QUARTO_VERSION}/bin/quarto" ]; then
    rm -rf "/opt/quarto-${QUARTO_VERSION}"      # a folder left by an interrupted run
    chown -R root:root "$WORK/quarto/quarto-${QUARTO_VERSION}"
    chmod -R go-w "$WORK/quarto/quarto-${QUARTO_VERSION}"
    mv "$WORK/quarto/quarto-${QUARTO_VERSION}" "/opt/quarto-${QUARTO_VERSION}"
else
    echo "WARNING: Quarto could not be installed (download or checksum failed); hibu report will say so. The rest continues."
fi
if [ -x "/opt/quarto-${QUARTO_VERSION}/bin/quarto" ]; then
    if [ -L /opt/quarto ] || [ ! -e /opt/quarto ]; then
        ln -sfn "/opt/quarto-${QUARTO_VERSION}" /opt/quarto
    else
        echo "WARNING: /opt/quarto exists and is not a link (another Quarto install?); left alone. hibu report will not find Quarto."
    fi
    ln -sfn /opt/quarto/bin/quarto /usr/local/bin/quarto
fi
# The report style (A4, fonts, tables that fit the page), read by hibu report.
REPORT_SRC="$(cd "$SITE/../.." && pwd)/tools/report"
install -d -o root -g root -m 755 /opt/hibu/report
install_copy "$REPORT_SRC/report.yml" /opt/hibu/report/report.yml 644
install_copy "$REPORT_SRC/report-header.typ" /opt/hibu/report/report-header.typ 644

echo
echo "== Check"
echo "conda:       $(/opt/conda/bin/conda --version 2>&1)"
echo "jupyterlab:  $(/opt/conda/envs/jupyter/bin/jupyter-lab --version 2>&1)"
echo "bio env:     $(/opt/conda/envs/bio/bin/samtools --version 2>&1 | head -1)"
echo "kernels:     $(/opt/conda/envs/jupyter/bin/jupyter kernelspec list 2>&1 | tail -n +2 | awk '{print $1}' | tr '\n' ' ')"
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
echo "quarto:      $(/opt/quarto/bin/quarto --version 2>&1 | head -1)"
echo "hibu:        $(hibu --version 2>&1 | head -1)   ($(stat -c "%U %a" /usr/local/bin/hibu), settings in /etc/hibu)"
echo
echo "Software installed."
