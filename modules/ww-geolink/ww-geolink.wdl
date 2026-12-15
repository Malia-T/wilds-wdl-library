## WILDS WDL module for Geospatial Linkage.
## provides tasks for extracting values from raster data for points/buffers
## and computing aggregated exposure metrics.

version 1.0

task extract_raster {
  meta {
    author: [
        {
            name: "Taylor Firman",
            email: "tfirman@fredhutch.org"
        },
        {
            name: "Emma Bishop",
            email: "ebishop@fredhutch.org"
        },
        {
            name: "Malia Cortez",
            email: "mcortez@fredhutch.org"
        },
        {
            name: "Chloe Lin",
            email: "jlin6@fredhutch.org"
        }
    ]
    description: "Extract a value or statistic from a single raster for a set of points or buffers"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "CSV file with patientID, dataset, variable, raster, year, month, day, buffer_m, value"
    }
    topic: "any"
    species: "human"
    operation: "data_extraction"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    points_csv: "CSV file containing patient coordinates (columns: patientID, longitude, latitude)"
    raster_tif: "TIF raster file for exposure data"
    buffer_dist: "Buffer distance in meters (0 for point extraction)"
    stat_fun: "Summary function to use (e.g., mean, min, max), ignored when buffer_dist is 0"
    dataset: "Dataset label (e.g., wustl_pm25). Defaults to raster file name"
    variable: "Variable label from the manifest"
    year: "Year the raster represents; NA if not applicable"
    month: "Month (1-12) the raster represents; NA if not applicable"
    day: "Day of month the raster represents: NA if not applicable"
    col_name: "Optional final column name used by join_all.R; blank to build from other fields"
    project_albers: "Whether to project to Albers before extraction (usually not needed)"
    output_prefix: "Prefix for the output CSV filename (the raster name and buffer distance are appended)"
    cpu_cores: "Number of CPU cores allocated for the task"
    memory_gb: "Memory allocated for the task in GB"
    docker_image: "Docker image to use for this task"
  }
  input {
    File points_csv
    File raster_tif
    Float buffer_dist = 0.0
    String stat_fun = "mean"
    String dataset = ""
    String variable = "NA"
    String year = "NA"
    String month = "NA"
    String day = "NA"
    String col_name = "NA"
    Boolean project_albers = false
    String output_prefix = "extract"
    Int cpu_cores = 1
    Int memory_gb = 4
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  String dataset_arg = if dataset == "" then "NA" else dataset
  String albers_arg = if project_albers then "TRUE" else "FALSE"

  String label = if dataset == "" then basename(raster_tif, ".tif") else dataset
  String output_name = "~{output_prefix}_~{label}_~{year}_~{month}_~{day}_buf~{round(buffer_dist)}m.csv"

  command <<<
    set -eo pipefail
    wget -O extract_val.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/extract_val.R
    Rscript extract_val.R \
      --points "~{points_csv}" \
      --raster "~{raster_tif}" \
      --buffer ~{buffer_dist} \
      --fun "~{stat_fun}" \
      --dataset "~{dataset_arg}" \
      --variable "~{variable}" \
      --year "~{year}" \
      --month "~{month}" \
      --day "~{day}" \
      --col_name "~{col_name}" \
      --albers "~{albers_arg}" \
      --out "~{output_name}"
  >>>

  output {
    File result_csv = output_name
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task extract_raster_batch {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      }
    ]

    description: "Extract values for all rasters, buffers and statistics of one manifest batch in a single run"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "Long CSV with patientID, dataset, variable, raster, year, month, day, period, stat, buffer_m, value, col_name"
    }
    topic: "any"
    species: "human"
    operation: "data_extraction"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    points_csv: "CSV file containing patient coordinates (columns: patientID, longitude, latitude)"
    batch_id: "Batch label, used in the output file name"
    slice_tsv: "Manifest rows for this batch (file_name, dataset, variable, year, month, day, buffer_m, stat, project_albers, col_name)"
    rasters: "All raster files the slice refers to"
  }

  input {
    File points_csv
    String batch_id
    File slice_tsv
    Array[File] rasters
    Int cpu_cores = 2
    Int memory_gb = 8
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O extract_batch.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/extract_batch.R
    Rscript extract_batch.R \
      --points "~{points_csv}" \
      --slice "~{slice_tsv}" \
      --rasters "~{write_lines(rasters)}" \
      --out "~{batch_id}.csv"
  >>>

  output {
    File result_csv = "~{batch_id}.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task link_shapefiles {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      }
    ]

    description: "Link a polygon layer to points via direct overlay"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "Long-form CSV file with patientID, dataset, variable, year, month, day, period, stat, buffer_m, value, col_name"
    }
    topic: "any"
    species: "human"
    operation: "data_overlay"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    points_csv: "CSV file containing patient coordinates (columns: patientID, longitude, latitude)"
    layer: "Polygon layer to overlay (GeoPackage or zipped shapefile)"
    layer_name: "Layer name inside the file; blank to use the first layer"
    fields: "Comma-separated fields to keep; blank for all"
    rename: "Optional renaming of fields, e.g. old=new,old2=new2"
    dataset: "Dataset label for the output"
    year: "Year the layer represents; NA if not applicable"
    multi: "How to handle points that fall in several polygons (first, etc.)"
    cpu_cores: "Number of CPU cores allocated for the task"
    memory_gb: "Memory allocated for the task in GB"
    docker_image: "Docker image to use for this task"
  }
  input {
    File points_csv
    File layer
    String layer_name = ""
    String fields = ""
    String rename = ""
    String dataset = "shp"
    String year = "NA"
    String multi = "first"
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }
  String layer_name_arg = if layer_name == "" then "" else "--layer_name '" + layer_name + "'"
  String fields_arg = if fields == "" then "" else "--fields '" + fields + "'"
  String rename_arg = if rename == "" then "" else "--rename '" + rename + "'"
  
  command <<<
    set -eo pipefail
    wget -O  link_shp.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/link_shp.R
    Rscript link_shp.R \
      --points "~{points_csv}" \
      --layer "~{layer}" \
      ~{layer_name_arg} \
      ~{fields_arg}  \
      ~{rename_arg}  \
      --dataset "~{dataset}" \
      --year "~{year}" \
      --multi "~{multi}" \
      --out "shp_overlay.csv"
   >>>
   output {
    File result_csv = "shp_overlay.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task extract_daily_wildfires {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      }
    ]

    description: "Daily wildfire smoke extraction for one dataset and year (ECHO daily GeoPackages or QFED yearly raster)"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "CSV file with patientID, dataset, variable, raster, year, month, day, stat, buffer_m, value"
    }
    topic: "any"
    species: "human"
    operation: "data_extraction"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    points_csv: "CSV file containing patient coordinates (columns: patientID, longitude, latitude)"
    dataset: "Dataset label, e.g. echo_wfpm25 or qfed_wfpm25"
    input_type: "vector_grid (ECHO) or yearly_raster (QFED)"
    year: "Year to process"
    input_files: "ECHO: the daily .gpkg files for this year. QFED: the yearly raster"
    template: "ECHO: file defining the grid; pass the same file for every year (default: first input)"
    buffers: "Comma-separated buffer radii in meters; blank for point only"
    stats: "Comma-separated buffer statistics"
    start_date: "First valid date of the dataset (QFED: 2000-04-01); blank if not needed"
  }

  input {
    File points_csv
    String dataset
    String input_type
    Int year
    Array[File] input_files
    File? template
    String buffers = ""
    String stats = "mean,min,max,sd,median,iqr"
    Boolean point = true
    String field = "smokePM_pred"
    Float resolution_m = 10000.0
    String start_date = ""
    Boolean use_raster_dates = false
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  String template_arg = if defined(template) then "--template '" + select_first([template]) + "'" else ""
  String buffers_arg = if buffers == "" then "" else "--buffers '" + buffers + "'"
  String start_arg = if start_date == "" then "" else "--start_date '" + start_date + "'"
  String point_arg = if point then "TRUE" else "FALSE"
  String raster_dates_arg = if use_raster_dates then "TRUE" else "FALSE"

  command <<<
    set -eo pipefail
    wget -O extract_daily.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/extract_daily.R
    Rscript extract_daily.R \
      --points "~{points_csv}" \
      --dataset "~{dataset}" \
      --input_type "~{input_type}" \
      --year ~{year} \
      --inputs "~{sep=',' input_files}" \
      ~{template_arg} \
      ~{buffers_arg} \
      --stats "~{stats}" \
      --point "~{point_arg}" \
      --field "~{field}" \
      --resolution_m ~{resolution_m} \
      ~{start_arg} \
      --use_raster_dates "~{raster_dates_arg}" \
      --out "~{dataset}_~{year}.csv"
  >>>

  output {
    File result_csv = "~{dataset}_~{year}.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task compute_wildfire_metrics {
  meta {
    author: [
        {
            name: "Taylor Firman",
            email: "tfirman@fredhutch.org"
        },
        {
            name: "Emma Bishop",
            email: "ebishop@fredhutch.org"
        },
        {
            name: "Malia Cortez",
            email: "mcortez@fredhutch.org"
        },
        {
            name: "Chloe Lin",
            email: "jlin6@fredhutch.org"
        }
    ]
    description: "Compute annual wildfire exposure metrics and lags from daily extracts"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      annual_metrics: "CSV file containing annual wildfire metrics"
    }
    topic: "any"
    species: "human"
    operation: "statistical_calculation"
    input_sample_required: "daily_extracts:measurement:csv"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "annual_metrics:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    daily_extracts: "Array of daily exposure CSVs"
    p90_pctile: "Percentile for smoke-wave threshold (default 0.90)"
    min_days: "Minimum days to qualify as a smoke-wave (default 2)"
    weekly_threshold: "Weekly mean exposure above which a week counts as high-exposure (default 5)"
    lag_years: "Number of prior years averaged for the lagged annual mean (default 3)"
    cpu_cores: "Number of CPU cores allocated for the task"
    memory_gb: "Memory allocated for the task in GB"
    docker_image: "Docker image to use for this task"
  }

  input {
    Array[File] daily_extracts
    Float p90_pctile = 0.90
    Int min_days = 2
    Float weekly_threshold = 5.0
    Int lag_years = 3
    Int cpu_cores = 1
    Int memory_gb = 8
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O compute_wf_metrics.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/compute_wf_metrics.R
    Rscript compute_wf_metrics.R \
      --inputs "~{sep=',' daily_extracts}" \
      --pctile ~{p90_pctile} \
      --min_days ~{min_days} \
      --weekly_threshold ~{weekly_threshold} \
      --lag_years ~{lag_years} \
      --out "annual_wildfire_metrics.csv"
  >>>

  output {
    File annual_metrics = "annual_wildfire_metrics.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task compute_wui_proportions {
  meta {
    author: [
        {
            name: "Malia Cortez",
            email: "mcortez@fredhutch.org"
        }
    ]
    description: "Calculate proportion of each buffer classified as non-WUI, intermix or interface for each census year"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "Long-format CSV (patientID, dataset, variable, year, month, day, period, stat, buffer_m, value, col_name)"
    }
    topic: "any"
    species: "human"
    operation: "statistical_calculation"
    input_sample_required: "daily_extracts:measurement:csv"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "annual_metrics:measurement:csv"
    output_reference: "none"
  }

  input {
    File points_csv
    File wui
    String wui_layer = ""
    String buffers = "2500,5000,10000"
    String year_cols = "2000=WUIFLAG2000,2010=WUIFLAG2010,2020=WUIFLAG2020"
    Int chunk = 5000
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  String wui_layer_arg = if wui_layer == "" then "" else "--wui_layer '" + wui_layer + "'"

  command <<<
    set -eo pipefail
    wget -O compute_wui_prop.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/compute_wui_prop.R
    Rscript compute_wui_prop.R \
      --points "~{points_csv}" \
      --wui "~{wui}" \
      --wui_layer "~{wui_layer_arg}" \
      --buffers "~{buffers}" \
      --year_cols "~{year_cols}" \
      --chunk ~{chunk} \
      --out "wui_prop.csv"
  >>>

  output {
    File result_csv = "wui_prop.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task summarize_buffer_data {
  meta {
    author: [
        {
            name: "Malia Cortez",
            email: "mcortez@fredhutch.org"
        },
        {
            name: "Chloe Lin",
            email: "jlin6@fredhutch.org"
        }
    ]
    description: "Facility counts within distance of each patient (landfill, hzw, lf_hzw, count, military, microplastics)"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "Long-format CSV (patientID, dataset, variable, year, month, day, period, stat, buffer_m, value, col_name)"
    }
    topic: "any"
    species: "human"
    operation: "data_overlay"
    input_sample_required: "daily_extracts:measurement:csv"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "annual_metrics:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {

  }

  input {
    File points_csv
    File layer
    File? layer2
    File? coast
    String mode = "landfill"
    String dists_km = "2,5,10,15,20"
    String id_field = "REGISTR"
    String prefix = "n_facs"
    String dataset = ""
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  String layer2_arg = if defined(layer2) then "--layer2 '" + select_first([layer2]) + "'" else ""
  String coast_arg = if defined(coast) then "--coast '" + select_first([coast]) + "'" else ""
  String dataset_arg = if dataset == "" then "" else "--dataset '" + dataset + "'"

  command <<<
    set -eo pipefail
    wget -O buffer_summary.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/buffer_summary.R
    Rscript buffer_summary.R \
      --points "~{points_csv}" \
      --layer "~{layer}" \
      --layer2 "~{layer2_arg}" \
      --coast "~{coast_arg}" \
      --mode "~{mode}" \
      --dists_km "~{dists_km}" \
      --id_field "~{id_field}" \
      --prefix "~{prefix}" \
      ~{dataset_arg} \
      --out "buffer_summary.csv"
  >>>

  output {
    File result_csv = "buffer_summary.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task link_airport_data {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      },
      {
        name: "Chloe Lin",
        email: "jlin6@fredhutch.org"
      }
    ]

    description: "Airport counts and fire-event counts within buffers"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "CSV file with patientID, dataset, variable, raster, year, month, day, buffer_m, value"
    }
    topic: "any"
    species: "human"
    operation: "data_overlay"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {

  }

  input {
    File points_csv
    File airports
    String dists_km = "2,5,10,15,20"
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O link_airports.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/link_airports.R
    Rscript link_airports.R \
      --points "~{points_csv}" \
      --airports "~{airports}" \
      --dists_km "~{dists_km}" \
      --out "airports.csv"
  >>>

  output {
    File result_csv = "airports.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task link_ses_data {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      },
      {
        name: "Chloe Lin",
        email: "jlin6@fredhutch.org"
      }
    ]

    description: "Neighborhood SES: tract assignment for each boundary vintage and SES values for every period"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "Long-format CSV (patientID, dataset, variable, year, month, day, period, stat, buffer_m, value, col_name)"
    }
    topic: "any"
    species: "human"
    operation: "data_overlay"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {

  }

  input {
    File points_csv
    File boundaries
    File ses
    Int max_snap_m = 500
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O link_ses.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/link_ses.R
    Rscript link_ses.R \
      --points "~{points_csv}" \
      --boundaries "~{boundaries}" \
      --ses "~{ses}" \
      --max_snap_m ~{max_snap_m} \
      --out "ses.csv"
  >>>

  output {
    File result_csv = "ses.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task compute_burn_areas {
  meta {
        author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      }
    ]

    description: "Monthly burned-area metrics within buffers from MTBS perimeters"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      result_csv: "Long-format CSV (patientID, dataset, variable, year, month, day, period, stat, buffer_m, value, col_name)"
    }
    topic: "any"
    species: "human"
    operation: "data_overlay"
    input_sample_required: "points_csv:coordinates:csv,raster_tif:raster_image:geotiff"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "result_csv:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {

  }

  input {
    File points_csv
    File burns
    String buffers = "10000,20000,50000,75000"
    String start_month = "2000-01-01"
    String end_month = "2017-12-31"
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O compute_burn_area.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/compute_burn_area.R
    Rscript compute_burn_area.R \
      --points "~{points_csv}" \
      --burns "~{burns}" \
      --buffers "~{buffers}" \
      --start_month "~{start_month}" \
      --end_month "~{end_month}" \
      --out "burn_area.csv"
  >>>

  output {
    File result_csv = "burn_area.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task join_exposures {
  meta {
    author: [
        {
            name: "Taylor Firman",
            email: "tfirman@fredhutch.org"
        },
        {
            name: "Emma Bishop",
            email: "ebishop@fredhutch.org"
        },
        {
            name: "Malia Cortez",
            email: "mcortez@fredhutch.org"
        },
        {
            name: "Chloe Lin",
            email: "jlin6@fredhutch.org"
        }
    ]
    description: "Join fragmented exposure extracts and annual metrics into a final dataset"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      final_dataset: "Final joined exposure dataset CSV"
    }
    topic: "any"
    species: "human"
    operation: "aggregation"
    input_sample_required: "patient_base:coordinates:csv,all_extracts:measurement:csv,annual_wf_metrics:measurement:csv"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "final_dataset:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    patient_base: "Base patient demographics CSV"
    all_extracts: "Array of all extracted exposure CSVs"
    annual_wf_metrics: "Annual wildfire metrics CSV"
    cpu_cores: "Number of CPU cores allocated for the task"
    memory_gb: "Memory allocated for the task in GB"
    docker_image: "Docker image to use for this task"
  }

  input {
    File patient_base
    Array[File] all_extracts
    File? annual_wf_metrics
    Int cpu_cores = 1
    Int memory_gb = 8
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  String annuals_arg = if defined(annual_wf_metrics) then "--annuals '" + select_first([annual_wf_metrics]) + "'" else ""

  command <<<
    set -eo pipefail
    wget -O join_all.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/join_all.R
    Rscript join_all.R \
      --base "~{patient_base}" \
      --extracts "~{sep=',' all_extracts}" \
      ~{annuals_arg} \
      --out "final_dataset.csv"
  >>>

  output {
    File final_dataset = "final_dataset.csv"
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}

task describe_exposures {
  meta {
    author: [
        {
            name: "Malia Cortez",
            email: "mcortez@fredhutch.org"
        },
        {
            name: "Chloe Lin",
            email: "jlin6@fredhutch.org"
        }
    ]
    description: "Descriptive statistics for every exposure group in the final dataset (Section 2B)"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl"
    outputs: {
      stats_files: "One CSV per exposure group, plus desc_stats_index.csv"
    }
    topic: "any"
    species: "human"
    operation: "aggregation"
    input_sample_required: "patient_base:coordinates:csv,all_extracts:measurement:csv,annual_wf_metrics:measurement:csv"
    input_sample_optional: "none"
    input_reference_required: "none"
    input_reference_optional: "none"
    output_sample: "final_dataset:measurement:csv"
    output_reference: "none"
  }

  parameter_meta {
    final_dataset: "Final wide exposure dataset from join_exposures"
  }

  input {
    File final_dataset
    Int cpu_cores = 2
    Int memory_gb = 16
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O describe.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/describe.R
    Rscript describe.R --input "~{final_dataset}" --out_dir "result_files"
  >>>

  output {
    Array[File] stats_files = glob("result_files/*.csv")
  }

  runtime {
    docker: docker_image
    cpu: cpu_cores
    memory: "~{memory_gb} GB"
  }
}
