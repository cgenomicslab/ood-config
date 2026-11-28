# Example analysis notebooks

Notebooks that users of the portal open in Jupyter, VS Code or (for R) RStudio, copy to their own
folder and adapt. They are examples of a full analysis with its decisions in view, not pipelines:
every step that involves a choice shows the choice, says what the alternatives are, and how to tell
from the output whether the choice was sensible.

| folder | language, kernel | what it does |
|---|---|---|
| `flow-cytometry/` | R, `flow-r` | one `.fcs` file: compensation, transformation, debris, single cells, marker cut-offs |
| `single-cell-basics/` | Python, `analyses` | one scRNA-seq sample: QC, doublets, normalisation, PCA, UMAP, clusters, markers |
| `cross-species-cell-types/` | Python, `analyses` | cell types of two species compared through one-to-one orthologues |

`catalogue.tsv` lists them for the portal page (one line per notebook; the first line explains the
columns). `tools/ipynb-to-qmd.sh` makes the RStudio copy of an R notebook.

## Style

New notebooks, from the bioinformatics unit or a facility, should follow the same pattern, so that
users find their way around any of them.

1. **One cell for inputs, at the top.** A code cell marked
   `# ── INPUTS: change these to use your own data ──` with the input paths (shared example data by
   default) and `out_dir = "results"`, a folder created next to the notebook. Switching to one's own
   data means editing this cell only. No paths into anyone's home folder.
2. **One idea per section.** A numbered heading; two to four plain sentences saying what the step
   does and why; the code; the figure or table it produces; one or two sentences on how to read it
   and what would look wrong.
3. **Every decision visible.** A step with choices starts with a code cell marked
   `# ── SETTINGS: change these ──`, closed by a line of `─`. It holds the parameters as named
   variables, each with a one-line comment: what it is, a sensible range, what raising or lowering
   it does. The markdown before it has a short **What you can change** list that names the
   alternatives and when to choose each. Nothing tunable is hidden in later code: a number that
   changes the result is a setting.
4. **Say where the example cuts corners.** Near the end, a section "What this example leaves out"
   ("this is the minimum; for a real analysis also consider ...").
5. **Ends with "Results" and "Make a report".** Results writes tables (`tables/*.csv`) and figures
   (`figures/*.png`) to `out_dir` and lists what it wrote; figures are kept in a list or dict as
   they are made and saved there in one go. The last section says in two sentences that the notebook
   can be exported as a PDF/HTML report from the portal.
6. **Language.** Plain, British spelling, no marketing tone, no emoji; jargon explained in a few
   words the first time. The reader is a biologist who knows the biology, not a beginner.
7. **Runs top to bottom without edits** on the example data, within 4 CPUs, 4 GB and a few
   minutes. Large inputs are read in slices, or subsampled deterministically, and the notebook
   says so.
8. **Saved without outputs**, with the kernel set to `analyses` (Python) or `flow-r` (R) in the
   notebook metadata.

## Adding a notebook

1. Make a folder named after the notebook (`lower-case-with-hyphens`), with the notebook under the
   same name (`<folder>.ipynb`) and a short `README.md`: what it does, example data, how to use
   your own, resources, what it writes.
2. Use an existing kernel if you can. A notebook that needs new packages needs them added to that
   environment (or a new environment and kernel) by the portal administrators.
3. Run it top to bottom on the example data in a session with the resources above, then clear the
   outputs (`jupyter nbconvert --clear-output --inplace <file>.ipynb`).
4. For R: make the RStudio copy with `tools/ipynb-to-qmd.sh <folder>/<folder>.ipynb`.
5. Add one line to `catalogue.tsv`.

## R notebooks in RStudio: `.ipynb` and `.qmd`

The `.ipynb` is the version to edit; the `.qmd` (Quarto) is generated from it by
`tools/ipynb-to-qmd.sh`, which runs `quarto convert` and replaces the Jupyter kernel in the front
matter with `engine: knitr`. Quarto is not installed on the host, but it is in the RStudio image
(`/opt/containers/rocker-rstudio-4.sif`, Quarto 1.10), and the script uses it from there. Running
the script for every R notebook in the install script keeps the two in step; nothing is edited in
the `.qmd` by hand.

`.qmd` rather than `.Rmd`, because `quarto convert` produces it directly from the notebook, with no
extra tool, and RStudio opens it as a notebook with runnable chunks and a visual editor, as it
does `.Rmd`. Rendering either to HTML/PDF from RStudio needs the R packages `knitr` and
`rmarkdown`.

**RStudio's R cannot run the flow notebook yet.** RStudio runs in its own image with R 4.6.2,
which has neither `flowCore` nor `knitr` / `rmarkdown`, and does not see `/opt/conda`. Either
add them to the image (`BiocManager::install("flowCore")`; `install.packages(c("knitr",
"rmarkdown"))`), or users install them once into their own library (`~/R/rocker-rstudio/4.6`),
which compiles `flowCore` and its dependencies from source and takes a while. Until then the first
code cell stops with a sentence saying so.

## Packages to add

Checked on anaconda.org on 2026-11-28 for linux-64 (or noarch).

**`/opt/conda/envs/analyses`** (Python 3.12, scanpy 1.11.5)
- `conda-forge::ipykernel` (7.4.0, noarch, python >= 3.11): to run the notebooks at all. Register
  it as kernel `analyses`, display name `Python (analyses)`.
- `conda-forge::scikit-image` (0.26.0, linux-64, cp312): Scrublet's automatic doublet threshold
  (`sc.pp.scrublet` with `threshold=None`). Without it the single-cell notebook falls back to a
  fixed threshold of 0.25 and says so.
- **Version clash to fix:** pynndescent 0.7.0 returns its neighbour matrix as a SciPy sparse
  *array*, and scanpy 1.11.5 calls `.getnnz()` on it, which sparse arrays do not have. The
  approximate neighbour search (scanpy's default above 8,192 cells, and Scrublet's default for
  large samples) therefore fails with
  `AttributeError: 'csr_array' object has no attribute 'getnnz'`; the exact search (scikit-learn)
  works. The single-cell notebook asks for the exact search explicitly, which is fine for one
  sample but slow beyond about 50,000 cells. To fix the environment, pin `pynndescent` below 0.7 or
  move to a newer scanpy (not checked which release handles it), then re-test
  `sc.pp.neighbors(adata, transformer="pynndescent")`.

**`/opt/conda/envs/flow-r`** (R 4.5, flowCore 2.24.0)
- `conda-forge::r-irkernel` (1.3.2, noarch, r-base >= 4.5, < 4.6): register it as kernel `flow-r`,
  display name `R (flow)` (`IRkernel::installspec(name = "flow-r", displayname = "R (flow)", ...)`).
- `conda-forge::r-knitr` (1.52) and `conda-forge::r-rmarkdown` (2.32), both noarch for
  r-base 4.5: only if the `.qmd` is to be rendered with this R; not needed for Jupyter.
- Nothing else: the notebook uses base R graphics. `r-ggplot2` (4.0.4, r45) would allow nicer
  figures but is not required.

**`/opt/conda/envs/jupyter`** (JupyterLab)
- Nothing needed: it has `nbconvert` 7.17 and `nbclient` 0.11 for running and exporting
  notebooks. `conda-forge::jupytext` (1.19.7, noarch) would be an alternative to Quarto for the
  `.qmd` / `.Rmd` conversion; it is not used.

## How these notebooks were tested

None of the three could be run as a notebook, because neither kernel exists yet. The code cells
were extracted in order into a script and run with the environment's own interpreter
(`Rscript --vanilla`, `python -I`), as a Slurm job with 4 CPUs and 4 GB, on the example data; the
figures were checked by eye. Times and memory are in each folder's README.
