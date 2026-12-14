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
      --dataset "~{if dataset == "" then "NA" else dataset}" \
      --variable "~{variable}" \
      --year "~{year}" \
      --month "~{month}" \
      --day "~{day}" \
      --col_name "~{col_name}" \
      --albers ~{if project_albers then "TRUE" else "FALSE"} \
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

task link_shapefiles {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      }
    ]

    description: "Link shapefiles to points via direct overlay"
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
    points_csv: "CSV file containing patient coordinates (columns: patientID, longitude, latitude)"
    shapefile: "Shapefile for exposure data"
    year: "Year the shapefile represents; NA if not applicable"
    output_prefix: "Prefix for the output CSV filename (the raster name and buffer distance are appended)"
    cpu_cores: "Number of CPU cores allocated for the task"
    memory_gb: "Memory allocated for the task in GB"
    docker_image: "Docker image to use for this task"
  }
  input {
    File points_csv
    File shapefile
    String year = "NA"
    String output_prefix = "shp_overlay"
    Int cpu_cores = 1
    Int memory_gb = 4
    String docker_image = "getwilds/r-spatial:0.1.0"
  }
   command <<<
    set -eo pipefail
    wget -O  link_shp.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/link_shp.R
   >>>
}

task extract_daily_wildfires {
  meta {
    author: [
      {
        name: "Malia Cortez",
        email: "mcortez@fredhutch.org"
      }
    ]

    description: "Link shapefiles to points via direct overlay"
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

  }

  command <<<
  
  >>>

  output {

  }

  runtime {
    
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
  }

  parameter_meta {

  }

  input {

  }

  command <<<
  
  >>>

  output {

  }

  runtime {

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

    description: "Link shapefiles to points via direct overlay"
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

  }

  command <<<
  
  >>>

  output {

  }

  runtime {
    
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

    description: "Link shapefiles to points via direct overlay"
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

  }

  command <<<
  
  >>>

  output {

  }

  runtime {
    
  }
}

task compute_burn_areas {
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

    description: "Link shapefiles to points via direct overlay"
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

  }

  command <<<
  
  >>>

  output {

  }

  runtime {
    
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
    String repo_ref = "main"
    Int cpu_cores = 1
    Int memory_gb = 8
    String docker_image = "getwilds/r-spatial:0.1.0"
  }

  command <<<
    set -eo pipefail
    wget -O join_all.R https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/join_all.R
    Rscript join_all.R \
      --base "~{patient_base}" \
      --extracts "~{sep=',' all_extracts}" \
      ~{"--annuals '" + annual_wf_metrics + "'"} \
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
