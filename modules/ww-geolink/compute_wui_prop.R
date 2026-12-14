#!/usr/bin/env Rscript
library(optparse)
library(dplyr)
library(lubridate)
library(readr)
library(purrr)
library(tidyr)
library(terra)
library(sf)
library(cli)

option_list <- list(
  make_option("--points", dest="points", type="character"),
  make_option("--wui", dest="wui", type="character", help="WUI block GeoPackage / shapefile"),
  make_option("--wui_layer", dest="wui_layer", type="character", default=""),
  make_option("--buffers", dest="buffers", type="character", default="2500,5000,10000", help="Buffer radii in meters"),
  make_option("--year_cols", dest="year_cols", type="character",
              default="1990=WUIFLAG1990,2000=WUIFLAG2000,2010=WUIFLAG2010,2020=WUIFLAG2020"),
  make_option("--chunk", dest="chunk", type="integer", default=5000, help="Patients processed at a time"),
  make_option("--out", dest="out", type="character")
)
opt <- parse_args(OptionParser(option_list=option_list))

ALBERS <- "ESRI:102003"
LONG_COLS <- c("patientID", "dataset", "variable", "raster", "year", "month", "day", "period",
               "stat", "buffer_m", "value", "col_name")

read_points <- function(path) {
  df <- data.table::fread(path)
  df$patientID <- as.character(df$patientID)
  sf::st_transform(sf::st_as_sf(df, coords = c("longitude", "latitude"), remove = FALSE, crs = 4326), ALBERS)
}

write_long <- function(df, out) {
  df <- as.data.frame(df)
  for (nm in setdiff(LONG_COLS, names(df))) df[[nm]] <- NA
  data.table::fwrite(df[, LONG_COLS], out)
}

split_num <- function(x) as.numeric(trimws(strsplit(x, ",")[[1]]))
chunk_ids <- function(n, size) split(seq_len(n), ceiling(seq_len(n) / size))

kv <- strsplit(trimws(strsplit(opt$year_cols, ",")[[1]]), "=")
year_cols <- setNames(vapply(kv, `[`, "", 2), vapply(kv, `[`, "", 1))

# WUI polygons are prepared once
wui_raw <- if (nzchar(opt$wui_layer)) st_read(opt$wui, layer = opt$wui_layer, quiet = TRUE) else st_read(opt$wui, quiet = TRUE)
wui_area <- wui_raw |> select(all_of(unname(year_cols))) |> st_transform(ALBERS) |> st_make_valid()
rm(wui_raw)

calculate_wui_proportions <- function(
    buffers,
    wui,
    id_col,
    year_cols,
    area_crs = ALBERS
  ) {
    
    # Keep only the buffer identifier and geometry.
    # Use an internal identifier so the remaining code works
    # regardless of the identifier's original column name.
    buffers_area <- buffers %>%
      select(all_of(id_col)) %>%
      rename(buffer_id = all_of(id_col)) %>%
      st_transform(area_crs) %>%
      st_make_valid()
    
    # Each buffer must have a unique, nonmissing identifier.
    stopifnot(
      !anyNA(buffers_area$buffer_id),
      !anyDuplicated(buffers_area$buffer_id)
    )
    
    # Keep only the WUI classification fields and geometry.
    wui_area <- wui %>%
      select(all_of(unname(year_cols))) %>%
      st_transform(area_crs) %>%
      st_make_valid()
    
    # Record the total area of each buffer before intersection.
    buffer_areas <- buffers_area %>%
      mutate(buffer_area_m2 = as.numeric(st_area(geometry))) %>%
      st_drop_geometry()
    
    # Retain only WUI polygons that intersect at least one buffer.
    # This reduces the size of the subsequent overlay.
    wui_area <- st_filter(wui_area, buffers_area)
    
    # Clip the WUI polygons to each buffer.
    # Overlapping buffers remain separate because they retain
    # their individual buffer IDs.
    pieces <- st_intersection(buffers_area, wui_area)
    
    # Measure each clipped piece, then remove the geometry.
    # Zero-area intersections, such as boundary touches, contribute
    # no area and are removed.
    pieces_table <- pieces %>%
      mutate(piece_area_m2 = as.numeric(st_area(geometry))) %>%
      st_drop_geometry() %>%
      filter(piece_area_m2 > 0)
    
    # Convert the four WUI columns to long format.
    # Each intersected piece now has one record per year.
    pieces_long <- pieces_table %>%
      pivot_longer(
        cols = all_of(unname(year_cols)),
        names_to = "wui_field",
        values_to = "wui_code"
      ) %>%
      mutate(
        year = as.integer(
          names(year_cols)[match(wui_field, unname(year_cols))]
        ),
        wui_code = as.integer(as.character(wui_code))
      )
    
    # Sum intersection area for each known WUI category.
    # Missing or unexpected codes are not treated as non-WUI.
    class_areas <- pieces_long %>%
      filter(wui_code %in% c(0L, 1L, 2L)) %>%
      group_by(buffer_id, year, wui_code) %>%
      summarise(
        area_m2 = sum(piece_area_m2),
        .groups = "drop"
      )
    
    # Explicitly include every buffer, year, and category.
    # An absent category receives area = 0.
    result <- expand_grid(
      buffer_id = buffer_areas$buffer_id,
      year = as.integer(names(year_cols)),
      wui_code = 0:2
    ) %>%
      left_join(
        class_areas,
        by = c("buffer_id", "year", "wui_code")
      ) %>%
      mutate(area_m2 = replace_na(area_m2, 0)) %>%
      left_join(buffer_areas, by = "buffer_id") %>%
      group_by(buffer_id, year) %>%
      mutate(
        classified_area_m2 = sum(area_m2),
        # Fraction of the total buffer with a known classification.
        coverage_prop = classified_area_m2 / buffer_area_m2,
        # Main measure: category area / entire buffer area.
        # Return NA if the buffer has no classified coverage.
        prop_buffer = if_else(
          classified_area_m2 > 0,
          area_m2 / buffer_area_m2,
          NA_real_
        ),
        # Alternative measure: category area / classified area.
        prop_classified = if_else(
          classified_area_m2 > 0,
          area_m2 / classified_area_m2,
          NA_real_
        ),
        wui_class = case_when(
          wui_code == 0L ~ "non_wui",
          wui_code == 1L ~ "intermix",
          wui_code == 2L ~ "interface"
        )
      ) %>%
      ungroup() %>%
      select(
        buffer_id, year, wui_code, wui_class, # nolint
        area_m2, buffer_area_m2, classified_area_m2,
        coverage_prop, prop_buffer, prop_classified # nolint
      )
    
    return(result)
  }

pts <- read_points(opt$points)
out <- list()
for (d in split_num(opt$buffers)) {
  for (idx in chunk_ids(nrow(pts), opt$chunk)) {
    b <- st_buffer(pts[idx, "patientID"], dist = d)
    res <- calculate_wui_proportions(b, wui_area, "patientID", year_cols)
    res$buffer_m <- d
    out[[length(out) + 1]] <- res
  }
}
res <- bind_rows(out)

long <- res |>
  transmute(patientID = buffer_id, dataset = "wui", variable = paste0("prop_", wui_class), year = year,
            buffer_m = buffer_m, value = prop_buffer,
            col_name = paste0("prop_", year, "_", wui_class, "_", buffer_m / 1000, "km"))
write_long(long, opt$out)