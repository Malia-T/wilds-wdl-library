#!/usr/bin/env Rscript
# Turns manifest.tsv into the workflow inputs: one batch per batch_id for the monthly rasters
# (a small slice TSV plus the list of raster files), and optionally the daily_jobs for ECHO/QFED.
# Example (test with one batch):
#   Rscript make_workflow_inputs.R --manifest manifest.tsv --data_root /data --patient_csv /data/patients.csv \
#           --out_dir test_inputs --only "^wustl_pm25_2000$"
suppressPackageStartupMessages({library(optparse); library(dplyr); library(readr); library(jsonlite)})

option_list <- list(
  make_option("--manifest", dest="manifest", type="character"),
  make_option("--data_root", dest="data_root", type="character", help="Folder that replaces ../data/raster/ in the manifest"),
  make_option("--patient_csv", dest="patient_csv", type="character"),
  make_option("--out_dir", dest="out_dir", type="character", default="workflow_inputs"),
  make_option("--only", dest="only", type="character", default="", help="Regex; keep only batch_ids that match"),
  make_option("--max_batches", dest="max_batches", type="integer", default=0, help="Keep only the first N batches (0 = all)"),
  make_option("--daily_jobs", dest="daily_jobs", type="character", default="", help="daily_jobs.json from make_daily_jobs.R to merge in")
)
opt <- parse_args(OptionParser(option_list=option_list))

data_root <- sub("/$", "", opt$data_root)
full_path <- function(f) {
  gsub("/{2,}", "/", full_path_raw(f))
}
full_path_raw <- function(f) {
  f <- trimws(f)
  out <- f
  rel_old   <- grepl("^\\.\\./data/raster/", f)
  home_like <- grepl("^/?(fh|home|mnt)/", f)
  already   <- nzchar(data_root) & startsWith(f, paste0(data_root, "/"))
  if (nzchar(data_root)) out <- file.path(data_root, sub("^/", "", f))
  out[home_like] <- paste0("/", sub("^/", "", f[home_like]))
  out[already]   <- f[already]
  out[rel_old]   <- file.path(data_root, sub("^\\.\\./data/raster/", "", f[rel_old]))
  out
}

m <- read_tsv(opt$manifest, col_types = cols(.default = col_character()), na = character())
need <- c("batch_id", "type", "dataset", "variable", "file", "year", "month", "day", "buffer_m", "stat", "project_albers")
if (length(setdiff(need, names(m))) > 0) stop("Manifest is missing columns: ", paste(setdiff(need, names(m)), collapse = ", "))
if (!"col_name" %in% names(m)) m$col_name <- ""

r <- m %>% filter(type == "raster")
if (nzchar(opt$only)) r <- r %>% filter(grepl(opt$only, batch_id))
ids <- unique(r$batch_id)
if (opt$max_batches > 0) ids <- head(ids, opt$max_batches)
if (length(ids) == 0) stop("No raster batches selected")

slice_dir <- file.path(opt$out_dir, "slices")
dir.create(slice_dir, recursive = TRUE, showWarnings = FALSE)

batches <- lapply(ids, function(id) {
  b <- r %>% filter(batch_id == id)
  slice <- b %>% transmute(file_name = basename(file), dataset, variable, year, month, day, buffer_m, stat, project_albers, col_name)
  slice_path <- normalizePath(file.path(slice_dir, paste0(id, ".tsv")), mustWork = FALSE)
  write_tsv(slice, slice_path, na = "")
  list(batch_id = id, slice = slice_path, rasters = as.list(unique(full_path(b$file))))
})

inputs <- list(`exposure_linkage.patient_csv` = opt$patient_csv, `exposure_linkage.raster_batches` = batches)
if (nzchar(opt$daily_jobs)) inputs <- c(inputs, fromJSON(opt$daily_jobs, simplifyVector = FALSE))

out_path <- file.path(opt$out_dir, "inputs.json")
write(toJSON(inputs, auto_unbox = TRUE, pretty = TRUE), out_path)
message("Wrote ", length(batches), " raster batches (", sum(r$batch_id %in% ids), " manifest rows) to ", out_path)