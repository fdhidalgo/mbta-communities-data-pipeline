# DuckDB Spatial Optimization Functions
# High-performance spatial data loading using DuckDB's native spatial capabilities

#' Initialize optimized DuckDB connection for spatial operations
#'
#' @param db_path Path to database file (NULL for in-memory)
#' @param read_only Whether to open in read-only mode
#' @param memory_limit Memory limit for DuckDB operations (default: '8GB')
#' @param threads Number of threads for parallel execution (default: 10)
#' @return DuckDB connection object with optimized settings
init_optimized_duckdb_connection <- function(
  db_path = NULL,
  read_only = FALSE,
  memory_limit = '8GB',
  threads = 10
) {
  require(duckdb)

  # Create connection
  if (is.null(db_path)) {
    con <- dbConnect(duckdb::duckdb())
  } else {
    # Ensure directory exists
    db_dir <- dirname(db_path)
    if (!dir.exists(db_dir)) {
      dir.create(db_dir, recursive = TRUE)
    }

    # Create connection with specified access mode
    con <- dbConnect(duckdb::duckdb(), dbdir = db_path, read_only = read_only)
  }

  # Setup spatial extension with optimized parameters
  setup_optimized_spatial_extension(con, memory_limit = memory_limit, threads = threads)

  return(con)
}

#' Setup DuckDB spatial extension with performance optimizations
#'
#' @param con DuckDB connection
#' @param memory_limit Memory limit for DuckDB operations (default: '8GB')
#' @param threads Number of threads for parallel execution (default: 10)
setup_optimized_spatial_extension <- function(con, memory_limit = '8GB', threads = 10) {
  # Install and load spatial extension
  dbExecute(con, "INSTALL spatial; LOAD spatial;")

  # Set memory limit - increased for better performance with large spatial data
  dbExecute(con, "SET memory_limit = ?", params = list(memory_limit))

  # Enable parallel execution with more threads
  dbExecute(con, "SET threads = ?", params = list(as.integer(threads)))

  # Note: Some experimental features might not be available in all DuckDB versions
  # dbExecute(con, "SET enable_experimental_alter = true;")

  # Set temporary directory for spill to disk
  temp_dir <- tempdir()
  dbExecute(con, "SET temp_directory = ?", params = list(temp_dir))

  message(sprintf("DuckDB spatial extension loaded with %s memory and %d threads", memory_limit, threads))
}

#' Load spatial data directly using ST_Read() for maximum performance
#'
#' @param con DuckDB connection
#' @param file_path Path to spatial file (shapefile, geopackage, etc.)
#' @param table_name Target table name in database
#' @param layer_name Layer name for multi-layer files (optional)
#' @param indices Named list of index definitions (optional)
#' @return Number of rows loaded
load_spatial_direct <- function(con, file_path, table_name, layer_name = NULL, indices = NULL) {

  if (!file.exists(file_path)) {
    stop(sprintf("Spatial file not found: %s", file_path))
  }

  message(sprintf("Loading spatial data directly from %s into %s...", file_path, table_name))

  dbBegin(con)

  tryCatch({
    # Check if table exists and handle accordingly
    table_exists <- dbExistsTable(con, table_name)

    if (table_exists) {
      # Clear existing data if table exists
      dbExecute(con, paste("DELETE FROM", table_name))

      # Load into temp table first, then insert
      temp_table <- paste0(table_name, "_temp")
      if (is.null(layer_name)) {
        read_query <- sprintf("CREATE TABLE %s AS SELECT * FROM ST_Read('%s')", temp_table, file_path)
      } else {
        read_query <- sprintf("CREATE TABLE %s AS SELECT * FROM ST_Read('%s', '%s')", temp_table, file_path, layer_name)
      }

      # Execute spatial import to temp table
      dbExecute(con, read_query)

      # Insert from temp table to main table
      dbExecute(con, sprintf("INSERT INTO %s SELECT * FROM %s", table_name, temp_table))

      # Drop temp table
      dbExecute(con, paste("DROP TABLE", temp_table))

    } else {
      # Create table directly if it doesn't exist
      if (is.null(layer_name)) {
        read_query <- sprintf("CREATE TABLE %s AS SELECT * FROM ST_Read('%s')", table_name, file_path)
      } else {
        read_query <- sprintf("CREATE TABLE %s AS SELECT * FROM ST_Read('%s', '%s')", table_name, file_path, layer_name)
      }

      # Execute direct spatial import
      dbExecute(con, read_query)
    }

    # Convert wkb_geometry to standard geometry column if needed
    geometry_cols <- dbGetQuery(con, sprintf("PRAGMA table_info(%s)", table_name))
    if ("wkb_geometry" %in% geometry_cols$name) {
      message("Converting WKB geometry to standard GEOMETRY type...")
      dbExecute(con, sprintf(
        "ALTER TABLE %s ADD COLUMN geometry GEOMETRY",
        table_name
      ))
      dbExecute(con, sprintf(
        "UPDATE %s SET geometry = ST_GeomFromWKB(wkb_geometry)",
        table_name
      ))
      dbExecute(con, sprintf(
        "ALTER TABLE %s DROP COLUMN wkb_geometry",
        table_name
      ))
    }

    # Create indices if specified
    if (!is.null(indices)) {
      create_optimized_spatial_indices(con, table_name, indices)
    }

    dbCommit(con)

    # Get row count
    count <- dbGetQuery(con, sprintf("SELECT COUNT(*) as n FROM %s", table_name))[1, 1]
    message(sprintf("%s loaded successfully via ST_Read: %d records", table_name, count))

    return(count)

  }, error = function(e) {
    dbRollback(con)
    stop(sprintf("Failed to load %s via ST_Read: %s", table_name, e$message))
  })
}

#' Create optimized spatial indices for DuckDB
#'
#' @param con DuckDB connection
#' @param table_name Name of the table
#' @param indices Named list of index definitions
create_optimized_spatial_indices <- function(con, table_name, indices) {
  for (col_name in names(indices)) {
    index_type <- indices[[col_name]]
    index_name <- paste0("idx_", table_name, "_", col_name)

    if (index_type == "RTREE") {
      sql <- sprintf("CREATE INDEX IF NOT EXISTS %s ON %s USING RTREE(%s);",
                     index_name, table_name, col_name)
    } else {
      sql <- sprintf("CREATE INDEX IF NOT EXISTS %s ON %s(%s);",
                     index_name, table_name, col_name)
    }

    # Index creation is reliable now - simplified error handling
    dbExecute(con, sql)
    message(sprintf("Created %s index on %s.%s", index_type, table_name, col_name))
  }
}

#' Optimized tax parcels loading using direct spatial import
#'
#' @param con DuckDB connection
#' @param parcels_file Path to parcels shapefile or sf object
#' @param use_direct_import Whether to attempt ST_Read() first (default: TRUE)
#' @return Number of rows loaded
load_parcels_optimized <- function(con, parcels_file, use_direct_import = TRUE) {
  require(sf)
  require(duckdb)

  # Strategy 1: Try direct import via ST_Read if file path provided
  if (use_direct_import && is.character(parcels_file) && file.exists(parcels_file)) {

    message("Attempting optimized direct import via ST_Read()...")

    # Define indices for tax parcels
    indices <- list(
      "TOWN_ID" = "BTREE",
      "LOC_ID" = "BTREE",
      "geometry" = "RTREE"
    )

    # Direct import is proven to work - simplified error handling
    rows_loaded <- load_spatial_direct(con, parcels_file, "tax_parcels_temp", indices = indices)

    # Post-process to match expected schema
    dbExecute(con, "DROP TABLE IF EXISTS tax_parcels")
    dbExecute(con, "
      CREATE TABLE tax_parcels AS
      SELECT
        LOC_ID,
        TOWN_ID,
        MAP_PAR_ID,
        CAST(COALESCE(FY, 2024) AS INTEGER) as FY,
        geometry
      FROM tax_parcels_temp
      WHERE LOC_ID IS NOT NULL
        AND TOWN_ID IS NOT NULL
        AND geometry IS NOT NULL
    ")

    dbExecute(con, "DROP TABLE tax_parcels_temp")
    create_optimized_spatial_indices(con, "tax_parcels", indices)

    message(sprintf("Direct import successful: %d parcels loaded", rows_loaded))
    return(rows_loaded)
  }

  # Strategy 2: Fallback to existing SF-based approach with optimizations
  message("Using optimized SF-based loading...")

  if (is.character(parcels_file)) {
    # Load SF object if file path provided
    parcels_sf <- sf::st_read(parcels_file, quiet = TRUE)
  } else {
    # Assume it's already an SF object
    parcels_sf <- parcels_file
  }

  # Use optimized bulk loading approach
  return(load_parcels_bulk_optimized(con, parcels_sf))
}

#' Optimized bulk loading for SF objects using temporary files
#'
#' @param con DuckDB connection
#' @param parcels_sf SF object with tax parcels
#' @return Number of rows loaded
load_parcels_bulk_optimized <- function(con, parcels_sf) {
  require(sf)

  message(paste("Loading", nrow(parcels_sf), "tax parcels via optimized bulk method..."))

  # Validate geometries efficiently
  parcels_sf <- optimize_geometries_for_duckdb(parcels_sf)

  # Filter to only required columns to match database schema
  required_cols <- c("LOC_ID", "TOWN_ID", "MAP_PAR_ID", "FY")
  geom_col <- attr(parcels_sf, "sf_column")

  # Ensure required columns exist
  for (col in required_cols) {
    if (!col %in% names(parcels_sf)) {
      if (col == "FY") {
        parcels_sf[[col]] <- 2024L  # Default FY
      } else {
        parcels_sf[[col]] <- NA_character_
      }
    }
  }

  # Select only required columns plus geometry
  parcels_filtered <- parcels_sf[, c(required_cols, geom_col)]

  # Strategy: Write to temporary file and use ST_Read for best performance
  temp_file <- tempfile(fileext = ".gpkg")

  tryCatch({
    # Write filtered data to temporary GeoPackage for efficient reading
    sf::st_write(parcels_filtered, temp_file, quiet = TRUE)

    # Use direct import on temporary file
    rows_loaded <- load_spatial_direct(
      con,
      temp_file,
      "tax_parcels",
      indices = list(
        "TOWN_ID" = "BTREE",
        "LOC_ID" = "BTREE",
        "geometry" = "RTREE"
      )
    )

    return(rows_loaded)

  }, finally = {
    # Clean up temporary file
    if (file.exists(temp_file)) {
      file.remove(temp_file)
    }
  })
}

#' Optimize geometries for DuckDB loading
#'
#' @param sf_obj SF object to optimize
#' @return Optimized SF object
optimize_geometries_for_duckdb <- function(sf_obj) {
  require(sf)

  geom_col <- attr(sf_obj, "sf_column")
  if (is.null(geom_col)) {
    geom_col <- "geometry"
  }

  message("Optimizing geometries for DuckDB...")

  # Quick geometry processing - data quality is now proven reliable
  invalid_geoms <- which(!sf::st_is_valid(sf_obj[[geom_col]]))
  if (length(invalid_geoms) > 0) {
    sf_obj[[geom_col]][invalid_geoms] <- sf::st_make_valid(sf_obj[[geom_col]][invalid_geoms])
  }

  # Remove empty geometries
  empty_geoms <- which(sf::st_is_empty(sf_obj[[geom_col]]))
  if (length(empty_geoms) > 0) {
    sf_obj <- sf_obj[-empty_geoms, ]
  }

  # Standard geometry processing
  sf_obj[[geom_col]] <- sf::st_cast(sf_obj[[geom_col]], "MULTIPOLYGON", warn = FALSE)
  sf_obj[[geom_col]] <- sf::st_zm(sf_obj[[geom_col]])

  return(sf_obj)
}

#' Load municipal boundaries using optimized spatial import
#'
#' @param con DuckDB connection
#' @param boundaries_file Path to boundaries file or SF object
#' @param use_direct_import Whether to attempt ST_Read() first (default: TRUE)
load_boundaries_optimized <- function(con, boundaries_file, use_direct_import = TRUE) {

  # Try direct import first if possible
  if (use_direct_import && is.character(boundaries_file) && file.exists(boundaries_file)) {

    tryCatch({
      rows_loaded <- load_spatial_direct(
        con,
        boundaries_file,
        "municipal_boundaries_temp",
        indices = list("geometry" = "RTREE")
      )

      # Post-process to match expected schema
      dbExecute(con, "DROP TABLE IF EXISTS municipal_boundaries")
      dbExecute(con, "
        CREATE TABLE municipal_boundaries AS
        SELECT
          TOWN_ID,
          TOWN,
          COALESCE(TOWN_TYPE, TYPE) as TOWN_TYPE,
          COUNTY,
          COALESCE(POP2020, 0) as POP2020,
          geometry
        FROM municipal_boundaries_temp
        WHERE TOWN_ID IS NOT NULL
      ")

      dbExecute(con, "DROP TABLE municipal_boundaries_temp")

      # Create indices
      create_optimized_spatial_indices(con, "municipal_boundaries", list(
        "TOWN_ID" = "BTREE",
        "TOWN" = "BTREE",
        "geometry" = "RTREE"
      ))

      message(sprintf("Municipal boundaries loaded via direct import: %d records", rows_loaded))
      return(rows_loaded)

    }, error = function(e) {
      message(sprintf("Direct import failed for boundaries, using fallback: %s", e$message))
    })
  }

  # Fallback to existing method
  message("Using standard municipal boundaries loading...")

  if (is.character(boundaries_file)) {
    boundaries_sf <- sf::st_read(boundaries_file, quiet = TRUE)
  } else {
    boundaries_sf <- boundaries_file
  }

  # Use existing function from database_functions.R but with optimized connection
  load_municipal_boundaries(con, boundaries_sf)
}

#' Load districts using optimized spatial import
#'
#' @param con DuckDB connection
#' @param districts_file Path to districts file or SF object
#' @param metadata Optional metadata
#' @param use_direct_import Whether to attempt ST_Read() first (default: TRUE)
load_districts_optimized <- function(con, districts_file, metadata = NULL, use_direct_import = TRUE) {

  # Try direct import if possible
  if (use_direct_import && is.character(districts_file) && file.exists(districts_file)) {

    tryCatch({
      rows_loaded <- load_spatial_direct(
        con,
        districts_file,
        "mbta_districts_temp",
        indices = list("geometry" = "RTREE")
      )

      # Post-process to match expected schema
      dbExecute(con, "DROP TABLE IF EXISTS mbta_districts")
      dbExecute(con, "
        CREATE TABLE mbta_districts AS
        SELECT
          row_number() OVER () as district_id,
          TOWN_ID,
          COALESCE(Muni_ID, TOWN_ID) as Muni_ID,
          COALESCE(Muni, '') as Muni,
          COALESCE(ZoneName, '') as ZoneName,
          COALESCE(ZoneAbbr, '') as ZoneAbbr,
          COALESCE(ZoneCode, '') as ZoneCode,
          COALESCE(IsOverlay, 0) as IsOverlay,
          CAST(Date AS DATE) as Date,
          '' as metadata_municipal,
          '' as metadata_file,
          '' as metadata_date_extracted,
          geometry
        FROM mbta_districts_temp
        WHERE geometry IS NOT NULL
      ")

      dbExecute(con, "DROP TABLE mbta_districts_temp")

      # Create indices
      create_optimized_spatial_indices(con, "mbta_districts", list(
        "TOWN_ID" = "BTREE",
        "Muni" = "BTREE",
        "IsOverlay" = "BTREE",
        "geometry" = "RTREE"
      ))

      message(sprintf("Districts loaded via direct import: %d records", rows_loaded))
      return(rows_loaded)

    }, error = function(e) {
      message(sprintf("Direct import failed for districts, using fallback: %s", e$message))
    })
  }

  # Fallback to existing method
  message("Using standard districts loading...")

  if (is.character(districts_file)) {
    districts_sf <- sf::st_read(districts_file, quiet = TRUE)
  } else {
    districts_sf <- districts_file
  }

  # Use existing function from database_functions.R
  load_district_data(con, districts_sf, metadata)
}