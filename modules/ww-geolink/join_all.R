#!/usr/bin/env Rscript
library(optparse)
library(dplyr)
library(readr)
library(purrr)
library(tidyr)

option_list <- list(
  make_option("--base", dest="base", type="character", help="Base patient CSV"),
  make_option("--extracts", dest="extracts", type="character", help="Comma-separated list of extract CSVs"),
  make_option("--annuals", dest="annuals", type="character", help="Annual metrics CSV"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

# long format
CONTRACT <- c("patientID", "dataset", "variable", "raster", "year", "month", "day", "period", "buffer_m", "col_name", "value")

fmt_num <- function(x) ifelse(is.na(x), NA_character_, sprintf("%.0f", as.numeric(x)))   # avoids "1e+05" for 100000 m

# 1. Load base
base_df <- read_csv(opt$base, show_col_types = FALSE, col_types = cols(patientID = col_character(), .default = col_guess()))

# 2. Load extracts (patientID, raster, buffer_m, value) as text, then fill the contract
extract_files <- trimws(unlist(strsplit(opt$extracts, ",")))
extract_files <- extract_files[nzchar(extract_files)]
extracts <- map_df(extract_files, function(f) read_csv(f, show_col_types = FALSE, col_types = cols(.default = col_character()))) 
for (nm in setdiff(CONTRACT, names(extracts))) extracts[[nm]] <- NA_character_

# 3. Column name - use col_name when supplied one, otherwise build it
extracts <- extracts  %>% 
  mutate(ds = coalesce(dataset, raster),
  var_part = if_else(!is.na(variable) & variable != ds, paste0("_", variable), ""),
  time_part = case_when(
    !is.na(period) ~ paste0("_", period),
    !is.na(year) & !is.na(month) ~ paste0("_", year, "_", month),
    !is.na(year) ~ paste0("_", year),
    TRUE ~ ""),
    buf_part = if_else(!is.na(buffer_m), paste0("_buf", fmt_num(buffer_m), "m"), ""),
    col_name = coalesce(col_name, paste0(ds, var_part, time_part, buf_part))
  )

dups <- extracts  %>% count(patientID, col_name)  %>% filter(n > 1)

if (nrow(dups) > 0) {
  stop("Duplicate patient/column combinations. Check for repeated extract files or non-unique names")
}

# pivot to one row per patient
extracts_wide <- extracts %>%
  pivot_wider(
    id_cols = patientID,
    names_from = col_name,
    values_from = value
  )  %>%
  type_convert(col_types = cols(patientID = col_character(), .default = col_guess()))

final <- base_df %>% left_join(extracts_wide, by = "patientID")

# 4. Final join with annual wildfire metrics
# Legacy names: <label>_<metric>_<year> for points and
# <label>_<metric>_<stat>_buffer_<m>m_<year> for buffers, e.g. echo_n_weeks_mean_gt5_mean_buffer_10000m_2006
if (!is.null(opt$annuals) && nzchar(opt$annuals) && file.exists(opt$annuals)) {
  annuals <- read_csv(opt$annuals, show_col_types = FALSE, col_types = cols(patientID = col_character(), .default = col_guess()))
  for (nm in c("dataset", "dataset_label", "stat", "buffer_m")) if (!nm %in% names(annuals)) annuals[[nm]] <- NA
  key_cols    <- c("dataset", "dataset_label", "stat", "year", "buffer_m")
  metric_cols <- setdiff(names(annuals), c("patientID", key_cols))
  annuals_wide <- annuals %>%
    mutate(label = coalesce(as.character(dataset_label), as.character(dataset), "wildfire"),
           buf = coalesce(as.numeric(buffer_m), 0)) %>%
    pivot_longer(all_of(metric_cols), names_to = "metric", values_to = "val") %>%
    mutate(col_name = paste0(label, "_", metric,
                             if_else(buf > 0, paste0("_", coalesce(as.character(stat), "mean"), "_buffer_", fmt_num(buf), "m"), ""),
                             "_", year)) %>%
    pivot_wider(id_cols = patientID, names_from = col_name, values_from = val)
  final <- final %>% left_join(annuals_wide, by = "patientID")
}

write_csv(final, opt$out)
