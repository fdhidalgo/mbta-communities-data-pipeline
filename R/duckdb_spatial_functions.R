# DuckDB Spatial Functions - Direct ingestion using ST_Read
# This file contains functions for high-performance spatial data ingestion
# using DuckDB's native spatial capabilities

#' Ingest spatial data directly into DuckDB using ST_Read
#' 
#' @param con DuckDB connection
#' @param source_path Path to spatial data source (gdb, shapefile, etc)
#' @param layer_name Optional layer name for multi-layer sources
#' @param table_name Name for the table in DuckDB
#' @param limit Optional limit for testing
#' @param geometry_column Name of geometry column (default: "geom")
#' @return Number of rows inserted
ingest_spatial_data <- function(con, 
                              source_path, 
                              layer_name = NULL,
                              table_name,
                              limit = NULL,
                              geometry_column = "geom") {
  
  # Build the ST_Read query
  if (!is.null(layer_name)) {
    # For geodatabases with specific layers
    read_query <- sprintf(
      "SELECT *, ST_GeomFromWKB(wkb_geometry) AS %s FROM ST_Read('%s', layer='%s')",
      geometry_column, source_path, layer_name
    )
  } else {
    # For single-layer formats like shapefiles
    read_query <- sprintf(
      "SELECT *, ST_GeomFromWKB(wkb_geometry) AS %s FROM ST_Read('%s')",
      geometry_column, source_path
    )
  }
  
  # Add limit if specified
  if (!is.null(limit)) {
    read_query <- paste(read_query, "LIMIT", as.integer(limit))
  }
  
  # Create table with the spatial data
  create_query <- sprintf(
    "CREATE OR REPLACE TABLE %s AS %s",
    table_name, read_query
  )
  
  message(sprintf("Ingesting spatial data into table: %s", table_name))
  
  tryCatch({
    dbExecute(con, create_query)
    
    # Get row count
    count <- dbGetQuery(con, sprintf("SELECT COUNT(*) as n FROM %s", table_name))[1,1]
    message(sprintf("Successfully ingested %d records", count))
    
    return(count)
  }, error = function(e) {
    stop(sprintf("Failed to ingest spatial data: %s", e$message))
  })
}

#' Create staging tables for all data sources
#' 
#' @param con DuckDB connection
#' @param config Pipeline configuration with test_mode and sample_size
#' @return List of table names created
create_staging_tables <- function(con, config) {
  
  tables_created <- list()
  
  # 1. Tax Parcels from geodatabase
  message("=== Ingesting Tax Parcels ===")
  tables_created$tax_parcels <- ingest_spatial_data(
    con = con,
    source_path = "data/raw/assessors_database/MassGIS_L3_Parcels.gdb",
    layer_name = "L3_TAXPAR_POLY",
    table_name = "stg_tax_parcels",
    limit = config$sample_size
  )
  
  # 2. MBTA Districts from shapefiles (glob pattern)
  message("=== Ingesting MBTA Districts ===")
  tables_created$districts <- ingest_spatial_data(
    con = con,
    source_path = "data/organized/mbta_districts/by_municipality/*.shp",
    table_name = "stg_mbta_districts",
    limit = config$sample_size
  )
  
  # 3. Assessor data (non-spatial) - still use ST_Read for consistency
  message("=== Ingesting Assessor Data ===")
  assessor_query <- sprintf(
    "CREATE OR REPLACE TABLE stg_assessor AS 
     SELECT * FROM ST_Read('%s', layer='L3_ASSESS') %s",
    "data/raw/assessors_database/MassGIS_L3_Parcels.gdb",
    if (!is.null(config$sample_size)) paste("LIMIT", config$sample_size) else ""
  )
  
  dbExecute(con, assessor_query)
  tables_created$assessor <- dbGetQuery(con, "SELECT COUNT(*) as n FROM stg_assessor")[1,1]
  message(sprintf("Successfully ingested %d assessor records", tables_created$assessor))
  
  return(tables_created)
}

#' Validate data integrity before creating final tables
#' 
#' @param con DuckDB connection
#' @return List with validation results
validate_data_integrity <- function(con) {
  
  validation_results <- list()
  
  message("=== Validating Data Integrity ===")
  
  # 1. Check for duplicate LOC_IDs in assessor data
  duplicates <- dbGetQuery(con, "
    SELECT LOC_ID, COUNT(*) as count
    FROM stg_assessor
    GROUP BY LOC_ID
    HAVING COUNT(*) > 1
    LIMIT 10
  ")
  
  validation_results$duplicate_loc_ids <- nrow(duplicates)
  if (validation_results$duplicate_loc_ids > 0) {
    message(sprintf("Warning: Found %d duplicate LOC_IDs in assessor data", 
                   validation_results$duplicate_loc_ids))
  }
  
  # 2. Check for orphaned assessor records
  orphans <- dbGetQuery(con, "
    SELECT COUNT(*) as orphan_count
    FROM stg_assessor a
    LEFT JOIN stg_tax_parcels p ON a.LOC_ID = p.LOC_ID
    WHERE p.LOC_ID IS NULL
  ")
  
  validation_results$orphaned_assessor_records <- orphans$orphan_count
  if (validation_results$orphaned_assessor_records > 0) {
    message(sprintf("Warning: Found %d assessor records with no matching tax parcel", 
                   validation_results$orphaned_assessor_records))
  }
  
  # 3. Check geometry validity
  invalid_geom <- dbGetQuery(con, "
    SELECT COUNT(*) as invalid_count
    FROM stg_tax_parcels
    WHERE NOT ST_IsValid(geom)
  ")
  
  validation_results$invalid_geometries <- invalid_geom$invalid_count
  if (validation_results$invalid_geometries > 0) {
    message(sprintf("Warning: Found %d invalid geometries in tax parcels", 
                   validation_results$invalid_geometries))
  }
  
  return(validation_results)
}

#' Create final tables with constraints from staging tables
#' 
#' @param con DuckDB connection
#' @param validation_results Results from validate_data_integrity
#' @return TRUE on success
create_final_tables <- function(con, validation_results) {
  
  message("=== Creating Final Tables ===")
  
  # Start transaction
  dbBegin(con)
  
  tryCatch({
    # 1. Create tax_parcels table
    dbExecute(con, "
      CREATE OR REPLACE TABLE tax_parcels (
        LOC_ID VARCHAR PRIMARY KEY,
        TOWN_ID INTEGER,
        MAP_PAR_ID VARCHAR,
        POLY_TYPE VARCHAR,
        MAP_NO VARCHAR,
        SHAPE_Length DOUBLE,
        SHAPE_Area DOUBLE,
        geom GEOMETRY
      )
    ")
    
    dbExecute(con, "
      INSERT INTO tax_parcels
      SELECT 
        LOC_ID, TOWN_ID, MAP_PAR_ID, POLY_TYPE, MAP_NO,
        SHAPE_Length, SHAPE_Area,
        CASE WHEN ST_IsValid(geom) THEN geom ELSE ST_MakeValid(geom) END as geom
      FROM stg_tax_parcels
    ")
    
    # 2. Create deduplicated assessor_data table
    dbExecute(con, "
      CREATE OR REPLACE TABLE assessor_data (
        LOC_ID VARCHAR PRIMARY KEY,
        TOWN_ID INTEGER,
        PROP_ID VARCHAR,
        FY INTEGER,
        USE_CODE VARCHAR,
        TOTAL_VAL REAL,
        LAND_VAL REAL,
        BLDG_VAL REAL,
        YEAR_BUILT INTEGER,
        SITE_ADDR VARCHAR,
        OWNER1 VARCHAR,
        FOREIGN KEY (LOC_ID) REFERENCES tax_parcels(LOC_ID)
      )
    ")
    
    # Insert deduplicated data
    dbExecute(con, "
      INSERT INTO assessor_data
      SELECT * FROM (
        SELECT 
          LOC_ID, TOWN_ID, PROP_ID, FY, USE_CODE,
          TOTAL_VAL, LAND_VAL, BLDG_VAL, YEAR_BUILT,
          SITE_ADDR, OWNER1,
          ROW_NUMBER() OVER (PARTITION BY LOC_ID ORDER BY FY DESC) as rn
        FROM stg_assessor
        WHERE LOC_ID IN (SELECT LOC_ID FROM tax_parcels)
      ) WHERE rn = 1
    ")
    
    # 3. Create mbta_districts table
    dbExecute(con, "
      CREATE OR REPLACE TABLE mbta_districts (
        district_id SERIAL PRIMARY KEY,
        -- Add other district columns as needed
        geom GEOMETRY
      )
    ")
    
    dbExecute(con, "
      INSERT INTO mbta_districts (geom)
      SELECT geom FROM stg_mbta_districts
    ")
    
    # Create spatial indices
    dbExecute(con, "CREATE INDEX idx_tax_parcels_geom ON tax_parcels USING RTREE(geom)")
    dbExecute(con, "CREATE INDEX idx_mbta_districts_geom ON mbta_districts USING RTREE(geom)")
    
    # Create other indices
    dbExecute(con, "CREATE INDEX idx_tax_parcels_town_id ON tax_parcels(TOWN_ID)")
    dbExecute(con, "CREATE INDEX idx_assessor_data_town_id ON assessor_data(TOWN_ID)")
    dbExecute(con, "CREATE INDEX idx_assessor_data_use_code ON assessor_data(USE_CODE)")
    
    # Commit transaction
    dbCommit(con)
    
    message("Final tables created successfully!")
    return(TRUE)
    
  }, error = function(e) {
    dbRollback(con)
    stop(sprintf("Failed to create final tables: %s", e$message))
  })
}

#' Main function to create MBTA database using DuckDB spatial capabilities
#' 
#' @param boundaries Municipal boundaries (for compatibility, not used in new approach)
#' @param districts MBTA districts (for compatibility, not used in new approach)
#' @param parcels Tax parcels (for compatibility, not used in new approach)
#' @param assessor Assessor data (for compatibility, not used in new approach)
#' @param metadata Shapefile metadata (for compatibility, not used in new approach)
#' @param db_path Path to DuckDB database file
#' @param config Pipeline configuration
#' @return Path to created database
create_mbta_database_spatial <- function(boundaries = NULL,
                                       districts = NULL,
                                       parcels = NULL,
                                       assessor = NULL,
                                       metadata = NULL,
                                       db_path = "data/processed/mbta_spatial.duckdb",
                                       config = list(test_mode = FALSE, sample_size = NULL)) {
  
  # Ensure output directory exists
  dir.create(dirname(db_path), recursive = TRUE, showWarnings = FALSE)
  
  # Remove existing database if it exists
  if (file.exists(db_path)) {
    file.remove(db_path)
  }
  
  # Create connection
  con <- dbConnect(duckdb(), db_path)
  on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)
  
  # Install and load spatial extension
  dbExecute(con, "INSTALL spatial; LOAD spatial;")
  message("DuckDB spatial extension loaded")
  
  # Create staging tables
  tables_created <- create_staging_tables(con, config)
  
  # Validate data integrity
  validation_results <- validate_data_integrity(con)
  
  # Create final tables with constraints
  create_final_tables(con, validation_results)
  
  # Drop staging tables to save space
  dbExecute(con, "DROP TABLE IF EXISTS stg_tax_parcels")
  dbExecute(con, "DROP TABLE IF EXISTS stg_assessor")
  dbExecute(con, "DROP TABLE IF EXISTS stg_mbta_districts")
  
  message(sprintf("Database created successfully at: %s", db_path))
  
  return(db_path)
}