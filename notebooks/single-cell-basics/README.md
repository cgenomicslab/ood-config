# Single-cell RNA-seq: from counts to clusters and marker genes

An example first analysis of one single-cell sample with Scanpy: quality control, doublets,
normalisation (log or Pearson residuals), variable genes, PCA, neighbour graph, UMAP, Leiden
clusters at several resolutions with a seed-stability check, marker genes, and tentative cluster
names from known PBMC markers.

| | |
|---|---|
| File | `single-cell-basics.ipynb` (Jupyter, VS Code; kernel **Python (analyses)**) |
| Example data | "PBMC 3k" from 10x Genomics (3k PBMCs from a Healthy Donor; Chromium v1, Cell Ranger 1.1, hg19; CC BY 4.0), the dataset of the Scanpy and Seurat tutorials: `/opt/hibu/examples/single-cell/pbmc3k/filtered_gene_bc_matrices/hg19/`. 2,700 cells, 2,638 after QC, 9 clusters at resolution 1.0 |
| Second example | *Dictyostelium discoideum* AX4, 0 h (Katoh-Kurasawa et al. 2026, GEO GSE305468), commented out in the first cell: a check of what changes on another organism |
| Your own data | change `input_file` in the first code cell: a Cell Ranger `.h5`, a matrix folder (new `features.tsv.gz` or old `genes.tsv` layout), or an `.h5ad` with raw counts; one sample |
| Resources | 4 CPUs, 4 GB; under a minute and about 1.1 GB for the example (the first run in a new environment also compiles numba code) |
| Results | `results/` next to the notebook: `tables/` (cells, cluster sizes, cluster labels, markers, QC summary, resolutions), `figures/*.png`, `analysed.h5ad` (about 20 MB) |
