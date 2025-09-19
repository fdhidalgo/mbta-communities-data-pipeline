library(targets)
library(tarchetypes)
library(crew)

# Source all custom functions from R directory
tar_source()

# Configure targets options
tar_option_set(
  packages = c(
    "targets",
    "tarchetypes",
    "crew",
    "mirai",
    "duckdb",
    "sf",
    "terra",
    "rmapshaper",
    "data.table",
    "dplyr",
    "purrr",
    "tibble",
    "readr",
    "qs",
    "paws.storage"
  ),
  controller = crew_controller_local(workers = 10),
  format = "qs",
  storage = "worker",
  retrieval = "worker",
  error = "continue",
  memory = "transient",
  garbage_collection = TRUE,
  repository = "aws",
  repository_meta = "aws",
  resources = tar_resources(
    aws = tar_resources_aws(
      bucket = "mbta-communities-targets-dhidalgo",
      prefix = "pipeline"
    )
  )
)

# Parallel processing is now handled by crew controller in tar_option_set()

# Define the targets pipeline
list(
  # Pipeline configuration target that all others depend on
  tar_target(
    name = pipeline_config,
    command = {
      list(
        sample_size = NULL
      )
    }
  ),
  
  # Use tar_files to track all shapefiles directly
  tar_files(
    name = shapefile_paths,
    command = list.files(
      "data/organized/mbta_districts/by_municipality",
      pattern = "\\.shp$",
      recursive = TRUE,
      full.names = TRUE
    )
  ),

  # Create inventory from tracked files
  tar_target(
    name = shapefile_inventory_data,
    command = tibble::tibble(
      file_path = shapefile_paths,
      file_name = basename(shapefile_paths),
      municipality = basename(dirname(shapefile_paths))
    ),
    format = "qs"
  ),

  # Municipality-level grouping
  tar_target(
    name = municipality_list,
    command = unique(shapefile_inventory_data$municipality),
    format = "qs"
  ),

  # Comprehensive metadata extraction using the fixed function
  tar_target(
    name = shapefile_metadata,
    command = process_shapefile_metadata(shapefile_paths),
    format = "qs"
  ),

  # Municipality-specific file grouping
  tar_target(
    name = municipality_files,
    command = {
      split(shapefile_inventory_data$file_path, shapefile_inventory_data$municipality)
    },
    format = "qs"
  ),

  # Comprehensive validation of all shapefiles
  tar_target(
    name = shapefile_validation_results,
    command = generate_validation_report(shapefile_paths),
    format = "qs"
  ),

  # Municipal Boundaries Integration Targets
  # These targets handle the integration of official MA municipal boundaries
  
  # Track the municipal boundaries geodatabase (keep local - directory with many files)
  tar_files(
    name = municipal_boundaries_gdb,
    command = "data/organized/municipal_boundaries/townssurvey_gdb/townssurvey.gdb",
    repository = "local"
  ),

  # Track the official MBTA communities list CSV
  tar_files(
    name = mbta_communities_csv,
    command = "data/raw/MBTA Communities Community Categories and Capacity Calculations for web_June2025.csv"
  ),
  
  # Read raw municipal boundaries from geodatabase
  tar_target(
    name = municipal_boundaries_raw,
    command = read_municipal_boundaries(
      gdb_path = municipal_boundaries_gdb,
      target_crs = "EPSG:26986"
    ),
    format = "qs"
  ),
  
  # Linearize municipal boundaries (cached step)
  tar_target(
    name = municipal_boundaries_linear,
    command = linearize_geometries(municipal_boundaries_raw),
    format = "qs"
  ),
  
  # Process linearized boundaries (filtering, validation, etc.)
  tar_target(
    name = municipal_boundaries_processed,
    command = {
      # Validate geometries after linearization
      boundaries_valid <- safe_make_valid(municipal_boundaries_linear)
      
      # Get MBTA communities list and filter
      mbta_communities <- get_mbta_communities_list()
      mbta_boundaries <- filter_to_mbta_communities(boundaries_valid, mbta_communities)
      
      # Create lookup tables
      municipality_lookup <- create_municipality_lookup(mbta_boundaries, include_geometry = FALSE)
      municipality_lookup_with_geom <- create_municipality_lookup(mbta_boundaries, include_geometry = TRUE)
      
      # Return all processed data
      list(
        all_boundaries = boundaries_valid,
        mbta_boundaries = mbta_boundaries,
        municipality_lookup = municipality_lookup,
        municipality_lookup_with_geom = municipality_lookup_with_geom,
        mbta_communities_list = mbta_communities
      )
    },
    format = "qs"
  ),
  
  # Extract MBTA communities boundaries specifically
  tar_target(
    name = mbta_municipal_boundaries,
    command = municipal_boundaries_processed$mbta_boundaries,
    format = "qs"
  ),
  
  # Create municipality lookup table with TOWN_ID as primary key
  tar_target(
    name = municipality_lookup_table,
    command = municipal_boundaries_processed$municipality_lookup,
    format = "qs"
  ),
  
  # Create municipality lookup with geometry for spatial operations
  tar_target(
    name = municipality_lookup_with_geometry,
    command = municipal_boundaries_processed$municipality_lookup_with_geom,
    format = "qs"
  ),
  
  
  # Validate spatial relationships between municipal boundaries and MBTA districts
  tar_target(
    name = municipal_district_validation,
    command = load_and_validate_districts(municipality_list, municipality_files, mbta_municipal_boundaries),
    format = "qs"
  ),
  
  # Process raw MBTA district geometries into a single SF object
  tar_target(
    name = mbta_district_geometries_raw,
    command = process_mbta_district_geometries(municipality_list, municipality_files, mbta_municipal_boundaries),
    format = "qs"
  ),
  
  # Linearize district geometries (cached step)
  tar_target(
    name = mbta_district_geometries,
    command = linearize_geometries(mbta_district_geometries_raw),
    format = "qs"
  ),
  
  # Filter to municipalities with compliant zones (those with district shapefiles)
  tar_target(
    name = compliant_municipalities,
    command = filter_compliant_municipalities(municipality_lookup_table, mbta_district_geometries),
    format = "qs"
  ),
  
  # Create comprehensive spatial data index for TOWN_ID joins
  tar_target(
    name = spatial_data_index,
    command = create_spatial_data_index(municipality_lookup_table, municipality_list, municipal_district_validation),
    format = "qs"
  ),
  
  # Assessor Database Integration Targets
  # These targets handle the import and processing of MassGIS Level 3 parcel data
  
  # Track the assessor geodatabase (keep local - directory with many files)
  tar_files(
    name = assessor_geodatabase_files,
    command = "data/raw/assessors_database/MassGIS_L3_Parcels.gdb",
    repository = "local"
  ),
  
  # Import lookup tables (these don't need TOWN_ID filtering)
  tar_target(
    name = assessor_lookup_tables,
    command = import_lookup_tables("data/raw/assessors_database/MassGIS_L3_Parcels.gdb"),
    format = "qs",
    repository = "local"
  ),
  
  # Import raw tax parcel polygons filtered to MBTA communities
  tar_target(
    name = mbta_tax_parcels_raw,
    command = import_taxpar_polygons(
      gdb_path = "data/raw/assessors_database/MassGIS_L3_Parcels.gdb",
      mbta_town_ids = municipality_lookup_table$TOWN_ID,
      target_crs = "EPSG:26986",
      limit = pipeline_config$sample_size
    ),
    format = "qs",
    repository = "local"
  ),
  
  # Linearize tax parcels (cached step)
  tar_target(
    name = mbta_tax_parcels,
    command = linearize_geometries(mbta_tax_parcels_raw),
    format = "qs",
    repository = "local"
  ),
  
  # Import assessor extract data filtered to MBTA communities
  tar_target(
    name = mbta_assessor_data,
    command = import_assessor_table(
      gdb_path = "data/raw/assessors_database/MassGIS_L3_Parcels.gdb",
      mbta_town_ids = municipality_lookup_table$TOWN_ID,
      limit = pipeline_config$sample_size
    ),
    format = "qs",
    repository = "local"
  ),
  
  # NOTE: L3_OTHLEG_POLY and L3_MISC_POLY targets removed to focus on core MBTA compliance data
  # L3_OTHLEG_POLY (other legal interests) - deferred for future detailed analysis if needed
  # L3_MISC_POLY (miscellaneous polygons) - removed as building footprints/water features 
  # are available from better sources and not essential for zoning compliance analysis
  
  # Validate assessor data quality and linkages
  tar_target(
    name = assessor_data_validation,
    command = validate_assessor_data_quality(
      taxpar_data = mbta_tax_parcels,
      assessor_data = mbta_assessor_data,
      municipality_lookup = municipality_lookup_table
    ),
    format = "qs",
    repository = "local"
  ),
  
  # Generate assessor data summary report
  tar_target(
    name = assessor_summary_report,
    command = generate_assessor_summary_report(
      validation_results = assessor_data_validation,
      output_file = "data/processed/assessor_data_summary.csv"
    ),
    format = "qs",
    repository = "local"
  ),
  
  # Update spatial data index to include assessor data availability
  tar_target(
    name = spatial_data_index_with_assessor,
    command = enhance_index_with_assessor(spatial_data_index, mbta_assessor_data, mbta_tax_parcels, assessor_data_validation),
    format = "qs",
    repository = "local"
  ),
  
  # Create final spatial index with only compliant municipalities
  tar_target(
    name = final_spatial_index,
    command = create_final_spatial_index(spatial_data_index_with_assessor, compliant_municipalities),
    format = "qs",
    repository = "local"
  ),
  
  # DuckDB Spatial Database Target
  # This target creates a DuckDB database with all spatial data loaded
  
  tar_target(
    name = mbta_duckdb,
    command = {
      # Use traditional R-based approach
      db_path <- create_mbta_database(
        boundaries = mbta_municipal_boundaries,
        districts = mbta_district_geometries,
        parcels = mbta_tax_parcels,
        assessor = mbta_assessor_data,
        metadata = shapefile_metadata,
        db_path = "data/processed/mbta_spatial.duckdb"
      )

      # Return the path for downstream targets
      return(db_path)
    },
    format = "file",
    repository = "local"
  ),

  # S3 Database Publishing Target
  # Uploads the DuckDB database to S3 for handoff to Shiny application
  tar_target(
    name = publish_database_to_s3,
    command = {
      # Upload the database to S3 for app consumption
      s3_result <- upload_database_to_s3(
        db_path = mbta_duckdb,
        bucket = "mbta-communities-targets-dhidalgo",
        key = "releases/mbta_spatial.duckdb",
        create_metadata = TRUE
      )

      message("Database published to: ", s3_result$path)
      message("File size: ", s3_result$file_size_mb, " MB")
      if (!is.null(s3_result$metadata_path)) {
        message("Metadata available at: ", s3_result$metadata_path)
      }

      return(s3_result)
    },
    format = "qs",
    repository = "aws"
    # Default cue behavior: only runs when mbta_duckdb changes
  )
)
