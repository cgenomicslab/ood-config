#!/usr/bin/env python3
"""Compare the cell types of two species through their one-to-one orthologues.

The method is the centroid comparison of the lab's scCrossEvo / NeuroCompara pipelines, in its
simplest form:
  1. for each atlas, sum the raw counts of each cell type (pseudobulk), over cells with at least
     200 counts and cell types with at least 30 such cells;
  2. keep the one-to-one orthologue pairs found in both atlases, and of those the genes detected
     in at least half of the cell types in both species;
  3. in each species separately: counts per 10,000 (over the shared genes), log(1 + x), then
     each gene standardised across that species' cell types (z-score);
  4. Pearson correlation of every cell type of A with every cell type of B over those genes;
     best matches in both directions; a threshold from 200 random reshufflings of the genes.
It reads the atlases in slices, so memory stays low. It writes report.pdf, figures/*.png,
tables/*.csv and README.txt into the results folder.

Run by script.sh in the portal; can also be run by hand:
  python species_compare.py --a A.h5ad --label-a cell_type --b B.h5ad --label-b cell_type \
      --orthologs pairs.csv --out results/ --status status.txt
"""
import argparse
import datetime
import getpass
import platform
import socket
import sys
import traceback
from pathlib import Path

MIN_COUNTS_PER_CELL = 200    # NeuroCompara config.yaml
MIN_CELLS_PER_TYPE = 30      # NeuroCompara config.yaml
MIN_DETECTED_FRACTION = 0.5  # scCrossEvo 03_pipeline, "well detected"
MAX_TYPES = 300
N_SHUFFLES = 200
CHUNK = 5000
SEED = 0


class Problem(Exception):
    """Something the user can fix (wrong column, gene names that do not match)."""


def parse_args():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--a", required=True)
    p.add_argument("--label-a", required=True)
    p.add_argument("--b", required=True)
    p.add_argument("--label-b", required=True)
    p.add_argument("--orthologs", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--status", required=True)
    p.add_argument("--job-id", default="")
    return p.parse_args()


# ---------------------------------------------------------------------------------------------
# Reading an atlas without loading all of it

def anndata_readers():
    try:
        from anndata.io import read_elem, sparse_dataset          # anndata >= 0.11
    except ImportError:
        from anndata.experimental import read_elem, sparse_dataset  # anndata 0.10
    return read_elem, sparse_dataset


class Atlas:
    """Gene names, cell-type labels and a sliced view of the counts of one .h5ad file."""

    def __init__(self, path, label):
        import h5py
        import numpy as np
        read_elem, sparse_dataset = anndata_readers()
        self.path, self.name = Path(path), Path(path).stem
        try:
            self.h5 = h5py.File(path, "r")
        except Exception as e:
            raise Problem(f"'{self.path.name}' could not be opened as an .h5ad file ({e}).")
        f = self.h5
        if "obs" not in f or "var" not in f or "X" not in f:
            raise Problem(f"'{self.path.name}' does not look like an .h5ad file (no obs / var / X).")

        columns = [k for k in f["obs"].keys() if not k.startswith("_")]
        if label not in f["obs"]:
            raise Problem(f"'{self.path.name}' has no column '{label}'. Its columns are: "
                          f"{', '.join(columns[:60])}{' ...' if len(columns) > 60 else ''}.")
        labels = np.asarray(read_elem(f["obs"][label])).astype(str)
        var = f["var"]
        index_key = var.attrs.get("_index", "_index")
        self.genes = np.asarray(read_elem(var[index_key])).astype(str)

        # Raw counts: a 'counts' layer if there is one, else the saved raw matrix when it has the
        # same genes as X, else X.
        self.source = "X"
        elem = f["X"]
        if "layers" in f and "counts" in f["layers"]:
            elem, self.source = f["layers"]["counts"], "layers/counts"
        elif "raw" in f and "X" in f["raw"] and "var" in f["raw"]:
            raw_var = f["raw"]["var"]
            raw_genes = np.asarray(read_elem(raw_var[raw_var.attrs.get("_index", "_index")])).astype(str)
            if len(raw_genes) == len(self.genes) and (raw_genes == self.genes).all():
                elem, self.source = f["raw"]["X"], "raw/X"
        if isinstance(elem, h5py.Dataset):
            self.matrix, self.kind = elem, "dense"
        else:
            self.matrix = sparse_dataset(elem)
            self.kind = "csc" if elem.attrs.get("encoding-type", "") == "csc_matrix" else "csr"
        self.n_cells, self.n_genes = len(labels), len(self.genes)
        if self.matrix.shape != (self.n_cells, self.n_genes):
            raise Problem(f"'{self.path.name}': the matrix shape does not match the cell and gene tables.")

        missing = np.isin(labels, ["nan", "None", "", "NA", "<NA>"])
        self.types, self.codes = np.unique(np.where(missing, "", labels), return_inverse=True)
        if len(self.types) > MAX_TYPES:
            raise Problem(f"The column '{label}' of '{self.path.name}' has {len(self.types)} different values; "
                          "that looks like a per-cell column, not cell types. Choose the cell-type column.")
        self.label = label

    def slices(self, axis):
        """(start, stop, scipy/numpy block) over cells (axis 0) or genes (axis 1)."""
        n = self.n_cells if axis == 0 else self.n_genes
        for start in range(0, n, CHUNK):
            stop = min(start + CHUNK, n)
            block = self.matrix[start:stop] if axis == 0 else self.matrix[:, start:stop]
            yield start, stop, block

    def pseudobulk(self, gene_index):
        """Summed counts per cell type (types x genes in gene_index), with the cell filter."""
        import numpy as np
        import scipy.sparse as sp

        def whole_numbers(block):
            v = block.data[:10000] if sp.issparse(block) else np.asarray(block).ravel()[:10000]
            return bool(np.allclose(v, np.round(v)))

        def dense(m):
            return np.asarray(m.todense()) if sp.issparse(m) else np.asarray(m)

        # Counts per cell over all genes, and whether the values are whole numbers.
        totals = np.zeros(self.n_cells)
        integers = True
        for start, stop, block in self.slices(axis=1 if self.kind == "csc" else 0):
            if self.kind == "csc":
                totals += np.asarray(block.sum(axis=1)).ravel()
            else:
                totals[start:stop] = np.asarray(block.sum(axis=1)).ravel()
            integers &= whole_numbers(block)
        keep = (totals >= MIN_COUNTS_PER_CELL) & (self.types[self.codes] != "")
        self.cells_kept = int(keep.sum())
        self.integers = integers

        n_types = len(self.types)
        onehot = sp.csr_matrix((keep.astype(float), (self.codes, np.arange(self.n_cells))),
                               shape=(n_types, self.n_cells))
        pb = np.zeros((n_types, len(gene_index)))
        if self.kind == "csc":
            # Read only the genes needed, in sorted order, slice by slice.
            order = np.argsort(gene_index)
            sorted_idx = gene_index[order]
            for start, stop, block in self.slices(axis=1):
                sel = (sorted_idx >= start) & (sorted_idx < stop)
                if sel.any():
                    sub = block[:, sorted_idx[sel] - start]
                    pb[:, order[sel]] = dense(onehot @ sub)
        else:
            for start, stop, block in self.slices(axis=0):
                sub = block[:, gene_index] if sp.issparse(block) else np.asarray(block)[:, gene_index]
                pb += dense(onehot[:, start:stop] @ sub)

        cells_per_type = np.bincount(self.codes[keep], minlength=n_types)
        ok = (cells_per_type >= MIN_CELLS_PER_TYPE) & (self.types != "")
        self.dropped_types = [(t, int(c)) for t, c, o in zip(self.types, cells_per_type, ok) if not o and t]
        self.cells_per_type = dict(zip(self.types[ok], cells_per_type[ok].tolist()))
        if ok.sum() < 2:
            raise Problem(f"'{self.path.name}': fewer than two cell types in '{self.label}' have at least "
                          f"{MIN_CELLS_PER_TYPE} cells with {MIN_COUNTS_PER_CELL}+ counts.")
        return pb[ok], list(self.types[ok])


# ---------------------------------------------------------------------------------------------
# Orthologues

def read_pairs(path, genes_a, genes_b):
    """One-to-one pairs (A gene, B gene) present in both atlases, and notes on what was done."""
    import pandas as pd
    notes = []
    try:
        table = pd.read_csv(path, sep=None, engine="python", dtype=str)
    except Exception as e:
        raise Problem(f"The orthologue table '{Path(path).name}' could not be read ({e}).")
    if {"gene_a", "gene_b"} <= set(table.columns):
        pairs = table[["gene_a", "gene_b"]]
    elif table.shape[1] >= 2:
        pairs = table.iloc[:, :2]
        notes.append(f"Orthologue table: columns '{table.columns[0]}' (species A) and '{table.columns[1]}' (species B) used.")
    else:
        raise Problem("The orthologue table needs at least two columns: species A gene, species B gene.")
    pairs = pairs.dropna()
    pairs.columns = ["a", "b"]
    pairs = pairs.apply(lambda c: c.str.strip())

    set_a, set_b = set(genes_a), set(genes_b)
    frac = lambda col, s: pairs[col].isin(s).mean() if len(pairs) else 0.0
    if frac("a", set_a) < 0.2 and frac("b", set_b) < 0.2 and frac("a", set_b) >= 0.2 and frac("b", set_a) >= 0.2:
        pairs = pairs.rename(columns={"a": "b", "b": "a"})
        notes.append("The orthologue table lists species B first; its columns were swapped.")
    if frac("a", set_a) < 0.2 or frac("b", set_b) < 0.2:
        raise Problem("The gene names in the orthologue table do not match the gene names in the atlases "
                      f"(table: {', '.join(pairs['a'].head(3))} / {', '.join(pairs['b'].head(3))}; "
                      f"atlas A: {', '.join(list(genes_a)[:3])}; atlas B: {', '.join(list(genes_b)[:3])}).")

    n_rows = len(pairs)
    pairs = pairs[~pairs["a"].duplicated(keep=False) & ~pairs["b"].duplicated(keep=False)]
    if len(pairs) < n_rows:
        notes.append(f"{n_rows - len(pairs)} rows left out: their gene appears in more than one row (not one-to-one).")
    pairs = pairs[pairs["a"].isin(set_a) & pairs["b"].isin(set_b)].reset_index(drop=True)
    if len(pairs) < 100:
        raise Problem(f"Only {len(pairs)} one-to-one pairs are found in both atlases; at least 100 are needed.")
    return pairs, notes


# ---------------------------------------------------------------------------------------------
# Comparison

def zscored(pb):
    """log(1 + counts per 10,000) per cell type, then each gene standardised across cell types
    (after zscored() in scCrossEvo 03_pipeline). pb: types x genes."""
    import numpy as np
    totals = pb.sum(axis=1, keepdims=True)
    totals[totals == 0] = 1
    cp = np.log1p(pb / totals * 1e4)
    sd = cp.std(axis=0, ddof=1)
    sd[sd == 0] = 1
    return (cp - cp.mean(axis=0)) / sd


def correlate(za, zb):
    """Pearson correlation of every row of za with every row of zb (types x genes)."""
    import numpy as np
    n = za.shape[0]
    return np.corrcoef(za, zb)[:n, n:]


def compare(pb_a, pb_b):
    import numpy as np
    detected = ((pb_a > 0).mean(axis=0) >= MIN_DETECTED_FRACTION) & ((pb_b > 0).mean(axis=0) >= MIN_DETECTED_FRACTION)
    if detected.sum() < 50:
        raise Problem(f"Only {int(detected.sum())} orthologues are detected in at least half of the cell types "
                      "of both species; at least 50 are needed.")
    za, zb = zscored(pb_a[:, detected]), zscored(pb_b[:, detected])
    r = correlate(za, zb)
    rng = np.random.default_rng(SEED)
    null = np.concatenate([correlate(za, zb[:, rng.permutation(zb.shape[1])]).ravel() for _ in range(N_SHUFFLES)])
    threshold = float(np.quantile(np.abs(null), 0.99))
    return r, detected, threshold


# ---------------------------------------------------------------------------------------------
# Report

def heatmap_figure(r, types_a, types_b, best_both, name_a, name_b, threshold):
    import matplotlib.pyplot as plt
    import numpy as np
    rows = np.argsort(np.argmax(r, axis=1), kind="stable")     # A types ordered by their best B match
    cols = np.arange(r.shape[1])
    m = r[np.ix_(rows, cols)]
    lim = float(np.nanmax(np.abs(m))) or 1.0
    h = min(30, 2 + 0.22 * len(rows))
    w = min(30, 3 + 0.22 * len(cols))
    fig, ax = plt.subplots(figsize=(max(w, 8), max(h, 6)))
    im = ax.imshow(m, cmap="RdBu_r", vmin=-lim, vmax=lim, aspect="auto")
    fs = 8 if max(len(rows), len(cols)) <= 40 else 6
    ax.set_xticks(range(len(cols)), [types_b[j] for j in cols], rotation=90, fontsize=fs)
    ax.set_yticks(range(len(rows)), [types_a[i] for i in rows], fontsize=fs)
    pos = {i: k for k, i in enumerate(rows)}
    for i, j in best_both:
        ax.plot(j, pos[i], marker="o", color="black", ms=4)
    ax.set(xlabel=f"B: {name_b}", ylabel=f"A: {name_a}",
           title="Correlation of cell types over one-to-one orthologues\n"
                 f"dot = best match in both directions; |r| above {threshold:.2f} is beyond 99% of reshuffled genes")
    fig.colorbar(im, ax=ax, shrink=0.6, label="Pearson r")
    fig.tight_layout()
    return fig


def text_page(pdf, title, lines):
    import matplotlib.pyplot as plt
    per_page = 95
    for start in range(0, max(len(lines), 1), per_page):
        fig = plt.figure(figsize=(8.27, 11.69))
        fig.text(0.07, 0.95, title + (" (continued)" if start else ""), fontsize=15, weight="bold", va="top")
        fig.text(0.07, 0.91, "\n".join(lines[start:start + per_page]), fontsize=7.5, family="monospace", va="top")
        pdf.savefig(fig)
        plt.close(fig)


def versions():
    import importlib.metadata as md
    out = {"python": platform.python_version()}
    for pkg in ("anndata", "h5py", "numpy", "scipy", "pandas", "matplotlib"):
        try:
            out[pkg] = md.version(pkg)
        except md.PackageNotFoundError:
            out[pkg] = "not found"
    return out


def write_readme(out, args, started, atlases=(), n_pairs=None, n_genes=None, threshold=None, notes=(), error=None):
    lines = [
        "Cell types compared across species",
        "==================================",
        "",
        f"Started:    {started:%Y-%m-%d %H:%M}",
        f"User:       {getpass.getuser()} on {socket.gethostname()}" + (f", Slurm job {args.job_id}" if args.job_id else ""),
        f"Species A:  {args.a}  (cell types: {args.label_a})",
        f"Species B:  {args.b}  (cell types: {args.label_b})",
        f"Orthologues: {args.orthologs}",
        f"Outcome:    {'FAILED: ' + error if error else 'finished'}",
        "",
        "Method (after scCrossEvo / NeuroCompara, github.com/cgenomicslab)",
        f"  cells with at least {MIN_COUNTS_PER_CELL} counts; cell types with at least {MIN_CELLS_PER_TYPE} such cells",
        "  raw counts summed per cell type (pseudobulk)",
        f"  one-to-one orthologues detected in at least {MIN_DETECTED_FRACTION:.0%} of the cell types of both species",
        "  per species: counts per 10,000 over those genes, log(1 + x), each gene z-scored across cell types",
        "  Pearson correlation of every A cell type with every B cell type",
        f"  threshold: 99th percentile of |r| over {N_SHUFFLES} reshufflings of the genes (seed {SEED})",
        "",
        "Software",
    ]
    lines += [f"  {k}: {v}" for k, v in versions().items()]
    for tag, a in atlases:
        lines += ["", f"Atlas {tag}: {a.path.name}",
                  f"  {a.n_cells:,} cells, {a.n_genes:,} genes, counts from {a.source}",
                  f"  {a.cells_kept:,} cells kept, {len(a.cells_per_type)} cell types compared"]
        if not a.integers:
            lines.append("  WARNING: the values are not whole numbers, so they may not be raw counts.")
        if a.dropped_types:
            lines.append("  left out (too few cells): " + ", ".join(f"{t} ({c})" for t, c in a.dropped_types))
    if n_pairs is not None:
        lines += ["", f"One-to-one pairs in both atlases: {n_pairs:,}; used after the detection filter: {n_genes:,}"]
    if threshold is not None:
        lines.append(f"Correlation threshold (99% of reshuffled genes): {threshold:.3f}")
    if notes:
        lines += ["", "Notes"] + [f"  {n}" for n in notes]
    lines += [
        "",
        "What is here",
        "  report.pdf                    summary, heatmap, best matches",
        "  tables/correlation.csv        r for every pair of cell types (rows A, columns B)",
        "  tables/best_matches.csv       best B match for each A type and back, with r",
        "  tables/genes_used.csv         the orthologue pairs the comparison is based on",
        "  tables/pseudobulk_A.csv, _B.csv  summed counts per cell type for those genes",
        "  figures/heatmap.png",
        "",
        "A high correlation means two cell types use the shared genes in a similar way relative to the",
        "other cell types of their own species. It suggests correspondence; it is not proof of homology.",
    ]
    (out / "README.txt").write_text("\n".join(lines) + "\n")


def run(args, out, started, state):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import numpy as np
    import pandas as pd
    from matplotlib.backends.backend_pdf import PdfPages

    print("Opening the atlases", flush=True)
    a = Atlas(args.a, args.label_a)
    b = Atlas(args.b, args.label_b)
    print(f"A: {a.n_cells:,} cells x {a.n_genes:,} genes ({a.kind}); B: {b.n_cells:,} x {b.n_genes:,} ({b.kind})", flush=True)
    pairs, notes = read_pairs(args.orthologs, a.genes, b.genes)
    state["notes"] = notes
    print(f"{len(pairs):,} one-to-one pairs in both atlases", flush=True)

    index_a = pd.Index(a.genes).get_indexer(pairs["a"])
    index_b = pd.Index(b.genes).get_indexer(pairs["b"])
    print("Summing counts per cell type, A", flush=True)
    pb_a, types_a = a.pseudobulk(index_a)
    print("Summing counts per cell type, B", flush=True)
    pb_b, types_b = b.pseudobulk(index_b)
    state["atlases"] = [("A", a), ("B", b)]
    for tag, atlas in state["atlases"]:
        if not atlas.integers:
            notes.append(f"Atlas {tag}: the values are not whole numbers, so they may not be raw counts; "
                         "the comparison is then approximate.")

    r, detected, threshold = compare(pb_a, pb_b)
    best_b, best_a = r.argmax(axis=1), r.argmax(axis=0)
    best_both = [(i, int(best_b[i])) for i in range(len(types_a)) if best_a[best_b[i]] == i]

    (out / "tables").mkdir(parents=True, exist_ok=True)
    (out / "figures").mkdir(exist_ok=True)
    pd.DataFrame(r, index=types_a, columns=types_b).round(4).to_csv(out / "tables" / "correlation.csv")
    rows = []
    for i, t in enumerate(types_a):
        j = int(best_b[i])
        rows.append({"direction": "A to B", "cell_type": t, "best_match": types_b[j], "r": round(float(r[i, j]), 4),
                     "best_in_both_directions": best_a[j] == i, "above_threshold": bool(r[i, j] > threshold)})
    for j, t in enumerate(types_b):
        i = int(best_a[j])
        rows.append({"direction": "B to A", "cell_type": t, "best_match": types_a[i], "r": round(float(r[i, j]), 4),
                     "best_in_both_directions": best_b[i] == j, "above_threshold": bool(r[i, j] > threshold)})
    best = pd.DataFrame(rows)
    best.to_csv(out / "tables" / "best_matches.csv", index=False)
    pairs[detected].rename(columns={"a": "gene_a", "b": "gene_b"}).to_csv(out / "tables" / "genes_used.csv", index=False)
    pd.DataFrame(pb_a[:, detected], index=types_a, columns=pairs["a"][detected]).to_csv(out / "tables" / "pseudobulk_A.csv")
    pd.DataFrame(pb_b[:, detected], index=types_b, columns=pairs["b"][detected]).to_csv(out / "tables" / "pseudobulk_B.csv")

    summary = [f"A: {a.path.name}  ({len(types_a)} cell types from '{args.label_a}', {a.cells_kept:,} cells)",
               f"B: {b.path.name}  ({len(types_b)} cell types from '{args.label_b}', {b.cells_kept:,} cells)",
               f"Orthologues: {Path(args.orthologs).name}",
               f"  {len(pairs):,} one-to-one pairs in both atlases; {int(detected.sum()):,} detected widely enough to use",
               f"Threshold: |r| > {threshold:.2f} is beyond 99% of {N_SHUFFLES} gene reshufflings", ""]
    summary += [f"Best matches in both directions ({len(best_both)}):"]
    for i, j in sorted(best_both, key=lambda p: -r[p]):
        flag = "" if r[i, j] > threshold else "   (below threshold)"
        summary.append(f"  {types_a[i][:34]:<34}  <->  {types_b[j][:34]:<34} r = {r[i, j]:5.2f}{flag}")
    summary += [""] + notes + ["", "Correlation suggests correspondence between cell types; it is not proof of homology."]

    with PdfPages(out / "report.pdf") as pdf:
        text_page(pdf, "Cell types compared across species", summary)
        fig = heatmap_figure(r, types_a, types_b, best_both, a.name, b.name, threshold)
        fig.savefig(out / "figures" / "heatmap.png", dpi=110)
        pdf.savefig(fig)
        plt.close(fig)
        lines = [f"{'A cell type':<34} {'best match in B':<34} {'r':>6}  both"]
        for row in rows[:len(types_a)]:
            lines.append(f"{row['cell_type'][:34]:<34} {row['best_match'][:34]:<34} {row['r']:6.2f}  "
                         f"{'yes' if row['best_in_both_directions'] else ''}")
        lines += ["", f"{'B cell type':<34} {'best match in A':<34} {'r':>6}  both"]
        for row in rows[len(types_a):]:
            lines.append(f"{row['cell_type'][:34]:<34} {row['best_match'][:34]:<34} {row['r']:6.2f}  "
                         f"{'yes' if row['best_in_both_directions'] else ''}")
        text_page(pdf, "Best matches", lines)
    write_readme(out, args, started, state["atlases"], len(pairs), int(detected.sum()), threshold, notes)


def main():
    args = parse_args()
    out, status = Path(args.out), Path(args.status)
    started = datetime.datetime.now()
    out.mkdir(parents=True, exist_ok=True)
    state = {"atlases": [], "notes": []}
    try:
        run(args, out, started, state)
    except Problem as e:
        print(f"PROBLEM: {e}", flush=True)
        status.write_text(f"FAILED\n{e}\n")
        write_readme(out, args, started, notes=state["notes"], error=str(e))
        return 2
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
