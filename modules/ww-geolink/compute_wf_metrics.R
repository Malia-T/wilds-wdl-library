#!/usr/bin/env Rscript
library(optparse)
library(dplyr)
library(lubridate)
library(stringr)
library(readr)
library(purrr)
library(tidyr)

option_list <- list(
  make_option("--inputs", dest="inputs", type="character", help="Comma-separated list of daily extract CSVs"),
  make_option("--pctile", dest="pctile", type="numeric", default=0.90, help="Percentile for smoke-wave threshold"),
  make_option("--min_days", dest="min_days", type="integer", default=2, help="Min days for smoke wave"),
  make_option("--weekly_threshold", dest="weekly_threshold", type="numeric", default=5, help="Weekly mean threshold for counting high-exposure weeks"),
  make_option("--lag_years", dest="lag_years", type="integer", default=3, help="Number of prior years averaged for the lagged annual mean"),
  make_option("--dataset", dest="dataset", type="character", default=NULL, help="Only process this dataset (optional)"),
  make_option("--stat", dest="stat", type="character", default=NULL, help="Only process this summary statistic (optional)"),
  make_option("--buffer_m", dest="buffer_m", type="numeric", default=NULL, help="Only process this buffer distance (optional)"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

# helper: parse date from raster <anything>_<month>_<day>_<year>, else YYYY-MM-DD/YYYYMMDD
parse_raster_date <- function(x) {
  stem <- tools::file_path_sans_ext(basename(x))

  m <- str_match(stem, "(?:^|_)(\\d{1,2})_(\\d{1,2})_(\\d{4})$")
  d1 <- suppressWarnings(as.Date(paste(m[,4], m[, 2], m[, 3], sep = "-"), format = "%Y-%m-%d"))

  s <- str_extract(stem, "[0-9]{4}-?[0-9]{2}-?[0-9]{2}")
  d2 <- suppressWarnings(as.Date(gsub("-", "", s), format = "%Y%m%d"))

  dplyr::coalesce(d1, d2)
}

# Helper: count smoke waves (runs of at least min_days consecutive days above threshold)
count_smoke_waves <- function(date, exposure, threshold, min_days = 2L) {
  x <- data.frame(date = as.Date(date), exposure = as.numeric(exposure)) %>% arrange(date)
  if (nrow(x) == 0L || is.na(threshold)) return(NA_integer_)
  x$high_day <- !is.na(x$exposure) & x$exposure > threshold
  x$new_run  <- c(TRUE, diff(x$date) != 1 | x$high_day[-1] != x$high_day[-nrow(x)])
  x$run_id   <- cumsum(x$new_run)
  x %>%
    group_by(run_id, high_day) %>%
    summarise(run_length = n(), .groups = "drop") %>%
    summarise(n_smoke_waves = sum(high_day & run_length >= min_days)) %>%
    pull(n_smoke_waves)
}

# Annual metrics for one dataset x stat x buffer group (columns: patientID, date, value)
calc_annual_metrics <- function(data, pctile = 0.90, min_days = 2L, weekly_threshold = 5, lag_years = 3L) {
  data <- data %>%
    mutate(date = as.Date(date), year = year(date), week = isoweek(date), isoyear = isoyear(date),
           value = as.numeric(value)) %>%
    arrange(patientID, date)

  # Weekly mean exposure (grouped by ISO year as well, so late-December days of ISO week 1 are not mixed into January)
  weekly_means <- data %>%
    group_by(patientID, year, isoyear, week) %>%
    summarise(weekly_mean = if (all(is.na(value))) NA_real_ else mean(value, na.rm = TRUE), .groups = "drop")

  # Measure 1: weeks with mean above the weekly threshold
  weeks_gt <- weekly_means %>%
    group_by(patientID, year) %>%
    summarise(n_weeks = if (all(is.na(weekly_mean))) NA_integer_ else sum(weekly_mean > weekly_threshold, na.rm = TRUE), .groups = "drop")

  # Measure 2: days with exposure above 0
  days_gt0 <- data %>%
    group_by(patientID, year) %>%
    summarise(n_days = if (all(is.na(value))) NA_integer_ else sum(value > 0, na.rm = TRUE), .groups = "drop")

  # Measure 3: mean daily exposure in the peak calendar week
  peak_week <- weekly_means %>%
    group_by(patientID, year) %>%
    summarise(peak_week = if (all(is.na(weekly_mean))) NA_real_ else max(weekly_mean, na.rm = TRUE), .groups = "drop")

  # Measure 4: smoke waves; one threshold per calendar year across all person-days supplied
  yearly_p90 <- data %>%
    group_by(year) %>%
    summarise(p90 = if (all(is.na(value))) NA_real_ else stats::quantile(value, probs = pctile, na.rm = TRUE, names = FALSE), .groups = "drop")

  smoke_waves <- data %>%
    left_join(yearly_p90, by = "year") %>%
    group_by(patientID, year) %>%
    group_modify(~ {
      x <- arrange(.x, date)
      p90 <- first(x$p90)
      tibble(smoke_wave_p90_threshold = p90,
             n_smoke_waves = if (all(is.na(x$value))) NA_integer_ else count_smoke_waves(x$date, x$value, p90, min_days))
    }) %>%
    ungroup()

  # Annual mean (needed for the lag) and number of non-missing days
  annual_mean <- data %>%
    group_by(patientID, year) %>%
    summarise(mean_daily = if (all(is.na(value))) NA_real_ else mean(value, na.rm = TRUE),
              n_nonmissing_days_year = sum(!is.na(value)), .groups = "drop")

  out <- annual_mean %>%
    left_join(weeks_gt,    by = c("patientID", "year")) %>%
    left_join(days_gt0,    by = c("patientID", "year")) %>%
    left_join(peak_week,   by = c("patientID", "year")) %>%
    left_join(smoke_waves, by = c("patientID", "year")) %>%
    group_by(patientID) %>%
    arrange(year, .by_group = TRUE) %>%
    # Lagged mean of the previous lag_years annual means; the current year is excluded
    mutate(mean_lag = rowMeans(do.call(cbind, lapply(seq_len(lag_years), function(k) dplyr::lag(mean_daily, k))), na.rm = FALSE)) %>%
    ungroup() %>%
    arrange(patientID, year)

  # Metric names as in the original script (the dataset prefix is added in the output column `dataset_label`)
  out %>% rename(
    !!paste0("n_weeks_mean_gt", format(weekly_threshold)) := n_weeks,
    n_days_wf_pm25_gt0 = n_days,
    peak_week_mean_daily_wf_pm25 = peak_week,
    mean_daily_wf_pm25 = mean_daily,
    !!paste0("mean_wf_pm25_", lag_years, "ylag") := mean_lag
  ) %>%
    select(patientID, year, mean_daily_wf_pm25, n_nonmissing_days_year,
           starts_with("n_weeks_mean_gt"), n_days_wf_pm25_gt0, peak_week_mean_daily_wf_pm25,
           smoke_wave_p90_threshold, n_smoke_waves, starts_with("mean_wf_pm25_"))
}

# Load all extracts; the date is parsed from the raster name (YYYY-MM-DD or YYYYMMDD)
input_files <- trimws(unlist(strsplit(opt$inputs, ",")))
input_files <- input_files[nzchar(input_files)]
daily_df <- map_df(input_files, function(f) read_csv(f, show_col_types = FALSE))

for (nm in c("dataset", "raster", "stat", "buffer_m", "date")) if (!nm %in% names(daily_df)) daily_df[[nm]] <- NA_character_
daily_df <- daily_df %>%
  mutate(dataset  = coalesce(dataset, raster, "wildfire"),
         buffer_m = coalesce(as.numeric(buffer_m), 0),
         stat     = if_else(buffer_m == 0, NA_character_, stat),    # point extractions have no summary statistic
         value    = as.numeric(value))

if (!is.null(opt$dataset))  daily_df <- filter(daily_df, dataset == opt$dataset)
if (!is.null(opt$stat))     daily_df <- filter(daily_df, is.na(stat) | stat == opt$stat)
if (!is.null(opt$buffer_m)) daily_df <- filter(daily_df, buffer_m == opt$buffer_m)

# Date: use the `date` column when present, otherwise parse it from the raster name
for (nm in c("year", "month", "day")) if (!nm %in% names(daily_df)) daily_df[[nm]] <- NA_character_
from_cols <- suppressWarnings(lubridate::make_date(as.integer(daily_df$year), as.integer(daily_df$month), as.integer(daily_df$day)))
daily_df$date <- coalesce(suppressWarnings(as.Date(daily_df$date)), from_cols, parse_raster_date(daily_df$raster))
bad <- unique(daily_df$raster[is.na(daily_df$date)])

if (length(bad) > 0 || any(is.na(daily_df$date))) {
  stop("Could not determine a date for ", sum(is.na(daily_df$date)), " row(s), e.g. ",
       paste(head(bad, 3), collapse = ", "),
       ". Provide a `date` column or raster names like <name>_<month>_<day>_<year> or YYYY-MM-DD.")
}

# Metrics are computed separately for each buffer distance
final_metrics <- daily_df %>%
  group_by(dataset, stat, buffer_m)  %>% 
  group_modify(~calc_annual_metrics(.x[, c("patientID", "date", "value")],
  pctile = opt$pctile, min_days = opt$min_days, 
  weekly_threshold = opt$weekly_threshold, lag_years = opt$lag_years))  %>% 
  ungroup()  %>% 
  mutate(dataset_label = sub("_wfpm25$", "", dataset))  %>% 
  relocate(dataset_label, .after = dataset)

write_csv(final_metrics, opt$out)
