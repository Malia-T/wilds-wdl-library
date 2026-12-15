## WILDS WDL pipeline for Environmental Exposure Linkage.
## Parallelizes the extraction of exposure values from raster data
## and computes aggregated health metrics.

version 1.0

import "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-geolink/ww-geolink.wdl" as ww_geolink
import "https://raw.githubusercontent.com/Malia-T/wilds-wdl-library/refs/heads/main/modules/ww-aws-sso/ww-aws-sso.wdl" as aws_sso

struct RasterBatch {
  String batch_id
  File slice
  Array[File] rasters
}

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
    #manifest: "Tab-delimited manifest with a header row. Required columns: type, dataset, variable, file, year, month, buffer_m, stat, project_albers"
    raster_batches: "One entry per manifest batch_id: its slice of the manifest and the rasters it needs"
    daily_jobs: "ECHO/QFED daily wildfire extractions, one entry per dataset and year (optional)"
    #wildfire_dataset_regex: "Manifest rows whose dataset fully matches this regex are daily smoke rasters that feed the annual wildfire metrics"
    run_descriptive_stats: "Run describe.R on the final dataset"
    aws_config: "AWS config file for S3 access"
    aws_creds: "AWS credentials file for S3 access"
  }

  input {
    File? patient_csv
    String? patient_csv_s3
    Array[RasterBatch] raster_batches = []
    Array[DailyJob] daily_jobs = []
    #String wildfire_dataset_regex = "^(echo|qfed)_wfpm25$"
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

  # 2. One task per batch of rasters (many rasters, buffers and statistics per task)
  scatter (b in raster_batches) {
    call ww_geolink.extract_raster_batch { input:
        points_csv = final_patient_file,
        batch_id = b.batch_id,
        slice_tsv = b.slice,
        rasters = b.rasters
    }
  }

  # 3. Daily wildfire extractions from ECHO (.gpkg) and QFED (yearly raster)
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

    # 4. Annual wildfire metrics only when there are daily smoke extractions
  if (length(daily_jobs) > 0) {
    call ww_geolink.compute_wildfire_metrics { input:
        daily_extracts = extract_daily_wildfires.result_csv
    }
  }

  # 5. Aggregate into the final dataset
  call ww_geolink.join_exposures { input:
      patient_base = final_patient_file,
      all_extracts = extract_raster_batch.result_csv,
      annual_wf_metrics = compute_wildfire_metrics.annual_metrics
  }

  # 6. Write descriptive statistics
  if (run_descriptive_stats) {
    call ww_geolink.describe_exposures { input:
        final_dataset = join_exposures.final_dataset
    }
  }

  output {
    File final_dataset = join_exposures.final_dataset
    Array[File]? descriptive_stats = describe_exposures.stats_files
  }
}
