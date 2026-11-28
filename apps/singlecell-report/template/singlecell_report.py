#!/usr/bin/env python3
"""Single-cell overview of one sample: quality control, clusters, UMAP, marker genes.

The standard Scanpy steps, with the usual defaults:
  1. read a Cell Ranger .h5 file or matrix folder, or an .h5ad file with raw counts;
  2. quality control: remove cells with fewer than --min-genes genes, genes seen in fewer than
     3 cells, and, if mitochondrial genes are recognised (names starting with MT- or mt-), cells
     with more than 20% of their counts from them;
  3. normalise each cell to 10,000 counts and log-transform; 2,000 highly variable genes;
     PCA; neighbour graph (15 neighbours, up to 30 components); UMAP; Leiden clusters;
  4. marker genes: each cluster against all other cells (Wilcoxon test).
It writes report.pdf, figures/*.png, tables/*.csv, results.h5ad and README.txt into the
results folder.

Run by script.sh in the portal; can also be run by hand:
  python singlecell_report.py --input sample.h5 --out results/ --status status.txt
"""
import argparse
import datetime
import getpass
import os
import platform
import socket
import sys
import traceback
from pathlib import Path

MAX_CELLS = 50000
MAX_FILE_GB = 2.0
MAX_MITO_PERCENT = 20
MIN_CELLS_PER_GENE = 3
N_TOP_GENES = 2000
SEED = 0


class Problem(Exception):
    """Something the user can fix (wrong file, too few cells). The message is shown on the card."""


def parse_args():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--input", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--status", required=True)
    p.add_argument("--min-genes", type=int, default=200)
    p.add_argument("--resolution", type=float, default=1.0)
    p.add_argument("--job-id", default="")
    return p.parse_args()


# ---------------------------------------------------------------------------------------------
# Reading

def read_input(path):
    """An AnnData with raw counts in X, and a sentence saying what was read."""
    import numpy as np
    import scanpy as sc

    path = Path(path)
    if path.is_dir():
        h5 = path / "filtered_feature_bc_matrix.h5"
        if h5.is_file():                     # a Cell Ranger "outs" folder
            path = h5
        elif (path / "filtered_feature_bc_matrix").is_dir():
            path = path / "filtered_feature_bc_matrix"
    if path.is_file() and path.stat().st_size > MAX_FILE_GB * 1e9:
        raise Problem(f"'{path.name}' is {path.stat().st_size / 1e9:.1f} GB; this example takes files up to "
                      f"{MAX_FILE_GB:.0f} GB (one sample). Ask the bioinformatics unit about larger data.")

    if path.is_dir():
        if not any((path / n).is_file() for n in ("matrix.mtx", "matrix.mtx.gz")):
            raise Problem(f"The folder '{path}' has no matrix.mtx(.gz). Choose the Cell Ranger "
                          "filtered_feature_bc_matrix folder or its .h5 file.")
        try:
            adata = sc.read_10x_mtx(path, var_names="gene_symbols", make_unique=True)
        except Exception as e:
            raise Problem(f"The folder '{path}' could not be read as a 10x matrix ({e}).")
        what = "a 10x matrix folder"
    elif path.suffix == ".h5":
        try:
            adata = sc.read_10x_h5(path)
        except Exception as e:
            raise Problem(f"'{path.name}' could not be read as a Cell Ranger .h5 matrix ({e}). "
                          "Use filtered_feature_bc_matrix.h5 from Cell Ranger.")
        what = "a Cell Ranger .h5 matrix"
    elif path.suffix == ".h5ad":
        try:
            adata = sc.read_h5ad(path)
        except Exception as e:
            raise Problem(f"'{path.name}' could not be read as an .h5ad file ({e}).")
        what = "an .h5ad file"
        if "counts" in adata.layers:
            adata.X = adata.layers["counts"]
            what += " (raw counts from its 'counts' layer)"
        adata = type(adata)(X=adata.X, obs=adata.obs[[]], var=adata.var[[]])   # counts only
    else:
        raise Problem(f"'{path.name}' is not a format this analysis reads. Choose a Cell Ranger "
                      "filtered_feature_bc_matrix.h5 file or folder, or an .h5ad file.")

    adata.var_names_make_unique()
    if adata.n_obs > MAX_CELLS:
        raise Problem(f"The sample has {adata.n_obs:,} cells; this example takes at most {MAX_CELLS:,}.")
    if adata.n_obs < 50:
        raise Problem(f"The sample has only {adata.n_obs} cells; at least 50 are needed.")

    # Raw counts are whole numbers. Normalised data would give wrong results without warning.
    x = adata.X[:2000]
    values = x.data if hasattr(x, "data") else np.asarray(x).ravel()
    if values.size and not np.allclose(values[:100000], np.round(values[:100000])):
        raise Problem("The values in this file are not whole numbers, so they are not raw counts "
                      "(they look normalised). This analysis needs raw counts, as Cell Ranger writes them.")
    return adata, what


# ---------------------------------------------------------------------------------------------
# Analysis

def analyse(adata, min_genes, resolution):
    import numpy as np
    import scanpy as sc

    notes = []
    adata.var["mt"] = adata.var_names.str.upper().str.startswith("MT-")
    has_mt = bool(adata.var["mt"].any())
    if not has_mt:
        notes.append("No mitochondrial genes recognised (names starting with MT-); no mitochondrial filter.")
    sc.pp.calculate_qc_metrics(adata, qc_vars=["mt"] if has_mt else [], percent_top=None,
                               log1p=False, inplace=True)
    qc_before = adata.obs[["n_genes_by_counts", "total_counts"] +
                          (["pct_counts_mt"] if has_mt else [])].copy()

    n0 = adata.n_obs
    sc.pp.filter_cells(adata, min_genes=min_genes)
    n_low = n0 - adata.n_obs
    n_mt = 0
    if has_mt:
        keep = adata.obs["pct_counts_mt"] <= MAX_MITO_PERCENT
        n_mt = int((~keep).sum())
        adata = adata[keep.values].copy()
    sc.pp.filter_genes(adata, min_cells=MIN_CELLS_PER_GENE)
    if adata.n_obs < 50:
        raise Problem(f"Only {adata.n_obs} cells are left after quality control (from {n0}). "
                      "Lower the minimum number of genes per cell, or check the input.")
    filtering = dict(cells_in=n0, removed_low_genes=n_low, removed_mito=n_mt,
                     cells_out=adata.n_obs, genes_out=adata.n_vars)

    adata.layers["counts"] = adata.X.copy()
    sc.pp.normalize_total(adata, target_sum=1e4)
    sc.pp.log1p(adata)
    n_hvg = min(N_TOP_GENES, adata.n_vars - 1)
    sc.pp.highly_variable_genes(adata, n_top_genes=n_hvg)

    # PCA on the scaled highly variable genes only (a small dense copy, not the whole matrix).
    hvg = adata[:, adata.var["highly_variable"]].copy()
    sc.pp.scale(hvg, max_value=10)
    n_pcs = int(min(50, hvg.n_obs - 1, hvg.n_vars - 1))
    sc.tl.pca(hvg, n_comps=n_pcs, random_state=SEED)
    adata.obsm["X_pca"] = hvg.obsm["X_pca"]
    adata.uns["pca"] = hvg.uns["pca"]
    del hvg

    sc.pp.neighbors(adata, n_neighbors=15, n_pcs=min(30, n_pcs), random_state=SEED)
    sc.tl.umap(adata, random_state=SEED)
    sc.tl.leiden(adata, resolution=resolution, key_added="cluster", flavor="igraph",
                 n_iterations=2, directed=False, random_state=SEED)
    # Clusters numbered from the largest.
    order = adata.obs["cluster"].value_counts().index
    rename = {old: str(i) for i, old in enumerate(order)}
    adata.obs["cluster"] = adata.obs["cluster"].map(rename).astype("category")
    adata.obs["cluster"] = adata.obs["cluster"].cat.reorder_categories(
        sorted(adata.obs["cluster"].cat.categories, key=int))

    if adata.obs["cluster"].nunique() > 1:
        sc.tl.rank_genes_groups(adata, groupby="cluster", method="wilcoxon", use_raw=False)
    else:
        notes.append("Only one cluster was found, so there are no marker genes. Try 'More, finer clusters'.")
    return adata, qc_before, filtering, notes, has_mt


# ---------------------------------------------------------------------------------------------
# Report

def text_page(pdf, title, lines):
    import matplotlib.pyplot as plt
    fig = plt.figure(figsize=(8.27, 11.69))
    fig.text(0.07, 0.95, title, fontsize=15, weight="bold", va="top")
    fig.text(0.07, 0.91, "\n".join(lines), fontsize=8.5, family="monospace", va="top")
    pdf.savefig(fig)
    plt.close(fig)


def qc_figure(qc, min_genes, has_mt):
    import matplotlib.pyplot as plt
    import numpy as np
    n = 3 if has_mt else 2
    fig, ax = plt.subplots(1, n, figsize=(11.69, 4.5))
    ax[0].hist(qc["n_genes_by_counts"], bins=100, color="steelblue")
    ax[0].axvline(min_genes, color="red", ls="--")
    ax[0].set(xlabel="genes detected per cell", ylabel="cells", title="genes per cell (red = minimum)")
    ax[1].hist(np.log10(qc["total_counts"] + 1), bins=100, color="steelblue")
    ax[1].set(xlabel="log10 counts per cell", title="counts per cell")
    if has_mt:
        ax[2].hist(qc["pct_counts_mt"], bins=100, color="steelblue")
        ax[2].axvline(MAX_MITO_PERCENT, color="red", ls="--")
        ax[2].set(xlabel="% counts from mitochondrial genes", title="mitochondrial (red = maximum)")
    fig.suptitle("Quality control, before filtering", weight="bold")
    fig.tight_layout()
    return fig


def umap_figure(adata):
    import matplotlib.pyplot as plt
    import scanpy as sc
    fig, ax = plt.subplots(1, 2, figsize=(11.69, 5.5))
    sc.pl.umap(adata, color="cluster", legend_loc="on data", ax=ax[0], show=False, title="clusters")
    sc.pl.umap(adata, color="n_genes_by_counts", ax=ax[1], show=False, title="genes per cell")
    fig.tight_layout()
    return fig


def sizes_figure(adata):
    import matplotlib.pyplot as plt
    counts = adata.obs["cluster"].value_counts().reindex(adata.obs["cluster"].cat.categories)
    fig, ax = plt.subplots(figsize=(11.69, 4))
    ax.bar(counts.index.astype(str), counts.values, color="steelblue")
    ax.set(xlabel="cluster", ylabel="cells", title="cells per cluster")
    fig.tight_layout()
    return fig


def dotplot_figure(adata):
    import matplotlib.pyplot as plt
    import scanpy as sc
    sc.pl.rank_genes_groups_dotplot(adata, n_genes=3, show=False)
    fig = plt.gcf()
    fig.set_size_inches(11.69, 6)
    return fig


def versions():
    import importlib.metadata as md
    out = {"python": platform.python_version()}
    for pkg in ("scanpy", "anndata", "numpy", "scipy", "pandas", "scikit-learn", "umap-learn",
                "igraph", "matplotlib"):
        try:
            out[pkg] = md.version(pkg)
        except md.PackageNotFoundError:
            out[pkg] = "not found"
    return out


def write_readme(out, args, started, what=None, filtering=None, n_clusters=None, notes=(), error=None):
    lines = [
        "Single-cell overview",
        "====================",
        "",
        f"Started:    {started:%Y-%m-%d %H:%M}",
        f"User:       {getpass.getuser()} on {socket.gethostname()}" + (f", Slurm job {args.job_id}" if args.job_id else ""),
        f"Input:      {args.input}" + (f" ({what})" if what else ""),
        f"Outcome:    {'FAILED: ' + error if error else 'finished'}",
        "",
        "Settings",
        f"  Minimum genes per cell:   {args.min_genes}",
        f"  Minimum cells per gene:   {MIN_CELLS_PER_GENE}",
        f"  Maximum mitochondrial %:  {MAX_MITO_PERCENT} (only if mitochondrial genes are recognised)",
        "  Normalisation:            10,000 counts per cell, log(1 + x)",
        f"  Highly variable genes:    {N_TOP_GENES} (Seurat method), scaled, PCA",
        "  Neighbours / UMAP:        15 neighbours, up to 30 principal components",
        f"  Clusters:                 Leiden, resolution {args.resolution}",
        "  Marker genes:             Wilcoxon test, each cluster against all other cells",
        f"  Random seed:              {SEED}",
        "",
        "Software",
    ]
    lines += [f"  {k}: {v}" for k, v in versions().items()]
    if filtering:
        lines += ["", "Cells",
                  f"  in the input:                         {filtering['cells_in']:,}",
                  f"  removed, too few genes:               {filtering['removed_low_genes']:,}",
                  f"  removed, too many mitochondrial reads: {filtering['removed_mito']:,}",
                  f"  analysed:                             {filtering['cells_out']:,} cells, {filtering['genes_out']:,} genes",
                  f"  clusters:                             {n_clusters}"]
    if notes:
        lines += ["", "Notes"] + [f"  {n}" for n in notes]
    lines += [
        "",
        "What is here",
        "  report.pdf               summary, quality control, UMAP, cluster sizes, marker genes",
        "  tables/cells.csv         one row per cell: cluster, UMAP position, quality measures",
        "  tables/cluster_sizes.csv cells per cluster",
        "  tables/markers.csv       top 50 marker genes per cluster, with scores and adjusted p-values",
        "  figures/                 the plots as PNG images",
        "  results.h5ad             the analysed data, to open in Jupyter (scanpy.read_h5ad)",
        "",
        "Clusters are groups of similar cells, not cell types: naming them needs the marker genes",
        "and knowledge of the organism.",
    ]
    (out / "README.txt").write_text("\n".join(lines) + "\n")


def run(args, out, started):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import pandas as pd
    import scanpy as sc
    from matplotlib.backends.backend_pdf import PdfPages

    sc.settings.n_jobs = max(1, int(os.environ.get("SLURM_CPUS_PER_TASK", "1")))
    sc.settings.verbosity = 2

    print("Reading", args.input, flush=True)
    adata, what = read_input(args.input)
    print(f"{adata.n_obs:,} cells x {adata.n_vars:,} genes ({what})", flush=True)
    adata, qc_before, filtering, notes, has_mt = analyse(adata, args.min_genes, args.resolution)
    n_clusters = adata.obs["cluster"].nunique()
    print(f"{filtering['cells_out']:,} cells after quality control, {n_clusters} clusters", flush=True)

    (out / "tables").mkdir(parents=True, exist_ok=True)
    (out / "figures").mkdir(exist_ok=True)
    cells = adata.obs[["cluster", "n_genes_by_counts", "total_counts"] + (["pct_counts_mt"] if has_mt else [])].copy()
    cells["umap_1"], cells["umap_2"] = adata.obsm["X_umap"][:, 0], adata.obsm["X_umap"][:, 1]
    cells.index.name = "barcode"
    cells.to_csv(out / "tables" / "cells.csv")
    sizes = adata.obs["cluster"].value_counts().reindex(adata.obs["cluster"].cat.categories)
    sizes.rename_axis("cluster").rename("cells").to_csv(out / "tables" / "cluster_sizes.csv")

    top_lines = []
    if "rank_genes_groups" in adata.uns:
        markers = sc.get.rank_genes_groups_df(adata, group=None)
        markers = markers.groupby("group", observed=True).head(50)
        markers.to_csv(out / "tables" / "markers.csv", index=False)
        for g, df in markers.groupby("group", observed=True):
            top_lines.append(f"  cluster {g:>3} ({sizes[g]:>6,} cells): " + ", ".join(df["names"].head(6)))

    summary = [f"Input:    {args.input}", f"          ({what})", f"Date:     {started:%Y-%m-%d %H:%M}", "",
               f"Cells in the input:        {filtering['cells_in']:,}",
               f"Removed, too few genes:    {filtering['removed_low_genes']:,}  (minimum {args.min_genes})",
               f"Removed, mitochondrial:    {filtering['removed_mito']:,}" + ("" if has_mt else "  (no mitochondrial genes recognised)"),
               f"Analysed:                  {filtering['cells_out']:,} cells, {filtering['genes_out']:,} genes",
               f"Clusters:                  {n_clusters}  (Leiden, resolution {args.resolution})", ""]
    if top_lines:
        summary += ["Top marker genes per cluster (cluster vs all other cells):"] + top_lines + [""]
    summary += notes + ["", "Clusters are groups of similar cells, not cell types."]

    with PdfPages(out / "report.pdf") as pdf:
        text_page(pdf, "Single-cell overview", summary)
        figures = [("qc", lambda: qc_figure(qc_before, args.min_genes, has_mt)),
                   ("umap", lambda: umap_figure(adata)),
                   ("cluster_sizes", lambda: sizes_figure(adata))]
        if "rank_genes_groups" in adata.uns:
            figures.append(("markers_dotplot", lambda: dotplot_figure(adata)))
        for name, make in figures:
            fig = make()
            fig.savefig(out / "figures" / f"{name}.png", dpi=110, bbox_inches="tight")
            pdf.savefig(fig, bbox_inches="tight")
            plt.close(fig)

    del adata.layers["counts"]   # the counts are in the input; keep the file small
    adata.write_h5ad(out / "results.h5ad", compression="gzip")
    write_readme(out, args, started, what, filtering, n_clusters, notes)


def main():
    args = parse_args()
    out, status = Path(args.out), Path(args.status)
    started = datetime.datetime.now()
    out.mkdir(parents=True, exist_ok=True)
    try:
        if args.min_genes < 0:
            raise Problem("The minimum number of genes per cell cannot be negative.")
        run(args, out, started)
    except Problem as e:
        print(f"PROBLEM: {e}", flush=True)
        status.write_text(f"FAILED\n{e}\n")
        write_readme(out, args, started, error=str(e))
        return 2
    except MemoryError:
        msg = "The sample needs more memory than this example has (4 GB). Ask the bioinformatics unit."
        status.write_text(f"FAILED\n{msg}\n")
        return 1
    except ImportError as e:
        traceback.print_exc()
        msg = (f"The analysis software on this machine is incomplete ({e}). "
               "Please tell the portal administrators.")
        status.write_text(f"FAILED\n{msg}\n")
        return 1
    except Exception:
        traceback.print_exc()
        msg = ("The analysis stopped because of an unexpected error. The technical log has the details; "
               "please send it to the portal administrators.")
        status.write_text(f"FAILED\n{msg}\n")
        try:
            write_readme(out, args, started, error="unexpected error, see the technical log")
        except Exception:
            pass
        return 1
    status.write_text("OK\n")
    print(f"Report: {out / 'report.pdf'}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
