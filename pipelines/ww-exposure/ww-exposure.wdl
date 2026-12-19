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

struct OverlayJob {
  String dataset
  File layer
  String layer_name
  String fields
  String rename
  String year
  String multi
}

struct BufferJob {
  String dataset
  File layer
  File? layer2
  File? coast
  String mode
  String dists_km
  String id_field
  String prefix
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
    raster_batches: "One entry per manifest batch_id: its slice of the manifest and the rasters it needs"
    daily_jobs: "ECHO/QFED daily wildfire extractions, one entry per dataset and year (optional)"
    overlay_jobs: "Polygon overlays (RUCA, WUI flags, drinking water, hospital access): one entry per layer"
    buffer_jobs: "Facility counts within distances (landfills, hazardous waste, chrome plating, brownfields, military, microplastics)"
    wui_file: "WUI block layer for the buffer proportions (optional)"
    wui_buffers: "Comma-separated WUI buffer radii in meters"
    burn_file: "Burn perimeter layer for monthly burned area (optional)"
    burn_buffers: "Comma-separated burn-area buffer radii in meters"
    airports_file: "Airport layer (optional)"
    airport_dists_km: "Comma-separated airport distances in km"
    ses_boundaries: "Census tract boundaries for tract assignment (optional)"
    ses_table: "Tract SES table, .rds (optional)"
    run_descriptive_stats: "Run describe.R on the final dataset"
    aws_config: "AWS config file for S3 access"
    aws_creds: "AWS credentials file for S3 access"
  }

  input {
    File? patient_csv
    String? patient_csv_s3
    Array[RasterBatch] raster_batches = []
    Array[DailyJob] daily_jobs = []
    Array[OverlayJob] overlay_jobs = []
    Array[BufferJob] buffer_jobs = []
    File? wui_file
    String wui_buffers = "2500,5000,10000"
    File? burn_file
    String burn_buffers = "10000,20000,50000,75000"
    File? airports_file
    String airport_dists_km = "2,5,10,15,20"
    File? ses_boundaries
    File? ses_table
    Boolean run_descriptive_stats = true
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

  # 5. Overlay jobs (link shapefiles)
  scatter (o in overlay_jobs) {
    call ww_geolink.link_shapefiles { input:
        points_csv = final_patient_file,
        layer = o.layer,
        layer_name = o.layer_name,
        fields = o.fields,
        rename = o.rename,
        dataset = o.dataset,
        year = o.year,
        multi = o.multi
    }
  }

  # 6. Buffer jobs (n facilities, n microplastics, n military facilities, etc.)
  scatter (buf in buffer_jobs) {
    call ww_geolink.summarize_buffer_data {
      input:
        points_csv = final_patient_file,
        layer = buf.layer,
        layer2 = buf.layer2,
        coast = buf.coast,
        mode = buf.mode,
        dists_km = buf.dists_km,
        id_field = buf.id_field,
        prefix = buf.prefix,
        dataset = buf.dataset
    }
  }

  # if WUI file, call WUI proportions task
  if (defined(wui_file)) {
    call ww_geolink.compute_wui_proportions {
      input:
        points_csv = final_patient_file,
        wui = select_first([wui_file]),
        buffers = wui_buffers
    }
  }

  # if burn file, call burn areas task
  if (defined(burn_file)) {
    call ww_geolink.compute_burn_areas {input:
        points_csv = final_patient_file,
        burns = select_first([burn_file]),
        buffers = burn_buffers
    }
  }

  # if airports file, call airports link task
  if (defined(airports_file)) {
    call ww_geolink.link_airport_data { input:
        points_csv = final_patient_file,
        airports = select_first([airports_file]),
        dists_km = airport_dists_km
    }
  }

  # if ses datasets, call link ses data
  if (defined(ses_boundaries) && defined(ses_table)) {
    call ww_geolink.link_ses_data { input:
        points_csv = final_patient_file,
        boundaries = select_first([ses_boundaries]),
        ses = select_first([ses_table])
    }
  }

  Array[File] single_extracts = select_all([
    compute_wui_proportions.result_csv,
    compute_burn_areas.result_csv,
    link_airport_data.result_csv,
    link_ses_data.result_csv
  ])

  # 5. Aggregate into the final dataset
  call ww_geolink.join_exposures { input:
      patient_base = final_patient_file,
      all_extracts = flatten([
        extract_raster_batch.result_csv,
        link_shapefiles.result_csv,
        summarize_buffer_data.result_csv,
        single_extracts
      ]),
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
