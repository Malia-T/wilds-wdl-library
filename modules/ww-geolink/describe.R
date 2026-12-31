#!/usr/bin/env Rscript
# Descriptive statistics for the final exposure dataset (Section 2B).
# Reads the wide final dataset, reshapes each exposure group to long form using its column-name pattern,
# and writes one set of statistics files per group.
suppressPackageStartupMessages({
  library(optparse); library(dplyr); library(tidyr); library(data.table); library(tibble)
})

option_list <- list(
  make_option("--input", dest="input", type="character", help="Final wide dataset CSV (patientID + exposure columns)"),
  make_option("--out_dir", dest="out_dir", type="character", default="result_files", help="Output directory"),
  make_option("--only", dest="only", type="character", default="", help="Regex; only run groups whose label matches"),
  make_option("--list", dest="list_only", action="store_true", default=FALSE, help="List groups and the number of matching columns, then exit"),
  make_option("--skip_special", dest="skip_special", action="store_true", default=FALSE, help="Skip chrome, brownfield, military, landfill, airport, SES and UCMR summaries")
)
opt <- parse_args(OptionParser(option_list=option_list))

# ---- statistics helpers (all-NA safe versions of the Section 2B calculations) -------------------
s_min  <- function(x) if (all(is.na(x))) NA_real_ else min(x, na.rm = TRUE)
s_max  <- function(x) if (all(is.na(x))) NA_real_ else max(x, na.rm = TRUE)
s_mean <- function(x) if (all(is.na(x))) NA_real_ else mean(x, na.rm = TRUE)
s_sd   <- function(x) if (sum(!is.na(x)) < 2) NA_real_ else stats::sd(x, na.rm = TRUE)
s_med  <- function(x) if (all(is.na(x))) NA_real_ else stats::median(x, na.rm = TRUE)
s_iqr  <- function(x) if (all(is.na(x))) NA_real_ else stats::IQR(x, na.rm = TRUE)
s_q    <- function(x, p) if (all(is.na(x))) NA_real_ else unname(stats::quantile(x, probs = p, na.rm = TRUE))

level_freqs <- function(x, cuts, tag) {
  res <- list(); res[[paste0(tag, "_freq_0")]] <- sum(x == 0, na.rm = TRUE)
  lo <- 0
  for (i in seq_along(cuts)) {
    res[[paste0(tag, "_freq_", i)]] <- if (is.na(cuts[i])) NA_integer_ else sum(x > lo & x <= cuts[i], na.rm = TRUE)
    lo <- cuts[i]
  }
  res[[paste0(tag, "_freq_", length(cuts) + 1)]] <- if (is.na(lo)) NA_integer_ else sum(x > lo, na.rm = TRUE)
  tibble::as_tibble(res)
}
data_levels <- function(x) {            # cutoffs from patients with value > 0
  x <- suppressWarnings(as.numeric(x)); p <- x[!is.na(x) & x > 0]
  q <- function(pr) if (length(p) == 0) NA_real_ else unname(stats::quantile(p, probs = pr))
  c3 <- q(0.5); c4 <- c(q(1/3), q(2/3)); c5 <- c(q(1/4), q(2/4), q(3/4))
  dplyr::bind_cols(
    tibble::tibble(cut3_median = c3, cut4_tertile1 = c4[1], cut4_tertile2 = c4[2],
                   cut5_quartile1 = c5[1], cut5_quartile2 = c5[2], cut5_quartile3 = c5[3]),
    level_freqs(x, c3, "lvl3"), level_freqs(x, c4, "lvl4"), level_freqs(x, c5, "lvl5"))
}
count_levels <- function(x) {           # fixed thresholds for event counts
  x <- suppressWarnings(as.numeric(x))
  dplyr::bind_cols(level_freqs(x, numeric(0), "lvl2"), level_freqs(x, 1, "lvl3")[-1],
                   level_freqs(x, 1:2, "lvl4")[-1], level_freqs(x, 1:3, "lvl5")[-1])
}

write_desc_stats <- function(pt_data, col_name, monthly_res = FALSE, categorical = FALSE, buffer = FALSE,
                             yearly_res = TRUE, group_vars = NULL, out_dir = "result_files", keep_cuts = TRUE, levels = "none") {
  
  pt_data <- pt_data |>
    dplyr::ungroup() |>
    dplyr::rename(value = dplyr::all_of(col_name))
  if (!categorical) pt_data$value <- suppressWarnings(as.numeric(pt_data$value))
  
  buffer_col <- if (buffer) "buffer" else character(0)
  year_col   <- if (yearly_res) "year" else character(0)
  group_cols <- c(buffer_col, group_vars)
  
  if (categorical) {
    categories <- if (is.factor(pt_data$value)) levels(pt_data$value) else sort(unique(pt_data$value[!is.na(pt_data$value)]))
  }
  
  desc_stats <- function(x, lv = "none") {
    if (categorical) {
      frequencies <- lapply(categories, function(category) sum(x == category, na.rm = TRUE))
      names(frequencies) <- paste0("freq_", categories)
      dplyr::bind_cols(
        tibble::tibble(total_rows = length(x), n_miss = sum(is.na(x)), n = total_rows - n_miss),
        tibble::as_tibble(frequencies))
    } else {
      st <- tibble::tibble(
        mean = s_mean(x), total_rows = length(x), n_miss = sum(is.na(x)), n = total_rows - n_miss,
        min = s_min(x), sd = s_sd(x), median = s_med(x), iqr = s_iqr(x),
        tertile_q1_cut = s_q(x, 1/3), tertile_q2_cut = s_q(x, 2/3),
        quartile_q1_cut = s_q(x, 1/4), quartile_q2_cut = s_q(x, 2/4), quartile_q3_cut = s_q(x, 3/4),
        quintile_q1_cut = s_q(x, 1/5), quintile_q2_cut = s_q(x, 2/5), quintile_q3_cut = s_q(x, 3/5),
        quintile_q4_cut = s_q(x, 4/5), max = s_max(x))
      if (!keep_cuts) st <- dplyr::select(st, -dplyr::ends_with("_cut"))
      if (lv == "data")   st <- dplyr::bind_cols(st, data_levels(x))
      if (lv == "counts") st <- dplyr::bind_cols(st, count_levels(x))
      st
    }
  }
  
  dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
  
  if (monthly_res) {
    monthly <- pt_data |>
      dplyr::group_by(dplyr::across(dplyr::all_of(c(group_cols, "year", "month")))) |>
      dplyr::summarize(desc_stats(value, lv = if (levels == "counts") "counts" else "none"), .groups = "drop")
    if (!categorical) monthly <- dplyr::rename(monthly, mean = mean)
    data.table::fwrite(monthly, file.path(out_dir, paste0(col_name, "_patient_desc_stats_monthly_ann.csv")))
  }
  
  if (categorical) {
    result <- pt_data |>
      dplyr::group_by(dplyr::across(dplyr::all_of(c(group_cols, year_col)))) |>
      dplyr::summarize(desc_stats(value), .groups = "drop") |>
      dplyr::rename(total = total_rows)
  } else {
    # each patient's mean within buffer/year (or within patient when there is no year)
    patients_annual_avg <- pt_data |>
      dplyr::group_by(dplyr::across(dplyr::all_of(c("patientID", group_cols, year_col)))) |>
      dplyr::summarize(mean = s_mean(value), .groups = "drop")
    result <- patients_annual_avg |>
      dplyr::group_by(dplyr::across(dplyr::all_of(c(group_cols, year_col)))) |>
      dplyr::summarize(desc_stats(mean, lv = if (levels == "data") "data" else "none"), .groups = "drop") |>
      dplyr::rename(total = total_rows)
  }
  
  out_file <- file.path(out_dir, paste0(col_name, "_patient_desc_stats_", if (yearly_res) "yearly" else "overall", ".csv"))
  data.table::fwrite(result, out_file)
  invisible(out_file)
}

# ---- group definitions -------------------------------------------------------------------------
# regex: one capture group per entry in `names`; label: value column and output file stem
specs <- list()
add <- function(label, regex, names, monthly = FALSE, categorical = FALSE, group_vars = NULL, numeric_buffer = FALSE, space_cols = NULL, keep_cuts = TRUE, levels = "none") {
  specs[[length(specs) + 1]] <<- list(label = label, regex = regex, names = names, monthly = monthly,
                                      categorical = categorical, group_vars = group_vars, numeric_buffer = numeric_buffer,
                                      space_cols = space_cols, keep_cuts = keep_cuts, levels = levels)
}
Y <- "(\\d{4})"; BUF <- "([^_]+km)"; KM <- "(\\d+)km"

# PM2.5 (WUSTL and MERRA), monthly
add("wustl_pm25", paste0("^wustl_pm25_", Y, "_([A-Z]+)$"), c("year", "month"), monthly = TRUE)
add("mean_wustl_pm25_buffer", paste0("^mean_wustl_pm25_", Y, "_([A-Z]+)_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)
add("merra_pm25", paste0("^merra_pm25_", Y, "_(\\d{2})$"), c("year", "month"), monthly = TRUE)
add("mean_merra_pm25_buffer", paste0("^mean_merra_pm25_", Y, "_(\\d{2})_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)

# PM2.5 components
for (cc in c("bc", "dus", "nh4", "no3", "om", "so4", "ss")) {
  add(paste0("wustl_", cc), paste0("^wustl_", cc, "_", Y, "_([A-Z]+)$"), c("year", "month"), monthly = TRUE)
  add(paste0("mean_wustl_", cc, "_buffer"), paste0("^mean_wustl_", cc, "_", Y, "_([A-Z]+)_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)
}
for (cc in c("bcs", "dus", "ocs", "so4", "sss")) {
  add(paste0("merra_", cc), paste0("^merra_", cc, "_", Y, "_(\\d{2})$"), c("year", "month"), monthly = TRUE)
  add(paste0("mean_merra_", cc, "_buffer"), paste0("^mean_merra_", cc, "_", Y, "_(\\d{2})_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)
}

# Wildfire PM2.5 annual metrics (ECHO, QFED): point and mean-buffer versions
for (ds in c("echo", "qfed")) {
  for (m in c("mean_daily_wf_pm25", "n_weeks_mean_gt5", "n_days_wf_pm25_gt0", "peak_week_mean_daily_wf_pm25",
              "n_smoke_waves", "mean_wf_pm25_3ylag")) {
    add(paste0(ds, "_", m), paste0("^", ds, "_", m, "_", Y, "$"), "year", levels = if (ds == "echo" && m == "n_weeks_mean_gt5") "data" else "none")
    add(paste0(ds, "_", m, "_mean_buffer"), paste0("^", ds, "_", m, "_mean_buffer_(\\d+)m_", Y, "$"), c("buffer", "year"), numeric_buffer = TRUE, levels = if (ds == "echo" && m == "n_weeks_mean_gt5") "data" else "none")
  }
}

# WUI
add("WUIFLAG", paste0("^WUIFLAG", Y, "$"), "year", categorical = TRUE)
add("wui_prop", paste0("^prop_", Y, "_(.+)_", BUF, "$"), c("year", "wui", "buffer"), group_vars = "wui", levels = "data")

# Temperature, humidity, precipitation (CONUS and AK); buffer names may contain a double underscore
add("meantemp", paste0("^meantemp_", Y, "$"), "year")
add("ak_temp", paste0("^ak_temp_", Y, "$"), "year")
add("mean_temp_buffer", paste0("^(?:median|mean)_prism_mean_temp_", Y, "_+buffer_", BUF, "$"), c("year", "buffer"))
add("mean_ak_temp_buffer", paste0("^mean_AK_mean_temp_", Y, "_+buffer_", BUF, "$"), c("year", "buffer"))
add("rhmean", paste0("^rhmean_", Y, "$"), "year")
add("AK_rhmean", paste0("^AK_rhmean_", Y, "$"), "year")
add("rhmean_buffer", paste0("^mean_prism_rh_", Y, "_+buffer_", BUF, "$"), c("year", "buffer"))
add("AK_rhmean_buffer", paste0("^mean_ERA5_rh_AK_", Y, "_+buffer_", BUF, "$"), c("year", "buffer"))
add("precip", paste0("^precip_", Y, "$"), "year")
add("AK_precip", paste0("^AK_precip_", Y, "$"), "year")
add("precip_mean_buffer", paste0("^mean_prism_precip_", Y, "_+buffer_", BUF, "$"), c("year", "buffer"))
add("mean_AK_precip_buffer", paste0("^mean_AK_precip_", Y, "_+buffer_", BUF, "$"), c("year", "buffer"))

# NO2 and ozone
add("no2_raw", paste0("^no2_raw_", Y, "_(\\d{2})$"), c("year", "month"), monthly = TRUE)
add("mean_no2_buffer", paste0("^mean_+no2_", Y, "_([^_]+)_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)
add("o3_raw", paste0("^o3_raw_", Y, "_(\\d{2})$"), c("year", "month"), monthly = TRUE)
add("o3_AK", paste0("^o3_AK_raw_", Y, "_([^_]+)$"), c("year", "month"), monthly = TRUE)

# Non-wildfire PM2.5 (raw names are <month>_<year>; buffer names are <year>_<month>)
add("echo_wustl_nonwildfire_pm25", "^echo_wustl_nonwildfire_pm25_([^_]+)_(\\d{4})$", c("month", "year"), monthly = TRUE)
add("qfed_merra_nonwildfire_pm25", "^qfed_merra_nonwildfire_pm25_([^_]+)_(\\d{4})$", c("month", "year"), monthly = TRUE)
add("mean_echo_wustl_nonwild_pm25_buffer", paste0("^mean_echo_wustl_nonwild_pm25_", Y, "_([^_]+)_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)
add("mean_qfed_merra_nonwild_pm25_buffer", paste0("^mean_qfed_merra_nonwild_pm25_", Y, "_([^_]+)_buffer_", BUF, "$"), c("year", "month", "buffer"), monthly = TRUE)

# Burned area, monthly
add("n_burn_events", paste0("^n_burn_events_", Y, "_(\\d{2})_(.+km)$"), c("year", "month", "buffer"), monthly = TRUE, keep_cuts = TRUE, levels = "counts")
add("prop_burned", paste0("^prop_burned_", Y, "_(\\d{2})_(.+km)$"), c("year", "month", "buffer"), monthly = TRUE, keep_cuts = TRUE, levels = "data")
add("n_burn_events_point", paste0("^n_burn_events_", Y, "_(\\d{2})_point$"), c("year", "month"), monthly = TRUE, keep_cuts = FALSE, levels = "counts")

# Microplastics (levels and methods have underscores replaced by spaces, as in the original)
add("has_microplastics_data", "^has_microplastics_data_(\\d+)km$", "buffer", categorical = TRUE)
add("n_microplastics_obs", "^n_mplast_(.+)_(\\d+)km$", c("level", "buffer"), group_vars = "level", space_cols = "level", keep_cuts = FALSE, levels = "data")
add("n_capture", "^n_capture_(.+)_(\\d+)km$", c("method", "buffer"), group_vars = "method", space_cols = "method")

# Healthcare access and urbanicity (no year dimension for hospitals)
add("hospital_access", "^(.+)_(?:hospitals|HOSPITALS)$", "metric", group_vars = "metric", keep_cuts = FALSE, levels = "data")
add("hospital_bed_access", "^(.+)_(?:hospital_beds|HOSPITAL_BEDS)$", "metric", group_vars = "metric", keep_cuts = FALSE, levels = "data")
add("RUCA", "^ruca_?(\\d{4})$", "year", categorical = TRUE)

# ---- dataset-specific summaries (desc_stats_chrome / _bf / _mili / _lf / _ses / _ucmr / _wide in the original) ----
pfas_level_stats <- function(x) {
  x <- suppressWarnings(as.numeric(x))
  dplyr::bind_cols(tibble::tibble(total = length(x), n = sum(!is.na(x)), n_miss = sum(is.na(x)),
                                  min = s_min(x), median = s_med(x), max = s_max(x), mean = s_mean(x), sd = s_sd(x), iqr = s_iqr(x)),
                   data_levels(x))
}

simple_stats <- function(d) purrr::map_dfr(d, pfas_level_stats, .id = "variable")
full_map     <- function(d) purrr::map_dfr(d, pfas_stats, .id = "variable")

pfas_stats <- function(x) {
  x <- suppressWarnings(as.numeric(x))
  tibble::tibble(total = length(x), n = sum(!is.na(x)), n_miss = sum(is.na(x)),
                 min = s_min(x), median = s_med(x), max = s_max(x), mean = s_mean(x), sd = s_sd(x), iqr = s_iqr(x),
                 tertile_q1 = s_q(x, 1/3), tertile_q2 = s_q(x, 2/3),
                 quartile_q1 = s_q(x, 1/4), quartile_q2 = s_q(x, 2/4), quartile_q3 = s_q(x, 3/4),
                 quintile_q1 = s_q(x, 1/5), quintile_q2 = s_q(x, 2/5), quintile_q3 = s_q(x, 3/5), quintile_q4 = s_q(x, 4/5))
}

cols_of <- function(regex) grep(regex, names(dat), value = TRUE, perl = TRUE)
write_files_by <- function(res, by, prefix, out_dir) {
  for (m in unique(res[[by]])) {
    data.table::fwrite(res[res[[by]] == m & !is.na(res[[by]]), ], file.path(out_dir, paste0(prefix, "_", m, ".csv")))
  }
}
buffer_km <- function(v) as.integer(sub(".*?(\\d+)km.*", "\\1", v, perl = TRUE))

special_chrome <- function(out_dir) {
  cc <- cols_of("^n_chrome_facs_\\d+km$"); if (!length(cc)) return(0L)
  res <- simple_stats(dat[, cc, drop = FALSE]) |> mutate(buffer_km = buffer_km(variable), .after = variable) |> arrange(buffer_km)
  data.table::fwrite(res, file.path(out_dir, "pfas_chrome_nfacs.csv")); length(cc)
}
special_by_type <- function(regex, prefix, out_dir) {
  cc <- cols_of(regex); if (!length(cc)) return(0L)
  res <- simple_stats(dat[, cc, drop = FALSE]) |>
    mutate(type = sub("^n_(.*)_\\d+km$", "\\1", variable), buffer_km = buffer_km(variable), .after = variable) |>
    arrange(type, buffer_km)
  for (t in unique(res$type)) data.table::fwrite(res[res$type == t, ], file.path(out_dir, paste0("pfas_", prefix, "_", t, ".csv")))
  length(cc)
}
special_lf <- function(out_dir) {
  cc <- cols_of("^km\\d+_fac_"); if (!length(cc)) return(0L)
  res <- simple_stats(dat[, cc, drop = FALSE]) |>
    mutate(buffer = buffer_km(variable), core = sub("^km\\d+_", "", variable),
           year = as.integer(ifelse(grepl("yr\\d{4}", core), sub(".*yr(\\d{4}).*", "\\1", core), NA)),
           measure = ifelse(is.na(year), core, sub("yr\\d{4}", "yr_year", core)), .after = variable) |>
    select(-core)
  write_files_by(res, "measure", "pfas_lf_hzw", out_dir); length(cc)
}
special_airport <- function(out_dir) {
  cc <- cols_of("^pfas_airport_km\\d+_"); if (!length(cc)) return(0L)
  res <- simple_stats(dat[, cc, drop = FALSE]) |>
    mutate(buffer = buffer_km(variable),
           grade = as.integer(ifelse(grepl("_G\\d+$", variable), sub(".*_G(\\d+)$", "\\1", variable), NA)),
           core = sub("_G\\d+$", "", sub("^pfas_airport_km\\d+_", "", variable)),
           year = as.integer(ifelse(grepl("(yr|fire_)\\d{4}", core), sub(".*?(\\d{4}).*", "\\1", core, perl = TRUE), NA)),
           measure = case_when(grepl("^yr\\d{4}$", core) ~ "airport_year", grepl("^fire_\\d{4}$", core) ~ "fire_year", TRUE ~ core),
           .after = variable) |>
    select(-core)
  write_files_by(res, "measure", "pfas_airport", out_dir); length(cc)
}
special_ses <- function(out_dir) {
  cc <- cols_of("^(edu_pct|income|pov_rate)"); cc <- cc[grepl("\\d{4}(_\\d{4})?$", cc)]; if (!length(cc)) return(0L)
  res <- full_map(dat[, cc, drop = FALSE]) |>
    mutate(measure = sub("_\\d{4}(_\\d{4})?$", "", variable),
           period = sub("^.*?_(\\d{4}(_\\d{4})?)$", "\\1", variable, perl = TRUE), .after = variable)
  write_files_by(res, "measure", "ses", out_dir); length(cc)
}
# UCMR drinking water. Column names are assumed to look like UCMR<round>_<chemical>_det<d>_met<m>; adjust ucmr_regex if not.
ucmr_regex <- "^UCMR"
special_ucmr <- function(out_dir) {
  cc <- cols_of(ucmr_regex); cc <- cc[grepl("met_?\\d+$", cc)]; if (!length(cc)) return(0L)
  rows <- full_map(dat[, cc, drop = FALSE]) |>
    mutate(round = sub("^(UCMR_?\\d+)_.*", "\\1", variable),
           chemical = sub("^UCMR_?\\d+_(.*?)_?(det_?\\d+_)?met_?\\d+$", "\\1", variable, perl = TRUE),
           det = as.integer(ifelse(grepl("det_?\\d+", variable), sub(".*det_?(\\d+).*", "\\1", variable), NA)),
           met = as.integer(sub(".*met_?(\\d+)$", "\\1", variable)),
           method = ifelse(is.na(det), paste0("met", met), paste0("det", det, "_met", met)),
           .after = variable)
  for (k in split(rows, list(rows$round, rows$method), drop = TRUE)) {
    k <- k[, colSums(!is.na(k)) > 0, drop = FALSE]
    data.table::fwrite(k, file.path(out_dir, paste0("pfas_drinking_", k$round[1], "_", k$method[1], ".csv")))
  }
  length(cc)
}

# ---- run ---------------------------------------------------------------------------------------
dat <- data.table::fread(opt$input)
dat$patientID <- as.character(dat$patientID)
dat <- as.data.frame(dat)

run_spec <- function(s) {
  cols <- grep(s$regex, names(dat), value = TRUE, perl = TRUE)
  if (length(cols) == 0) return(data.frame(label = s$label, n_columns = 0L, file = NA_character_))
  
  long <- dat[, c("patientID", cols), drop = FALSE] |>
    tidyr::pivot_longer(cols = dplyr::all_of(cols), names_to = s$names, names_pattern = s$regex, values_to = s$label)
  if ("year" %in% s$names) long$year <- as.integer(long$year)
  if (s$numeric_buffer) long$buffer <- as.numeric(long$buffer)
  for (sc in s$space_cols) long[[sc]] <- gsub("_", " ", long[[sc]])
  
  f <- write_desc_stats(long, s$label, monthly_res = s$monthly, categorical = s$categorical,
                        buffer = "buffer" %in% s$names, yearly_res = "year" %in% s$names,
                        group_vars = s$group_vars, out_dir = opt$out_dir,
                        keep_cuts = s$keep_cuts, levels = s$levels)
  data.frame(label = s$label, n_columns = length(cols), file = f)
}

if (nzchar(opt$only)) specs <- Filter(function(s) grepl(opt$only, s$label), specs)

if (isTRUE(opt$list_only)) {
  print(data.frame(label = vapply(specs, `[[`, "", "label"),
                   n_columns = vapply(specs, function(s) length(grep(s$regex, names(dat), perl = TRUE)), 0L)))
  quit(save = "no")
}

dir.create(opt$out_dir, showWarnings = FALSE, recursive = TRUE)
index <- do.call(rbind, lapply(specs, run_spec))
if (!isTRUE(opt$skip_special)) {
  sp <- list(chrome = function() special_chrome(opt$out_dir),
             brownfield = function() special_by_type("^n_bf_\\d+km$", "brownfield", opt$out_dir),
             military = function() special_by_type("^n_(usar|usa|armyNatlGuard|afr|usaf|airNatlGuard|usmc|usn|usnr|whs|other|total_military)_\\d+km$", "military", opt$out_dir),
             lf_hzw = function() special_lf(opt$out_dir),
             airport = function() special_airport(opt$out_dir),
             ses = function() special_ses(opt$out_dir),
             drinking = function() special_ucmr(opt$out_dir))
  sp_index <- do.call(rbind, lapply(names(sp), function(nm) {
    before <- list.files(opt$out_dir)
    n <- sp[[nm]]()
    new <- setdiff(list.files(opt$out_dir), before)
    data.frame(label = paste0("special_", nm), n_columns = n,
               file = if (length(new)) paste(file.path(basename(opt$out_dir), new), collapse = ";") else NA_character_)
  }))
  index <- rbind(index, sp_index)
}
data.table::fwrite(index, file.path(opt$out_dir, "desc_stats_index.csv"))
message("Wrote ", sum(index$n_columns > 0), " groups; ", sum(index$n_columns == 0), " groups had no matching columns")