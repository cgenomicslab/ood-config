# Flow cytometry: gating one FCS file

An example analysis of one `.fcs` file in R with `flowCore`: compensation, transformation
(logicle or arcsinh), debris, single cells, a positive/negative cut-off per marker, marker
combinations and a summary table. The method follows notebook 02 of the lab's `flow` repository;
the density dips are computed in base R instead of `openCyto`, so only `flowCore` is needed.

| | |
|---|---|
| Files | `flow-cytometry.ipynb` (Jupyter, VS Code; kernel **R (flow)**) and `flow-cytometry.qmd` (RStudio), the same content |
| Example data | `/opt/hibu/examples/flow/sample.fcs`: dendritic cells, CD1a / CD83 / CD11b, FACSCanto II, 50,000 events |
| Your own data | change `fcs_file` in the first code cell |
| Resources | 1 CPU, under 1 GB, a few seconds |
| Results | `results/` next to the notebook: `tables/gate_counts.csv`, `marker_cutoffs.csv`, `phenotypes.csv`, `figures/*.png`, `session_info.txt` |

The `.qmd` file is generated from the `.ipynb`; edit the notebook, then run
`../tools/ipynb-to-qmd.sh flow-cytometry.ipynb`.
