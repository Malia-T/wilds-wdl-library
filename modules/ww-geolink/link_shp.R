#!/usr/bin/env Rscript
library(optparse)
library(terra)
library(sf)
library(data.table)

option_list <- list(
  make_option("--points", dest="points", type="character", help="Path to points CSV (patientID, longitude, latitude)"),
  make_option("--shapefile", dest="shapefile", type="character", help="Path to shapefile"),
  #make_option("--buffer", dest="buffer", type="numeric", default=0.0, help="Buffer distance in meters"),
  #make_option("--fun", dest="fun", type="character", default="mean", help="Summary function"),
  make_option("--years", dest="years", type = "character", default=NULL, help="Comma-separated list of years"),
  make_option("--out", dest="out", type="character", help="Output CSV path")
)
opt <- parse_args(OptionParser(option_list=option_list))

if (!is.null(opt$years)) {
  years <- strsplit(opt$years, ",")[[1]]
}

# points - patient points csv
# shapefile - path to shapefile
# years - years that the shapefile covers
# out - out path
link_shapefiles <- function(points, shapefile, years, out) {
  # for each year available
}

points <- opt$points
