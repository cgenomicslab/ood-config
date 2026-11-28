#!/usr/bin/env Rscript
# Flow cytometry report for one .fcs file or a folder of them.
#
# The steps of notebook 02 of github.com/cgenomicslab/flow, per file:
#   1. read the file (flowCore) and compensate it with the spillover matrix stored in it, if any;
#   2. transform the fluorescence channels with logicle (flowCore::estimateLogicle);
#   3. nonDebris: drop events below the density dip of FSC-A between 4% and 40% of its range
#      (1e4 to 1e5 on 262,144-channel data, as in the notebook), or below the value given in the
#      form, and events saturated on FSC-A or SSC-A;
#   4. singlets: keep events whose FSC-A / FSC-H is at most median + 3 MAD;
#   5. markers (fluorescence channels with a marker name, else all of them): optionally a
#      positive / negative cut-off at the density dip between the two largest peaks; none if
#      there is only one peak (the notebook's bimodality check).
# The density dip is computed here with base R's density(), the same idea as
# openCyto::gate_mindensity in the notebook, so that only flowCore is needed.
# Writes report.pdf, figures/*.png, tables/*.csv and README.txt into the results folder.
#
# Run by script.sh in the portal; by hand:
#   Rscript flow_report.R --input sample.fcs --out results --status status.txt

# Only the packages of the environment this R belongs to, never the user's own library.
.libPaths(.Library)

MAX_FILES       <- 100
PEAK_MIN_HEIGHT <- 0.05   # a peak counts if it is at least 5% of the highest one
DENSITY_ADJUST  <- 1.5    # smoothing, as in the notebook's bimodality check

# ---------------------------------------------------------------------------------------------
# Arguments and messages

get_args <- function() {
  a <- commandArgs(trailingOnly = TRUE)
  args <- list(input = "", out = "", status = "", fsc_min = "", marker_gates = "yes", job_id = "")
  i <- 1
  while (i < length(a)) {
    key <- gsub("-", "_", sub("^--", "", a[i]))
    if (key %in% names(args)) args[[key]] <- a[i + 1]
    i <- i + 2
  }
  if (args$input == "" || args$out == "" || args$status == "") {
    stop("usage: flow_report.R --input FILE_OR_FOLDER --out FOLDER --status FILE ",
         "[--fsc-min N] [--marker-gates yes|no] [--job-id ID]")
  }
  args
}

# A problem the user can fix; its message is shown on the session card.
problem <- function(...) {
  stop(structure(class = c("problem", "error", "condition"),
                 list(message = paste0(...), call = NULL)))
}

# ---------------------------------------------------------------------------------------------
# Reading

find_fcs_files <- function(path) {
  if (file.exists(path) && !dir.exists(path)) {
    if (!grepl("\\.fcs$", path, ignore.case = TRUE))
      problem("'", basename(path), "' is not an .fcs file. Choose an .fcs file, or a folder of them.")
    return(path)
  }
  files <- sort(list.files(path, pattern = "\\.fcs$", ignore.case = TRUE, full.names = TRUE))
  files <- files[!dir.exists(files)]
  if (length(files) == 0) problem("There are no .fcs files directly in the folder '", path, "'.")
  if (length(files) > MAX_FILES)
    problem("The folder has ", length(files), " .fcs files; this example takes at most ", MAX_FILES,
            ". Put the files you want in a folder of their own.")
  files
}

read_fcs <- function(path) {
  ff <- tryCatch(flowCore::read.FCS(path, transformation = FALSE, truncate_max_range = FALSE),
                 error = function(e) problem("'", basename(path), "' could not be read as an FCS file (",
                                             conditionMessage(e), ")."))
  kw <- flowCore::keyword(ff)
  info <- list(file = basename(path),
               instrument = if (is.null(kw[["$CYT"]])) "not recorded" else kw[["$CYT"]],
               date = if (is.null(kw[["$DATE"]])) "not recorded" else kw[["$DATE"]],
               events = nrow(ff), compensation = "none in the file")
  spill <- NULL
  for (k in c("SPILL", "$SPILLOVER", "SPILLOVER")) {
    if (!is.null(kw[[k]])) { spill <- kw[[k]]; break }
  }
  if (is.null(spill)) {
    s <- tryCatch(flowCore::spillover(ff), error = function(e) NULL)
    if (!is.null(s)) spill <- Filter(Negate(is.null), s)[1][[1]]
  }
  if (!is.null(spill)) {
    ff <- tryCatch({
      out <- flowCore::compensate(ff, spill)
      info$compensation <- "applied (spillover matrix from the file)"
      out
    }, error = function(e) {
      info$compensation <<- paste0("in the file but could not be applied (", conditionMessage(e),
                                   "); uncompensated values used")
      ff
    })
  }
  list(ff = ff, info = info)
}

# ---------------------------------------------------------------------------------------------
# Gating helpers

# Lowest point of the density of x between lo and hi (like openCyto::gate_mindensity).
dip_between <- function(x, lo, hi) {
  x <- x[is.finite(x)]
  if (length(x) < 50) return(NA_real_)
  d <- density(x, adjust = DENSITY_ADJUST, n = 1024)
  inside <- d$x >= lo & d$x <= hi
  if (!any(inside)) return(NA_real_)
  d$x[inside][which.min(d$y[inside])]
}

# Cut-off at the dip between the two largest peaks; NA (and the number of peaks) otherwise.
marker_cutoff <- function(x) {
  x <- x[is.finite(x)]
  if (length(x) < 50) return(list(cutoff = NA_real_, peaks = 0L))
  d <- density(x, adjust = DENSITY_ADJUST, n = 1024)
  peaks <- which(diff(sign(diff(d$y))) == -2) + 1
  peaks <- peaks[d$y[peaks] >= PEAK_MIN_HEIGHT * max(d$y)]
  if (length(peaks) < 2) return(list(cutoff = NA_real_, peaks = length(peaks)))
  two <- sort(peaks[order(d$y[peaks], decreasing = TRUE)[1:2]])
  between <- two[1]:two[2]
  list(cutoff = d$x[between][which.min(d$y[between])], peaks = length(peaks))
}

analyse_file <- function(path, fsc_min_given, marker_gates) {
  r <- read_fcs(path)
  ff <- r$ff
  info <- r$info
  channels <- flowCore::colnames(ff)
  desc <- as.character(flowCore::pData(flowCore::parameters(ff))$desc)
  names(desc) <- channels
  for (needed in c("FSC-A", "SSC-A")) {
    if (!needed %in% channels)
      problem("'", info$file, "' has no ", needed, " channel, which the debris gate needs. ",
              "Its channels are: ", paste(channels, collapse = ", "), ".")
  }

  # Fluorescence channels, and those with a marker name ($PnS) for the cut-offs.
  fluor <- grep("^(FSC|SSC|Time)", channels, value = TRUE, invert = TRUE, ignore.case = TRUE)
  named <- fluor[!is.na(desc[fluor]) & desc[fluor] != "" & desc[fluor] != channels[match(fluor, channels)]]
  marker_channels <- if (length(named)) named else fluor
  info$scale <- "logicle (flowCore::estimateLogicle)"
  if (length(fluor)) {
    ff <- tryCatch(flowCore::transform(ff, flowCore::estimateLogicle(ff, channels = fluor)),
                   error = function(e) {
                     info$scale <<- paste0("arcsinh(x / 150); logicle failed (", conditionMessage(e), ")")
                     tf <- flowCore::transformList(fluor, flowCore::arcsinhTransform(a = 0, b = 1 / 150, c = 0))
                     flowCore::transform(ff, tf)
                   })
  }
  ev <- flowCore::exprs(ff)
  max_range <- suppressWarnings(as.numeric(flowCore::pData(flowCore::parameters(ff))$maxRange))
  names(max_range) <- channels
  fsc <- ev[, "FSC-A"]
  ssc <- ev[, "SSC-A"]
  scatter_max <- max(max_range[c("FSC-A", "SSC-A")], na.rm = TRUE)
  if (!is.finite(scatter_max)) scatter_max <- max(fsc, ssc) + 1

  # 1. nonDebris
  if (!is.na(fsc_min_given)) {
    fsc_min <- fsc_min_given
    how <- "given in the form"
  } else {
    fsc_min <- dip_between(fsc, 0.04 * scatter_max, 0.40 * scatter_max)
    how <- "density dip, found from the data"
    if (is.na(fsc_min)) { fsc_min <- 0; how <- "not found (too few events); no debris cut-off" }
  }
  cells <- fsc > fsc_min & fsc < scatter_max - 1 & ssc < scatter_max - 1

  # 2. singlets: FSC-A / FSC-H no higher than median + 3 MAD of the parent
  singlets <- cells
  ratio <- NULL
  ratio_max <- NA_real_
  if ("FSC-H" %in% channels && sum(cells) > 50) {
    ratio <- fsc / pmax(ev[, "FSC-H"], 1)
    ratio_max <- median(ratio[cells]) + 3 * mad(ratio[cells])
    singlets <- cells & ratio <= ratio_max
  }

  # 3. markers
  markers <- do.call(rbind, lapply(marker_channels, function(ch) {
    v <- ev[singlets, ch]
    raw <- flowCore::exprs(r$ff)[singlets, ch]
    g <- if (marker_gates && length(v) > 50) marker_cutoff(v) else list(cutoff = NA_real_, peaks = 0L)
    data.frame(file = info$file, channel = ch, marker = ifelse(is.na(desc[ch]), "", desc[ch]),
               median_raw = if (length(raw)) median(raw) else NA_real_,
               peaks_found = g$peaks, cutoff_transformed = g$cutoff,
               percent_positive = if (is.na(g$cutoff)) NA_real_ else 100 * mean(v >= g$cutoff),
               stringsAsFactors = FALSE)
  }))

  n <- length(fsc)
  gates <- data.frame(file = info$file,
                      population = c("all events", "cells (debris and saturated removed)"),
                      events = c(n, sum(cells)),
                      percent_of_parent = c(100, 100 * sum(cells) / max(n, 1)),
                      stringsAsFactors = FALSE)
  if (!is.na(ratio_max)) {
    gates <- rbind(gates, data.frame(file = info$file, population = "single cells", events = sum(singlets),
                                     percent_of_parent = 100 * sum(singlets) / max(sum(cells), 1)))
  }
  info$fsc_min <- fsc_min
  info$fsc_min_how <- how
  info$ratio_max <- ratio_max
  info$singlet_note <- if (is.na(ratio_max)) "no FSC-H channel: single-cell gate skipped" else ""
  list(info = info, ev = ev, fsc = fsc, ssc = ssc, scatter_max = scatter_max, cells = cells,
       singlets = singlets, ratio = ratio, markers = markers, gates = gates)
}

# ---------------------------------------------------------------------------------------------
# Plots (base R graphics only)

# Two-dimensional density as an image, on a log colour scale.
dens2d <- function(x, y, xlab, ylab, main, nbin = 200) {
  ok <- is.finite(x) & is.finite(y)
  x <- x[ok]; y <- y[ok]
  if (length(x) < 2) { plot.new(); title(main); return(invisible()) }
  bx <- seq(min(x), max(x) + 1e-9, length.out = nbin + 1)
  by <- seq(min(y), max(y) + 1e-9, length.out = nbin + 1)
  counts <- table(factor(findInterval(x, bx), levels = 1:nbin), factor(findInterval(y, by), levels = 1:nbin))
  z <- matrix(as.numeric(counts), nbin, nbin)
  z[z == 0] <- NA
  image(bx[-1], by[-1], log10(z), col = hcl.colors(64, "viridis"), xlab = xlab, ylab = ylab, main = main,
        useRaster = TRUE)
}

marker_label <- function(m) ifelse(m$marker != "", paste0(m$marker, " (", m$channel, ")"), m$channel)

text_page <- function(title, lines) {
  per_page <- 70
  pages <- split(lines, ceiling(seq_along(lines) / per_page))
  if (length(pages) == 0) pages <- list("")
  for (k in seq_along(pages)) {
    par(mar = c(0, 0, 0, 0))
    plot.new()
    text(0.02, 0.98, if (k == 1) title else paste(title, "(continued)"), adj = c(0, 1), font = 2, cex = 1.3)
    text(0.02, 0.93, paste(pages[[k]], collapse = "\n"), adj = c(0, 1), family = "mono", cex = 0.62)
  }
}

gating_page <- function(res) {
  i <- res$info
  par(mfrow = c(2, 2), mar = c(4.2, 4.2, 3, 1), oma = c(0, 0, 2, 0))
  dens2d(res$fsc, res$ssc, "FSC-A", "SSC-A", sprintf("cells: %.1f%% of all events", 100 * mean(res$cells)))
  rect(i$fsc_min, 0, res$scatter_max - 1, res$scatter_max - 1, border = "red", lwd = 1.5)
  d <- density(res$fsc, adjust = DENSITY_ADJUST)
  plot(d, main = paste0("FSC-A density; red = cut-off\n(", i$fsc_min_how, ")"), xlab = "FSC-A", yaxt = "n", ylab = "")
  abline(v = i$fsc_min, col = "red", lty = 2)
  if (!is.null(res$ratio)) {
    cl <- res$cells
    dens2d(res$fsc[cl], res$ev[cl, "FSC-H"], "FSC-A", "FSC-H",
           sprintf("single cells: %.1f%% of cells", 100 * sum(res$singlets) / max(sum(cl), 1)))
    abline(0, 1 / i$ratio_max, col = "red", lty = 2, lwd = 1.5)
    r <- res$ratio[cl]
    r <- r[r <= quantile(r, 0.995)]
    plot(density(r, adjust = DENSITY_ADJUST), main = "FSC-A / FSC-H; red = cut-off (median + 3 MAD)",
         xlab = "FSC-A / FSC-H", yaxt = "n", ylab = "")
    abline(v = i$ratio_max, col = "red", lty = 2)
  } else {
    plot.new(); text(0.5, 0.5, i$singlet_note)
    plot.new()
  }
  mtext(paste0(i$file, ": gating"), outer = TRUE, font = 2)
}

markers_page <- function(res) {
  m <- res$markers
  if (is.null(m) || nrow(m) == 0) return(invisible(FALSE))
  ncol <- min(3, nrow(m))
  par(mfrow = c(ceiling(nrow(m) / ncol), ncol), mar = c(4.2, 2, 4, 1), oma = c(0, 0, 2, 0))
  for (k in seq_len(nrow(m))) {
    v <- res$ev[res$singlets, m$channel[k]]
    sub <- if (!is.na(m$cutoff_transformed[k])) sprintf("%.1f%% above the cut-off", m$percent_positive[k])
           else if (m$peaks_found[k] == 1) "one population: no cut-off" else "no cut-off"
    hist(v, breaks = 200, col = "steelblue", border = NA, main = paste0(marker_label(m[k, ]), "\n", sub),
         xlab = "transformed value", yaxt = "n", ylab = "")
    if (!is.na(m$cutoff_transformed[k])) abline(v = m$cutoff_transformed[k], col = "red", lty = 2, lwd = 1.5)
  }
  mtext(paste0(res$info$file, ": markers on single cells (", res$info$scale, ")"), outer = TRUE, font = 2)
  invisible(TRUE)
}

pairs_page <- function(res) {
  m <- res$markers
  if (is.null(m) || nrow(m) < 2) return(invisible(FALSE))
  pairs <- utils::combn(nrow(m), 2)
  pairs <- pairs[, seq_len(min(6, ncol(pairs))), drop = FALSE]
  par(mfrow = c(2, 3), mar = c(4.2, 4.2, 2, 1), oma = c(0, 0, 2, 0))
  s <- res$singlets
  for (k in seq_len(ncol(pairs))) {
    a <- m[pairs[1, k], ]; b <- m[pairs[2, k], ]
    dens2d(res$ev[s, a$channel], res$ev[s, b$channel], marker_label(a), marker_label(b), "")
    if (!is.na(a$cutoff_transformed)) abline(v = a$cutoff_transformed, col = "red", lty = 2)
    if (!is.na(b$cutoff_transformed)) abline(h = b$cutoff_transformed, col = "red", lty = 2)
  }
  mtext(paste0(res$info$file, ": marker pairs on single cells"), outer = TRUE, font = 2)
  invisible(TRUE)
}

# ---------------------------------------------------------------------------------------------
# Report

write_readme <- function(out, args, started, results = list(), skipped = character(), error = NULL) {
  lines <- c(
    "Flow cytometry report", "=====================", "",
    paste0("Started:    ", format(started, "%Y-%m-%d %H:%M")),
    paste0("User:       ", Sys.info()[["user"]], " on ", Sys.info()[["nodename"]],
           if (nzchar(args$job_id)) paste0(", Slurm job ", args$job_id) else ""),
    paste0("Input:      ", args$input),
    paste0("Outcome:    ", if (is.null(error)) "finished" else paste0("FAILED: ", error)),
    "", "Settings",
    paste0("  Debris cut-off on FSC-A: ", if (nzchar(args$fsc_min)) args$fsc_min
           else "found from the data (density dip between 4% and 40% of the FSC-A range)"),
    paste0("  Marker cut-offs:         ", if (args$marker_gates == "yes")
           "estimated (dip between the two largest peaks; none if one peak)" else "not estimated"),
    "  Fluorescence scale:      logicle (flowCore::estimateLogicle), per file",
    "  Single-cell gate:        FSC-A / FSC-H <= median + 3 MAD",
    "  Compensation:            the spillover matrix stored in each file, if any")
  if (length(results)) {
    lines <- c(lines, "", "Files analysed",
               vapply(results, function(r) sprintf("  %s: %d events, compensation %s, scale %s",
                      r$info$file, r$info$events, r$info$compensation, r$info$scale), ""))
  }
  if (length(skipped)) lines <- c(lines, "", "Files skipped", paste0("  ", names(skipped), ": ", skipped))
  lines <- c(lines, "",
    "What is here",
    "  report.pdf                summary, gating plots, marker plots for every file",
    "  tables/gate_counts.csv    events in each gate, per file",
    "  tables/marker_summary.csv median, cut-off and % above the cut-off per marker, per file",
    "  figures/                  the plots as PNG images",
    "",
    "Caveat: the cut-offs are estimates from the shape of the data, not gates set from",
    "controls (FMO, unstained). Check them on the plots before using the percentages.",
    "Method after notebook 02 of github.com/cgenomicslab/flow.",
    "", "Software (R sessionInfo)", paste0("  ", utils::capture.output(print(sessionInfo()))))
  writeLines(lines, file.path(out, "README.txt"))
}

run <- function(args, out, started, state) {
  # The user's input first, so that mistakes are reported even if the software is the problem.
  fsc_min <- NA_real_
  if (nzchar(args$fsc_min)) {
    fsc_min <- suppressWarnings(as.numeric(args$fsc_min))
    if (is.na(fsc_min)) problem("The debris cut-off must be a number, not '", args$fsc_min, "'.")
  }
  files <- find_fcs_files(args$input)
  if (!requireNamespace("flowCore", quietly = TRUE))
    stop("software: the R package flowCore is not installed in this environment")
  suppressPackageStartupMessages(library(flowCore))   # so that sessionInfo() lists it
  message(length(files), " .fcs file(s) to analyse")
  results <- list()
  skipped <- character()
  for (f in files) {
    message("  ", basename(f))
    res <- tryCatch(analyse_file(f, fsc_min, args$marker_gates == "yes"), problem = function(e) {
      if (length(files) == 1) stop(e)
      skipped[[basename(f)]] <<- conditionMessage(e)
      NULL
    })
    if (!is.null(res)) results[[length(results) + 1]] <- res
  }
  state$skipped <- skipped
  if (length(results) == 0)
    problem("None of the files could be analysed: ", paste(names(skipped), skipped, sep = ": ", collapse = "; "))

  dir.create(file.path(out, "tables"), recursive = TRUE, showWarnings = FALSE)
  dir.create(file.path(out, "figures"), showWarnings = FALSE)
  gates <- do.call(rbind, lapply(results, `[[`, "gates"))
  marks <- do.call(rbind, lapply(results, `[[`, "markers"))
  write.csv(transform(gates, percent_of_parent = round(percent_of_parent, 2)),
            file.path(out, "tables", "gate_counts.csv"), row.names = FALSE)
  if (!is.null(marks)) write.csv(marks, file.path(out, "tables", "marker_summary.csv"), row.names = FALSE)

  summary <- c(paste0("Input:   ", args$input), paste0("Date:    ", format(started, "%Y-%m-%d %H:%M")), "")
  for (r in results) {
    i <- r$info
    summary <- c(summary, i$file,
                 sprintf("  instrument %s, acquired %s, %d events", i$instrument, i$date, i$events),
                 paste0("  compensation: ", i$compensation),
                 paste0("  scale: ", i$scale),
                 sprintf("  FSC-A cut-off: %.0f (%s)", i$fsc_min, i$fsc_min_how),
                 if (nzchar(i$singlet_note)) paste0("  ", i$singlet_note),
                 sprintf("  %-38s %9d  %5.1f%% of parent", r$gates$population[-1], r$gates$events[-1],
                         r$gates$percent_of_parent[-1]))
    if (!is.null(r$markers)) {
      m <- r$markers
      pos <- ifelse(is.na(m$percent_positive), "no cut-off", sprintf("%5.1f%% above cut-off", m$percent_positive))
      summary <- c(summary, sprintf("  %-38s median %9.0f  %s", marker_label(m), m$median_raw, pos))
    }
    summary <- c(summary, "")
  }
  if (length(skipped)) summary <- c(summary, paste0("SKIPPED ", names(skipped), ": ", skipped))
  summary <- c(summary, "", "Cut-offs are estimates from the shape of the data, not gates set from controls.",
               "Check them on the following pages before using the percentages.")

  pages <- list(gating = gating_page, markers = markers_page, pairs = pairs_page)
  pdf(file.path(out, "report.pdf"), width = 11.69, height = 8.27, onefile = TRUE)
  text_page("Flow cytometry report", summary)
  for (r in results) for (p in names(pages)) pages[[p]](r)
  dev.off()
  for (r in results) {
    stem <- sub("\\.fcs$", "", r$info$file, ignore.case = TRUE)
    for (p in names(pages)) {
      png(file.path(out, "figures", paste0(stem, "_", p, ".png")), width = 1300, height = 920, res = 110)
      drew <- pages[[p]](r)
      dev.off()
      if (isFALSE(drew)) unlink(file.path(out, "figures", paste0(stem, "_", p, ".png")))
    }
  }
  write_readme(out, args, started, results, skipped)
}

main <- function() {
  args <- get_args()
  out <- args$out
  started <- Sys.time()
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  state <- new.env()
  status <- function(lines) writeLines(lines, args$status)
  code <- tryCatch({
    run(args, out, started, state)
    status("OK")
    message("Report: ", file.path(out, "report.pdf"))
    0L
  }, problem = function(e) {
    message("PROBLEM: ", conditionMessage(e))
    status(c("FAILED", conditionMessage(e)))
    try(write_readme(out, args, started, error = conditionMessage(e)))
    2L
  }, error = function(e) {
    message("ERROR: ", conditionMessage(e))
    if (!is.null(conditionCall(e))) message("  in: ", deparse(conditionCall(e))[1])
    msg <- if (grepl("^software:", conditionMessage(e)))
      paste0("The analysis software on this machine is incomplete (", sub("^software: ", "", conditionMessage(e)),
             "). Please tell the portal administrators.")
    else paste0("The analysis stopped because of an unexpected error. The technical log has the details; ",
                "please send it to the portal administrators.")
    status(c("FAILED", msg))
    try(write_readme(out, args, started, error = "see the technical log"))
    1L
  })
  while (dev.cur() > 1) dev.off()
  quit(status = code, save = "no")
}

main()
