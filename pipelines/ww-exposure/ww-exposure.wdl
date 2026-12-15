## WILDS WDL pipeline for Environmental Exposure Linkage.
## Parallelizes the extraction of exposure values from raster data
## and computes aggregated health metrics.

version 1.0

import "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl" as ww_geolink
import "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-aws-sso/ww-aws-sso.wdl" as aws_sso

struct DailyJob {
  String dataset
  String input_type
  Int year
  Array[File] files
  String buffers
  String stats
  String start_date
  File? template
}

workflow exposure_linkage {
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
    description: "Parallel pipeline to link patient coordinates to environmental exposure rasters and compute annual metrics"
    url: "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/pipelines/ww-exposure/ww-exposure.wdl"
    outputs: {
      final_dataset: "The final joined dataset containing all exposure measures and metrics"
    }
  }

  parameter_meta {
    patient_csv: "Local path to patient coordinates CSV (optional if S3 URI provided)"
    patient_csv_s3: "S3 URI of the patient coordinates CSV (optional if local file provided)"
    manifest: "Tab-delimited manifest with a header row. Required columns: type, dataset, variable, file, year, month, buffer_m, stat, project_albers"
    daily_jobs: "ECHO/QFED daily wildfire extractions, one entry per dataset and year (optional)"
    wildfire_dataset_regex: "Manifest rows whose dataset fully matches this regex are daily smoke rasters that feed the annual wildfire metrics"
    aws_config: "AWS config file for S3 access"
    aws_creds: "AWS credentials file for S3 access"
  }

  input {
    File? patient_csv
    String? patient_csv_s3
    File manifest
    Array[DailyJob] daily_jobs = []
    String wildfire_dataset_regex = "^(echo|qfed)_wfpm25$"
    File? aws_config
    File? aws_creds
  }

  # 1. Optional S3 download for the base patient file
  if (defined(patient_csv_s3)) {
    call aws_sso.s3_download_file as download_patients { input:
        s3_uri = select_first([patient_csv_s3]),
        aws_config_file = aws_config,
        aws_credentials_file = aws_creds
    }
  }

  # Normalize patient file input
  File final_patient_file = select_first([patient_csv, download_patients.downloaded_file])

  # 2. One object per manifest row; every field is read as a string
  Array[Object] manifest_rows = read_objects(manifest)

  # 3. One extraction task per raster row. Daily smoke rasters go to wildfire metrics
  # and are not pivoted into the wide dataset
  scatter (row in manifest_rows) {
    Boolean is_raster = row.type == "raster"
    Boolean is_wf = row.dataset != "" && sub(row.dataset, wildfire_dataset_regex, "") == ""

    if (is_raster && is_wf) {
      call ww_geolink.extract_raster as extract_wf {
        input:
          points_csv = final_patient_file,
          raster_tif = row.file,
          buffer_dist = row.buffer_m,
          stat_fun = if row.stat == "" || row.stat == "NA" then "mean",
          dataset = row.dataset,
          variable = if row.variable == "" then "NA" else row.variable,
          year = if row.year == "" then "NA" else row.year,
          month = if row.month == "" then "NA" else row.month,
          project_albers = row.project_albers == "TRUE"
      }
    }

    if (is_raster && !is_wf) {
      call ww_geolink.extract_raster as extract_other {
        input:
          points_csv = final_patient_file,
          raster_tif = row.file,
          buffer_dist = row.buffer_m,
          stat_fun = if row.stat == "" || row.stat == "NA" then "mean" else row.stat,
          dataset = row.dataset,
          variable = if row.variable == "" then "NA" else row.variable,
          year = if row.year == "" then "NA" else row.year,
          month = if row.month == "" then "NA" else row.month,
          project_albers = row.project_albers == "TRUE"
      }
    }
  }

  # 4. Daily wildfire extractions from ECHO (.gpkg) and QFED (yearly raster)
  scatter (job in daily_jobs) {
    call ww_geolink.extract_daily_wildfires { 
      input:
        points_csv = final_patient_file,
        dataset = job.dataset,
        input_type = job.input_type,
        year = job.year,
        input_files = job.files,
        template = job.template,
        buffers = job.buffers,
        stats = job.stats,
        start_date = job.start_date
    }
  }

  Array[File] wf_extracts = flatten([select_all(extract_wf.result_csv), extract_daily_wildfires.result_csv])
  # Normalize raster input
  #Array[File] final_rasters = select_first([rasters_local, download_raster.downloaded_file])

  # 3. Parallel extraction: one task per raster per buffer distance, where each raster
  # has its own list of buffer distances
  # (zip requires buffer_distances and final_rasters to have the same length)
  scatter (pair in zip(final_rasters, buffer_distances)) {
    scatter (dist in pair.right) {
      call ww_geolink.extract_raster { input:
          points_csv = final_patient_file,
          raster_tif = pair.left,
          buffer_dist = dist
      }
    }
  }

  Array[File] all_extracts = flatten(extract_raster.result_csv)

  # 4. Compute annual wildfire metrics
  call ww_geolink.compute_wildfire_metrics { input:
      daily_extracts = all_extracts
  }

  # 5. Aggregate all fragmented outputs into the final dataset
  call ww_geolink.join_exposures { input:
      patient_base = final_patient_file,
      all_extracts = all_extracts,
      annual_wf_metrics = compute_wildfire_metrics.annual_metrics
  }

  output {
    File final_dataset = join_exposures.final_dataset
  }
}
