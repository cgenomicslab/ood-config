# Used as the R profile of an RStudio session started with an example notebook (R_PROFILE_USER is
# set to this file by the session's rsession wrapper). It first does what R would have done without
# it, reading .Rprofile from the working folder or else from the home folder, and then, once RStudio
# is ready, goes to the notebook's folder and opens its R Markdown or Quarto file. The two paths
# come from the environment (HIBU_NB_FOLDER, HIBU_NB_FILE), never from the text of this file.
local({
  own <- if (file.exists(".Rprofile")) ".Rprofile" else path.expand("~/.Rprofile")
  if (file.exists(own)) source(own, local = FALSE)
})
setHook("rstudio.sessionInit", function(newSession) {
  folder <- Sys.getenv("HIBU_NB_FOLDER")
  file <- Sys.getenv("HIBU_NB_FILE")
  if (nzchar(folder) && dir.exists(folder)) setwd(folder)
  if (nzchar(file) && file.exists(file)) .rs.api.navigateToFile(file)
}, action = "append")
