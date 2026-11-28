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
   can be made into a PDF/HTML report, with a cell that runs `hibu report`.
6. **Language.** Plain, British spelling, no marketing tone, no emoji; jargon explained in a few
   words the first time. The reader is a biologist who knows the biology, not a beginner.
7. **Runs top to bottom without edits** on the example data, within 4 CPUs, 4 GB and a few
   minutes. Large inputs are read in slices, or subsampled deterministically, and the notebook
   says so.
8. **Saved without outputs**, with the kernel set to `analyses` (Python) or `flow-r` (R) in the
   notebook metadata.

## Adding a notebook

1. Make a folder named after the notebook (`lowercase-with-hyphens`), with the notebook under the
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
matter with `engine: knitr`. The script uses the `quarto` on the PATH, or the one in the RStudio
image. Run it again after every change to an R notebook; nothing is edited in the `.qmd` by hand.

`.qmd` rather than `.Rmd`, because `quarto convert` produces it directly from the notebook, with no
extra tool, and RStudio opens it as a notebook with runnable chunks and a visual editor, as it
does `.Rmd`. Rendering either to HTML/PDF from RStudio needs the R packages `knitr` and
`rmarkdown`.

In RStudio, choose *R: R (flow)* in the form: the session then runs the shared conda R, which has
`flowCore`, `knitr` and `rmarkdown`. The image's own R has none of them.
