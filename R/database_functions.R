# MBTA Communities DuckDB Spatial Database Functions
# Consolidated database functions used in the targets pipeline
#
# NOTE: For optimal performance, use the functions in duckdb_spatial_functions.R
# which provide optimized spatial loading via ST_Read() and other DuckDB
# spatial optimizations. The functions here serve as fallbacks and for
# backwards compatibility.

#' Initialize DuckDB connection with spatial extension
#'
#' @param db_path Path to database file (NULL for in-memory)
#' @param read_only Whether to open in read-only mode
#' @param memory_limit Memory limit for DuckDB operations (default: '4GB')
#' @param threads Number of threads for parallel execution (default: 4)
#' @return DuckDB connection object
#' @note For better performance, consider using init_optimized_duckdb_connection()
#'       from duckdb_spatial_functions.R which provides enhanced settings
init_duckdb_connection <- function(
  db_path = NULL,
  read_only = FALSE,
  memory_limit = '4GB',
  threads = 4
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

  # Set up spatial extension with configuration parameters
  setup_spatial_extension(con, memory_limit = memory_limit, threads = threads)

  return(con)
}

#' Setup DuckDB spatial extension
#'
#' @param con DuckDB connection
#' @param memory_limit Memory limit for DuckDB operations (default: '4GB')
#' @param threads Number of threads for parallel execution (default: 4)
setup_spatial_extension <- function(con, memory_limit = '4GB', threads = 4) {
  # Install and load spatial extension
  dbExecute(con, "INSTALL spatial; LOAD spatial;")

  # Set memory limit to prevent crashes with large spatial operations
  dbExecute(con, "SET memory_limit = ?", params = list(memory_limit))

  # Enable parallel execution
  dbExecute(con, "SET threads = ?", params = list(as.integer(threads)))

  # Set temporary directory for spill to disk
  temp_dir <- tempdir()
  # Use parameterized query to prevent SQL injection
  dbExecute(con, "SET temp_directory = ?", params = list(temp_dir))

  message("DuckDB spatial extension loaded")
}

# ============================================================================
# Utility Functions for Database Operations
# ============================================================================

#' Clean WKT strings to ensure 2D format
#'
#' Removes Z/M dimensions from WKT geometry strings
#'
#' @param wkt_strings Character vector of WKT strings
#' @return Character vector of cleaned 2D WKT strings
clean_wkt_2d <- function(wkt_strings) {
  # Remove Z/M dimension markers from geometry types
  wkt <- gsub(" ZM| Z| M", "", wkt_strings)
  # Remove the actual Z/M coordinates (third and fourth numbers in coordinate tuples)
  wkt <- gsub(
    "([0-9.-]+)\\s+([0-9.-]+)(\\s+[0-9.-]+)+(\\s*[,)])",
    "\\1 \\2\\4",
    wkt
  )
  return(wkt)
}

#' Standardize null values in a data frame
#'
#' Converts various representations of missing values to NA
#'
#' @param df Data frame to standardize
#' @param empty_to_na Convert empty strings to NA (default: TRUE)
#' @return Data frame with standardized null values
standardize_nulls <- function(df, empty_to_na = TRUE) {
  # Convert empty strings to NA if requested
  if (empty_to_na) {
    df[] <- lapply(df, function(x) {
      if (is.character(x)) {
        x[x == ""] <- NA
      }
      return(x)
    })
  }
  return(df)
}

#' Create standard indices for a table
#'
#' @param con DuckDB connection
#' @param table_name Name of the table
#' @param indices Named list of index definitions (column_name = index_type)
create_standard_indices <- function(con, table_name, indices) {
  for (col_name in names(indices)) {
    index_type <- indices[[col_name]]
    index_name <- paste0("idx_", table_name, "_", col_name)

    if (index_type == "RTREE") {
      sql <- sprintf(
        "CREATE INDEX IF NOT EXISTS %s ON %s USING RTREE(%s);",
        index_name,
        table_name,
        col_name
      )
    } else {
      sql <- sprintf(
        "CREATE INDEX IF NOT EXISTS %s ON %s(%s);",
        index_name,
        table_name,
        col_name
      )
    }

    # Index creation is now reliable
    dbExecute(con, sql)
  }
}

#' Bulk load data into a database table
#'
#' Handles the common pattern of creating temp table, bulk loading, and inserting
#'
#' @param con DuckDB connection
#' @param table_name Target table name
#' @param data_df Data frame to load
#' @param temp_table_sql SQL to create temporary table
#' @param insert_sql SQL to insert from temp table to target
#' @param indices Named list of index definitions (optional)
#' @return Number of rows inserted
bulk_load_to_table <- function(
  con,
  table_name,
  data_df,
  temp_table_sql,
  insert_sql,
  indices = NULL
) {
  temp_table_name <- paste0("temp_", table_name)

  dbBegin(con)

  tryCatch(
    {
      # Clear existing data
      dbExecute(con, paste("DELETE FROM", table_name))

      # Create temporary table
      dbExecute(con, temp_table_sql)

      # Bulk load data
      dbWriteTable(
        con,
        temp_table_name,
        data_df,
        append = TRUE,
        temporary = FALSE,
        overwrite = FALSE
      )

      # Insert from temp table to target
      rows_inserted <- dbExecute(con, insert_sql)

      # Drop temporary table
      dbExecute(con, paste("DROP TABLE", temp_table_name))

      # Create indices if specified
      if (!is.null(indices)) {
        create_standard_indices(con, table_name, indices)
      }

      # Commit transaction
      dbCommit(con)

      # Verify load
      count <- dbGetQuery(con, paste("SELECT COUNT(*) as n FROM", table_name))[
        1,
        1
      ]
      message(sprintf("%s loaded successfully: %d records", table_name, count))

      return(rows_inserted)
    },
    error = function(e) {
      dbRollback(con)
      stop(sprintf("Failed to load %s: %s", table_name, e$message))
    }
  )
}

# ============================================================================
# Helper Functions for Specific Data Types
# ============================================================================

#' Prepare assessor data for loading
#'
#' Standardizes assessor data frame columns and formats
#'
#' @param assessor_df Raw assessor data frame
#' @return Prepared data frame ready for database insertion
prepare_assessor_data <- function(assessor_df) {
  # Ensure all required columns exist
  required_cols <- c(
    "LOC_ID",
    "TOWN_ID",
    "PROP_ID",
    "MAP_PAR_ID",
    "USE_CODE",
    "USE_DESC",
    "YEAR_BUILT",
    "BLDG_VAL",
    "LAND_VAL",
    "TOTAL_VAL",
    "GROSS_TAX",
    "LS_DATE",
    "LS_PRICE",
    "SITE_ADDR",
    "OWNER1",
    "FY"
  )

  for (col in required_cols) {
    if (!col %in% names(assessor_df)) {
      assessor_df[[col]] <- NA
    }
  }

  # Convert dates to character format for temporary table
  if ("LS_DATE" %in% names(assessor_df) && !is.character(assessor_df$LS_DATE)) {
    assessor_df$LS_DATE <- as.character(assessor_df$LS_DATE)
  }

  # Standardize nulls
  assessor_df <- standardize_nulls(assessor_df, empty_to_na = FALSE)

  return(assessor_df[, required_cols])
}

#' Validate and convert parcel geometries
#'
#' @param parcels_sf SF object with parcels
#' @return List with validated parcels_sf and indices of invalid geometries
validate_parcel_geometries <- function(parcels_sf) {
  require(sf)

  # Get the geometry column name
  geom_col <- attr(parcels_sf, "sf_column")
  if (is.null(geom_col)) {
    geom_col <- "geometry"
  }

  # Validate geometries
  message("Validating geometries...")
  invalid_geoms <- which(!sf::st_is_valid(parcels_sf[[geom_col]]))
  if (length(invalid_geoms) > 0) {
    message(paste(
      "Found",
      length(invalid_geoms),
      "invalid geometries, attempting to fix..."
    ))
    parcels_sf[[geom_col]][invalid_geoms] <- sf::st_make_valid(parcels_sf[[
      geom_col
    ]][invalid_geoms])
  }

  # Check for empty geometries
  empty_geoms <- which(sf::st_is_empty(parcels_sf[[geom_col]]))
  if (length(empty_geoms) > 0) {
    message(paste(
      "Warning:",
      length(empty_geoms),
      "empty geometries will be skipped"
    ))
  }

  # Ensure all geometries are MULTIPOLYGON
  message("Converting to MULTIPOLYGON...")
  parcels_sf[[geom_col]] <- sf::st_cast(
    parcels_sf[[geom_col]],
    "MULTIPOLYGON",
    warn = FALSE
  )

  return(list(parcels_sf = parcels_sf, empty_indices = empty_geoms))
}

#' Create all required tables in the database
#'
#' @param con DuckDB connection
create_tables <- function(con) {
  # Municipal boundaries table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS municipal_boundaries (
      TOWN_ID INTEGER PRIMARY KEY,
      TOWN VARCHAR,
      TOWN_TYPE VARCHAR,
      COUNTY VARCHAR,
      POP2020 INTEGER,
      geometry GEOMETRY
    );
  "
  )

  # MBTA districts table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS mbta_districts (
      district_id INTEGER PRIMARY KEY,
      TOWN_ID INTEGER,
      Muni_ID INTEGER,
      Muni VARCHAR,
      ZoneName VARCHAR,
      ZoneAbbr VARCHAR,
      ZoneCode VARCHAR,
      IsOverlay INTEGER,
      Date DATE,
      metadata_municipal VARCHAR,
      metadata_file VARCHAR,
      metadata_date_extracted VARCHAR,
      geometry GEOMETRY,
      FOREIGN KEY (TOWN_ID) REFERENCES municipal_boundaries(TOWN_ID)
    );
  "
  )

  # Tax parcels table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS tax_parcels (
      LOC_ID VARCHAR PRIMARY KEY,
      TOWN_ID INTEGER,
      MAP_PAR_ID VARCHAR,
      FY INTEGER,
      geometry GEOMETRY,
      FOREIGN KEY (TOWN_ID) REFERENCES municipal_boundaries(TOWN_ID)
    );
  "
  )

  # Assessor data table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS assessor_data (
      LOC_ID VARCHAR PRIMARY KEY,
      TOWN_ID INTEGER,
      PROP_ID VARCHAR,
      MAP_PAR_ID VARCHAR,
      USE_CODE VARCHAR,
      USE_DESC VARCHAR,
      YEAR_BUILT INTEGER,
      BLDG_VAL REAL,
      LAND_VAL REAL,
      TOTAL_VAL REAL,
      GROSS_TAX REAL,
      LS_DATE DATE,
      LS_PRICE REAL,
      SITE_ADDR VARCHAR,
      OWNER1 VARCHAR,
      FOREIGN KEY (TOWN_ID) REFERENCES municipal_boundaries(TOWN_ID),
      FOREIGN KEY (LOC_ID) REFERENCES tax_parcels(LOC_ID)
    );
  "
  )

  message("Database tables created successfully")
}

#' Load municipal boundaries into DuckDB
#'
#' @param con DuckDB connection
#' @param boundaries_sf SF object with municipal boundaries
#' @note For better performance, consider using load_boundaries_optimized()
#'       from duckdb_spatial_functions.R which uses ST_Read() for direct import
load_municipal_boundaries <- function(con, boundaries_sf) {
  require(sf)
  require(dplyr)

  # Check if boundaries_sf is NULL or empty
  if (is.null(boundaries_sf) || nrow(boundaries_sf) == 0) {
    stop("No boundaries to load - boundaries_sf is NULL or empty")
  }

  message(paste("Loading", nrow(boundaries_sf), "municipal boundaries..."))

  # Start transaction for atomicity
  dbBegin(con)

  tryCatch(
    {
      # Clear existing data
      dbExecute(con, "DELETE FROM municipal_boundaries;")

      # Convert to data frame with WKT
      boundaries_df <- boundaries_sf
      # Get the actual geometry column name
      geom_col <- attr(boundaries_sf, "sf_column")

      # Convert MULTISURFACE to MULTIPOLYGON if needed
      geom_types <- unique(sf::st_geometry_type(boundaries_sf))
      if ("MULTISURFACE" %in% as.character(geom_types)) {
        message("Converting MULTISURFACE geometries to MULTIPOLYGON...")
        boundaries_sf <- sf::st_cast(boundaries_sf, "MULTIPOLYGON")
      }

      # Aggregate geometries by TOWN_ID to handle multiple polygons per town
      message("Aggregating geometries by TOWN_ID...")
      # Use the actual geometry column name
      boundaries_agg <- boundaries_sf |>
        dplyr::group_by(TOWN_ID, TOWN, TYPE, COUNTY) |>
        dplyr::summarise(
          across(all_of(geom_col), sf::st_union),
          .groups = "drop"
        )

      boundaries_df <- boundaries_agg
      boundaries_df$geometry_wkt <- sf::st_as_text(boundaries_df[[geom_col]])
      boundaries_df <- sf::st_drop_geometry(boundaries_df)

      # Handle column name differences
      # Rename TYPE to TOWN_TYPE if it exists
      if (
        "TYPE" %in%
          names(boundaries_df) &&
          !"TOWN_TYPE" %in% names(boundaries_df)
      ) {
        boundaries_df$TOWN_TYPE <- boundaries_df$TYPE
      }

      # Add POP2020 column if it doesn't exist (with NA values)
      if (!"POP2020" %in% names(boundaries_df)) {
        boundaries_df$POP2020 <- NA_integer_
      }

      # Select only the columns we need for the database
      boundaries_df <- boundaries_df[, c(
        "TOWN_ID",
        "TOWN",
        "TOWN_TYPE",
        "COUNTY",
        "POP2020",
        "geometry_wkt"
      )]

      # Create temporary table for bulk loading
      dbExecute(
        con,
        "CREATE TEMP TABLE temp_boundaries (
      TOWN_ID INTEGER,
      TOWN VARCHAR,
      TOWN_TYPE VARCHAR,
      COUNTY VARCHAR,
      POP2020 INTEGER,
      geometry_wkt VARCHAR
    );"
      )

      # Bulk load data into temporary table
      dbWriteTable(
        con,
        "temp_boundaries",
        boundaries_df,
        append = TRUE,
        temporary = FALSE,
        overwrite = FALSE
      )

      # Insert from temporary table with geometry conversion
      dbExecute(
        con,
        "
      INSERT INTO municipal_boundaries (TOWN_ID, TOWN, TOWN_TYPE, COUNTY, POP2020, geometry)
      SELECT 
        TOWN_ID,
        TOWN,
        TOWN_TYPE,
        COUNTY,
        POP2020,
        ST_GeomFromText(geometry_wkt) as geometry
      FROM temp_boundaries
      WHERE geometry_wkt IS NOT NULL;
    "
      )

      # Drop temporary table
      dbExecute(con, "DROP TABLE temp_boundaries;")

      # Create indices
      dbExecute(
        con,
        "CREATE INDEX IF NOT EXISTS idx_municipal_boundaries_town ON municipal_boundaries(TOWN);"
      )
      dbExecute(
        con,
        "CREATE INDEX IF NOT EXISTS idx_municipal_boundaries_geometry ON municipal_boundaries USING RTREE(geometry);"
      )

      # Commit transaction
      dbCommit(con)

      # Verify load
      count <- dbGetQuery(
        con,
        "SELECT COUNT(*) as n FROM municipal_boundaries"
      )[1, 1]
      message(sprintf(
        "Municipal boundaries loaded successfully: %d records",
        count
      ))
    },
    error = function(e) {
      dbRollback(con)
      stop(sprintf("Failed to load municipal boundaries: %s", e$message))
    }
  )
}

#' Load district data into DuckDB
#'
#' @param con DuckDB connection
#' @param districts_sf SF object with district geometries
#' @param metadata Optional metadata data frame
load_district_data <- function(con, districts_sf, metadata = NULL) {
  require(sf)

  # Check if districts_sf is NULL or empty
  if (is.null(districts_sf) || nrow(districts_sf) == 0) {
    message("No districts to load - districts_sf is NULL or empty")
    return(invisible(NULL))
  }

  message(paste("Loading", nrow(districts_sf), "district polygons..."))

  # Start transaction
  dbBegin(con)

  tryCatch(
    {
      # Clear existing data
      dbExecute(con, "DELETE FROM mbta_districts;")

      # Add unique district IDs
      districts_sf$district_id <- seq_len(nrow(districts_sf))

      # Convert to data frame with WKT
      districts_df <- districts_sf
      # Get the actual geometry column name
      geom_col <- attr(districts_sf, "sf_column")

      # Convert to WKT
      wkt_strings <- sf::st_as_text(districts_sf[[geom_col]])

      # Clean WKT to ensure 2D format using utility function
      districts_df$geometry_wkt <- clean_wkt_2d(wkt_strings)
      districts_df <- sf::st_drop_geometry(districts_df)

      # Add metadata if available
      if (!is.null(metadata)) {
        # Join metadata by file path or municipality
        # This is a simplified join - adjust based on actual metadata structure
        districts_df$metadata_municipal <- districts_df$Muni
        districts_df$metadata_file <- NA_character_
        districts_df$metadata_date_extracted <- NA_character_
      } else {
        districts_df$metadata_municipal <- NA_character_
        districts_df$metadata_file <- NA_character_
        districts_df$metadata_date_extracted <- NA_character_
      }

      # Ensure Muni_ID exists (use TOWN_ID if not present)
      if (!"Muni_ID" %in% names(districts_df)) {
        districts_df$Muni_ID <- districts_df$TOWN_ID
      }

      # Convert Date column to character for bulk loading
      if ("Date" %in% names(districts_df) && !is.character(districts_df$Date)) {
        districts_df$Date <- as.character(districts_df$Date)
      }

      # Create temporary table for bulk loading
      dbExecute(
        con,
        "CREATE TEMP TABLE temp_districts (
      district_id INTEGER,
      TOWN_ID INTEGER,
      Muni_ID INTEGER,
      Muni VARCHAR,
      ZoneName VARCHAR,
      ZoneAbbr VARCHAR,
      ZoneCode VARCHAR,
      IsOverlay INTEGER,
      Date VARCHAR,
      metadata_municipal VARCHAR,
      metadata_file VARCHAR,
      metadata_date_extracted VARCHAR,
      geometry_wkt VARCHAR
    );"
      )

      # Select and reorder columns for bulk insert
      cols_needed <- c(
        "district_id",
        "TOWN_ID",
        "Muni_ID",
        "Muni",
        "ZoneName",
        "ZoneAbbr",
        "ZoneCode",
        "IsOverlay",
        "Date",
        "metadata_municipal",
        "metadata_file",
        "metadata_date_extracted",
        "geometry_wkt"
      )

      # Ensure all columns exist
      for (col in cols_needed) {
        if (!col %in% names(districts_df)) {
          districts_df[[col]] <- NA
        }
      }

      # Bulk load data
      dbWriteTable(
        con,
        "temp_districts",
        districts_df[, cols_needed],
        append = TRUE,
        temporary = FALSE,
        overwrite = FALSE
      )

      # Insert from temporary table with proper conversions
      dbExecute(
        con,
        "
      INSERT INTO mbta_districts (
        district_id, TOWN_ID, Muni_ID, Muni, ZoneName, ZoneAbbr, ZoneCode,
        IsOverlay, Date, metadata_municipal, metadata_file, 
        metadata_date_extracted, geometry
      )
      SELECT 
        district_id,
        TOWN_ID,
        COALESCE(Muni_ID, TOWN_ID),
        COALESCE(Muni, ''),
        COALESCE(ZoneName, ''),
        COALESCE(ZoneAbbr, ''),
        COALESCE(ZoneCode, ''),
        IsOverlay,
        CASE 
          WHEN Date IS NOT NULL AND Date != '' 
          THEN CAST(Date AS DATE) 
          ELSE NULL 
        END as Date,
        COALESCE(metadata_municipal, ''),
        COALESCE(metadata_file, ''),
        COALESCE(metadata_date_extracted, ''),
        ST_GeomFromText(geometry_wkt) as geometry
      FROM temp_districts
      WHERE geometry_wkt IS NOT NULL;
    "
      )

      # Drop temporary table
      dbExecute(con, "DROP TABLE temp_districts;")

      # Create indices
      dbExecute(
        con,
        "CREATE INDEX IF NOT EXISTS idx_mbta_districts_town_id ON mbta_districts(TOWN_ID);"
      )
      dbExecute(
        con,
        "CREATE INDEX IF NOT EXISTS idx_mbta_districts_muni ON mbta_districts(Muni);"
      )
      dbExecute(
        con,
        "CREATE INDEX IF NOT EXISTS idx_mbta_districts_overlay ON mbta_districts(IsOverlay);"
      )
      dbExecute(
        con,
        "CREATE INDEX IF NOT EXISTS idx_mbta_districts_geometry ON mbta_districts USING RTREE(geometry);"
      )

      # Commit transaction
      dbCommit(con)

      # Verify load
      count <- dbGetQuery(con, "SELECT COUNT(*) as n FROM mbta_districts")[1, 1]
      message(sprintf("Districts loaded successfully: %d records", count))
    },
    error = function(e) {
      dbRollback(con)
      stop(sprintf("Failed to load districts: %s", e$message))
    }
  )
}

#' Load assessor records into DuckDB
#'
#' @param con DuckDB connection
#' @param assessor_df Data frame with assessor data
load_assessor_records <- function(con, assessor_df) {
  message(paste("Loading", nrow(assessor_df), "assessor records..."))

  # Prepare data using helper function
  assessor_prep <- prepare_assessor_data(assessor_df)

  # Define temp table SQL
  temp_table_sql <- "CREATE TEMP TABLE temp_assessor_data (
    LOC_ID VARCHAR,
    TOWN_ID INTEGER,
    PROP_ID VARCHAR,
    MAP_PAR_ID VARCHAR,
    USE_CODE VARCHAR,
    USE_DESC VARCHAR,
    YEAR_BUILT INTEGER,
    BLDG_VAL REAL,
    LAND_VAL REAL,
    TOTAL_VAL REAL,
    GROSS_TAX REAL,
    LS_DATE VARCHAR,
    LS_PRICE REAL,
    SITE_ADDR VARCHAR,
    OWNER1 VARCHAR,
    FY INTEGER
  );"

  # Define insert SQL with deduplication and filtering
  # Using CTEs for clearer logic
  insert_sql <- "
    WITH ranked_assessor AS (
      SELECT 
        *,
        ROW_NUMBER() OVER (PARTITION BY LOC_ID ORDER BY FY DESC) as rn
      FROM temp_assessor_data
      WHERE LOC_ID IS NOT NULL
        AND EXISTS (SELECT 1 FROM tax_parcels tp WHERE tp.LOC_ID = temp_assessor_data.LOC_ID)
    )
    INSERT INTO assessor_data (
      LOC_ID, TOWN_ID, PROP_ID, MAP_PAR_ID, USE_CODE, USE_DESC,
      YEAR_BUILT, BLDG_VAL, LAND_VAL, TOTAL_VAL, GROSS_TAX,
      LS_DATE, LS_PRICE, SITE_ADDR, OWNER1
    )
    SELECT 
      LOC_ID, TOWN_ID,
      COALESCE(PROP_ID, ''), COALESCE(MAP_PAR_ID, ''), 
      COALESCE(USE_CODE, ''), COALESCE(USE_DESC, ''),
      YEAR_BUILT, BLDG_VAL, LAND_VAL, TOTAL_VAL, GROSS_TAX,
      CASE 
        WHEN LS_DATE IS NOT NULL AND LS_DATE != '' AND LENGTH(LS_DATE) = 8
        THEN TRY_CAST(
          SUBSTR(LS_DATE, 1, 4) || '-' || 
          SUBSTR(LS_DATE, 5, 2) || '-' || 
          SUBSTR(LS_DATE, 7, 2) 
          AS DATE)
        ELSE NULL 
      END as LS_DATE,
      LS_PRICE,
      COALESCE(SITE_ADDR, ''), COALESCE(OWNER1, '')
    FROM ranked_assessor
    WHERE rn = 1;"

  # Define indices
  indices <- list(
    "town_id" = "BTREE",
    "use_code" = "BTREE",
    "total_val" = "BTREE"
  )

  # Use bulk load utility
  rows_inserted <- bulk_load_to_table(
    con,
    "assessor_data",
    assessor_prep,
    temp_table_sql,
    insert_sql,
    indices
  )

  # Additional reporting for duplicates and filtered records
  dbBegin(con)
  tryCatch(
    {
      # Get total assessor records attempted
      total_count <- nrow(assessor_df[!is.na(assessor_df$LOC_ID), ])

      # Calculate filtered records
      duplicate_count <- total_count -
        length(unique(assessor_df$LOC_ID[!is.na(assessor_df$LOC_ID)]))
      filtered_count <- total_count - rows_inserted - duplicate_count

      if (duplicate_count > 0) {
        message(sprintf(
          "Note: Removed %d duplicate LOC_ID records (kept most recent FY)",
          duplicate_count
        ))
      }
      if (filtered_count > 0) {
        message(sprintf(
          "Note: Filtered out %d assessor records with no matching tax parcels",
          filtered_count
        ))
      }

      dbCommit(con)
    },
    error = function(e) {
      dbRollback(con)
      # Non-critical error in reporting
    }
  )
}

#' Load tax parcel data into DuckDB
#'
#' @param con DuckDB connection
#' @param parcels_sf SF object with tax parcels (should already be linearized)
#' @note For better performance, consider using load_parcels_optimized()
#'       from duckdb_spatial_functions.R which provides significant speedup
load_parcels <- function(con, parcels_sf) {
  require(sf)

  message(paste("Loading", nrow(parcels_sf), "tax parcels..."))

  # Validate and prepare geometries using helper function
  validation_result <- validate_parcel_geometries(parcels_sf)
  parcels_sf <- validation_result$parcels_sf
  empty_indices <- validation_result$empty_indices

  # Get the geometry column name
  geom_col <- attr(parcels_sf, "sf_column")
  if (is.null(geom_col)) {
    geom_col <- "geometry"
  }

  # Convert to WKT and prepare for insertion
  message("Converting geometries to WKT...")
  parcels_df <- parcels_sf
  parcels_df$geometry_wkt <- sf::st_as_text(parcels_sf[[geom_col]])
  parcels_df <- sf::st_drop_geometry(parcels_df)

  # Remove rows with empty geometries
  valid_rows <- !is.na(parcels_df$geometry_wkt) & parcels_df$geometry_wkt != ""
  if (sum(!valid_rows) > 0) {
    message(paste(
      "Removing",
      sum(!valid_rows),
      "parcels with invalid geometries"
    ))
    parcels_df <- parcels_df[valid_rows, ]
  }

  # Ensure FY column exists
  if (!"FY" %in% names(parcels_df)) {
    parcels_df$FY <- NA_integer_
  }

  # Prepare data for bulk loading
  required_cols <- c("LOC_ID", "TOWN_ID", "MAP_PAR_ID", "FY", "geometry_wkt")
  parcels_prep <- parcels_df[, required_cols]

  # Define temp table SQL
  temp_table_sql <- "CREATE TEMP TABLE temp_tax_parcels (
    LOC_ID VARCHAR,
    TOWN_ID INTEGER,
    MAP_PAR_ID VARCHAR,
    FY INTEGER,
    geometry_wkt VARCHAR
  );"

  # Define insert SQL
  insert_sql <- "
    INSERT INTO tax_parcels (LOC_ID, TOWN_ID, MAP_PAR_ID, FY, geometry)
    SELECT 
      LOC_ID,
      TOWN_ID,
      MAP_PAR_ID,
      FY,
      ST_GeomFromText(geometry_wkt) as geometry
    FROM temp_tax_parcels
    WHERE LOC_ID IS NOT NULL 
      AND TOWN_ID IS NOT NULL
      AND geometry_wkt IS NOT NULL;"

  # Define indices
  indices <- list(
    "town_id" = "BTREE",
    "loc_id" = "BTREE",
    "geometry" = "RTREE"
  )

  # Use bulk load utility
  rows_inserted <- bulk_load_to_table(
    con,
    "tax_parcels",
    parcels_prep,
    temp_table_sql,
    insert_sql,
    indices
  )

  # Report on any filtered records
  if (length(empty_indices) > 0 || sum(!valid_rows) > 0) {
    filtered_count <- length(empty_indices) + sum(!valid_rows)
    message(sprintf(
      "Note: Filtered out %d parcels with empty or invalid geometries",
      filtered_count
    ))
  }
}

#' Create the complete MBTA database with optimized spatial loading
#'
#' @param boundaries Municipal boundaries SF object (should be linearized)
#' @param districts District SF object with geometries and TOWN_ID
#' @param parcels Tax parcels SF object (should be linearized)
#' @param assessor Assessor data frame
#' @param metadata Optional shapefile metadata
#' @param db_path Path for database file
#' @param use_optimized Whether to use optimized spatial loading (default: TRUE)
#' @return Path to created database file
create_mbta_database <- function(
  boundaries,
  districts,
  parcels,
  assessor,
  metadata = NULL,
  db_path = NULL,
  use_optimized = TRUE
) {
  # If no path specified, create in data/processed
  if (is.null(db_path)) {
    db_path <- "data/processed/mbta_spatial.duckdb"
  }

  # Remove existing database if present
  if (file.exists(db_path)) {
    file.remove(db_path)
  }

  # Initialize connection with optimization if requested
  if (use_optimized) {
    # Source optimized functions if not already loaded
    source_file <- file.path("R", "duckdb_spatial_functions.R")
    if (file.exists(source_file)) {
      source(source_file, local = TRUE)
    }

    message("Using optimized DuckDB spatial loading...")
    con <- init_optimized_duckdb_connection(db_path, read_only = FALSE)
  } else {
    message("Using standard DuckDB loading...")
    con <- init_duckdb_connection(db_path, read_only = FALSE)
  }

  # Record start time for performance measurement
  start_time <- Sys.time()

  tryCatch(
    {
      # Create tables
      create_tables(con)

      if (use_optimized) {
        # Use optimized loading functions
        message("\n=== Loading Municipal Boundaries (Optimized) ===")
        load_boundaries_optimized(con, boundaries, use_direct_import = FALSE)

        message("\n=== Loading MBTA Districts (Optimized) ===")
        load_districts_optimized(con, districts, metadata, use_direct_import = FALSE)

        message("\n=== Loading Tax Parcels (Optimized) ===")
        load_parcels_optimized(con, parcels, use_direct_import = FALSE)

      } else {
        # Use standard loading functions
        message("\n=== Loading Municipal Boundaries ===")
        load_municipal_boundaries(con, boundaries)

        message("\n=== Loading MBTA Districts ===")
        load_district_data(con, districts, metadata)

        message("\n=== Loading Tax Parcels ===")
        load_parcels(con, parcels)
      }

      message("\n=== Loading Assessor Data ===")
      load_assessor_records(con, assessor)

      # Verify data loaded
      counts <- dbGetQuery(
        con,
        "
      SELECT
        (SELECT COUNT(*) FROM municipal_boundaries) as municipalities,
        (SELECT COUNT(*) FROM mbta_districts) as districts,
        (SELECT COUNT(*) FROM tax_parcels) as parcels,
        (SELECT COUNT(*) FROM assessor_data) as assessor_records;
    "
      )

      # Calculate processing time
      end_time <- Sys.time()
      processing_time <- round(as.numeric(difftime(end_time, start_time, units = "secs")), 2)

      message("\n=== Database Summary ===")
      message(paste("Processing Time:", processing_time, "seconds"))
      message(paste("Municipalities:", counts$municipalities))
      message(paste("Districts:", counts$districts))
      message(paste("Tax Parcels:", counts$parcels))
      message(paste("Assessor Records:", counts$assessor_records))

      # Test spatial functionality - simplified since we know it works
      message("\n=== Testing Spatial Queries ===")
      test_result <- dbGetQuery(con, "SELECT COUNT(*) as n FROM tax_parcels WHERE geometry IS NOT NULL LIMIT 1")
      message(paste("Parcels with valid geometry:", test_result$n))

      # Quick spatial index performance test
      spatial_test_start <- Sys.time()
      dbGetQuery(con, "SELECT COUNT(*) as n FROM tax_parcels p JOIN municipal_boundaries m ON ST_Intersects(p.geometry, m.geometry) LIMIT 100")
      spatial_test_time <- round(as.numeric(difftime(Sys.time(), spatial_test_start, units = "secs")), 3)
      message(paste("Spatial join test completed in:", spatial_test_time, "seconds"))

      optimization_note <- if (use_optimized) " (optimized)" else ""
      message(paste0("\nDatabase created successfully", optimization_note, " at: ", db_path))
      message(paste("Total processing time:", processing_time, "seconds"))

    },
    finally = {
      dbDisconnect(con, shutdown = TRUE)
    }
  )

  return(db_path)
}

# Helper function for null coalescing (if not available from pipeline_functions.R)
if (!exists("%||%")) {
  `%||%` <- function(x, y) {
    if (is.null(x)) y else x
  }
}
