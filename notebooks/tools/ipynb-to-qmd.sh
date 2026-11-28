#!/usr/bin/env bash
# Make the RStudio copy (.qmd) of an R notebook from its .ipynb, which is the version to edit.
#
#   tools/ipynb-to-qmd.sh flow-cytometry/flow-cytometry.ipynb
#
# writes flow-cytometry/flow-cytometry.qmd next to it. It uses `quarto convert`: the quarto on the
# PATH if there is one, otherwise the one inside the RStudio image (set QUARTO to override, e.g.
# QUARTO="apptainer exec /opt/containers/rocker-rstudio-4.sif quarto").
# The Jupyter kernel in the front matter is replaced by `engine: knitr`, so that RStudio renders
# the .qmd with its own R instead of looking for a Jupyter kernel.
set -euo pipefail

if [[ $# -ne 1 || "$1" != *.ipynb ]]; then
  echo "usage: $0 NOTEBOOK.ipynb" >&2
  exit 1
fi
nb="$(realpath "$1")"
qmd="${nb%.ipynb}.qmd"
dir="$(dirname "$nb")"

if [[ -z "${QUARTO:-}" ]]; then
  if command -v quarto > /dev/null; then
    QUARTO=quarto
  else
    QUARTO="apptainer exec --cleanenv --bind $dir /opt/containers/rocker-rstudio-4.sif quarto"
  fi
fi

tmp="$(mktemp -p "$dir" .qmd.XXXXXX)"
trap 'rm -f "$tmp"' EXIT
$QUARTO convert "$nb" --output "$tmp" > /dev/null

# Front matter: drop the `jupyter:` block (and its indented lines), add the knitr engine and a note.
awk -v src="$(basename "$nb")" '
  NR == 1 && $0 == "---" { infront = 1; print; next }
  infront && $0 == "---" {
    print "engine: knitr"
    print "# Generated from " src " by tools/ipynb-to-qmd.sh. Edit the .ipynb, then re-run that script."
    print; infront = 0
    print ""
    print "> **In RStudio.** Run one block of code with the green arrow at its top right, or with"
    print "> Ctrl+Shift+Enter while the cursor is inside it. *Run All* (Ctrl+Alt+R) runs every block in order."
    print "> Ctrl+Enter runs only the line the cursor is on, so at the very top of this file it would try to run"
    print "> the header lines as R and give an error such as `Error in -title`."
    next
  }
  infront && /^jupyter:/ { skip = 1; next }
  infront && skip && /^[ \t]/ { next }
  { skip = 0; print }
' "$tmp" > "$qmd"
echo "wrote $qmd"
