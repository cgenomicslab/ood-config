# Comparing cell types across two species

An example comparison of the cell types of two species through one-to-one orthologues: summed
counts per cell type (pseudobulk), gene selection, normalisation and scaling within each species,
correlation of every cell type with every other, reciprocal best matches, and a threshold from
reshuffled genes. It is the centroid comparison of the lab's scCrossEvo / NeuroCompara work in
its simplest form.

| | |
|---|---|
| File | `cross-species-cell-types.ipynb` (Jupyter, VS Code; kernel **Python (analyses)**) |
| Example data | *Hydra vulgaris* AEP (Cazet et al. 2023, `aepAtlasNonDub.h5ad`, 29,339 cells, column `curatedIdent`) and *Nematostella vectensis* (Cole et al. 2024, GSE200198, 49,391 cells, column `Partition_ID`), with NeuroCompara's table of 3,176 one-to-one orthologues |
| Your own data | change the paths and label columns in the first code cell: two `.h5ad` files with raw counts and a cell-type column, and a table of gene pairs |
| Resources | 1 to 2 CPUs, under 1 GB (the atlases are read 5,000 cells at a time); under a minute for the example |
| Results | `results/` next to the notebook: `tables/` (correlation, best matches, genes used, pseudobulk per species, cells per type), `figures/heatmap.png` |
