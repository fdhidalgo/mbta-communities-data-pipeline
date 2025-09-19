# MBTA Communities Spatial Analysis Tool - Assessor Data Import Functions
# This file contains functions for importing and processing MassGIS Level 3 parcel data

# Constants
SQFT_PER_ACRE <- 43560
TEST_MODE_TOWNS <- 3
TEST_MODE_LIMIT <- 10000
MAX_TOWN_ID <- 351

#' Helper function to ensure proper data types for fields
#' 
#' @param data data.frame to process
#' @param field_types Named list mapping field names to their target types
#' @return data.frame with corrected field types
ensure_field_types <- function(data, field_types) {
  for (field in names(field_types)) {
    if (field %in% names(data)) {
      data[[field]] <- switch(field_types[[field]],
        "numeric" = suppressWarnings(as.numeric(data[[field]])),
        "character" = as.character(data[[field]]),
        "integer" = suppressWarnings(as.integer(data[[field]])),
        data[[field]]  # Default: return unchanged
      )
    }
  }
  data
}

#' Build SQL query for assessor layer filtering
#' 
#' @param layer_name Name of the layer
#' @param mbta_town_ids Vector of TOWN_ID values
#' @param select_fields Character vector of field names (NULL for all)
#' @param test_mode Logical, whether in test mode
#' @return SQL query string
build_assessor_query <- function(layer_name, mbta_town_ids, select_fields = NULL, test_mode = FALSE) {
  # Select town IDs based on mode
  town_ids <- if (test_mode) {
    head(sort(mbta_town_ids), TEST_MODE_TOWNS)
  } else {
    mbta_town_ids
  }
  
  # Build WHERE clause
  where_clause <- paste0("TOWN_ID IN (", paste(town_ids, collapse = ","), ")")
  
  # Build SELECT clause
  if (!is.null(select_fields)) {
    paste("SELECT", paste(select_fields, collapse = ","), "FROM", layer_name, "WHERE", where_clause)
  } else {
    paste("SELECT * FROM", layer_name, "WHERE", where_clause)
  }
}

#' Read layer from geodatabase with appropriate options
#' 
#' @param gdb_path Path to geodatabase
#' @param layer_name Name of the layer
#' @param query SQL query
#' @return sf object or data.frame
read_layer_from_gdb <- function(gdb_path, layer_name, query) {
  # Set read options for layers with complex geometries
  read_options <- if (layer_name %in% c("L3_TAXPAR_POLY", "L3_OTHLEG_POLY", "L3_MISC_POLY")) {
    c("METHOD=SKIP")
  } else {
    character()
  }
  
  sf::st_read(
    gdb_path, 
    query = query,
    options = read_options,
    quiet = TRUE
  )
}

#' Fix invalid geometries in spatial layer
#' 
#' @param layer_data sf object
#' @param layer_name Name of the layer for messages
#' @return sf object with fixed geometries
fix_layer_geometries <- function(layer_data, layer_name) {
  if (!inherits(layer_data, "sf")) {
    return(layer_data)
  }
  
  # Check for invalid geometries
  invalid_count <- sum(!sf::st_is_valid(layer_data), na.rm = TRUE)
  
  if (invalid_count > 0) {
    warning(paste("Found", invalid_count, "invalid geometries in", layer_name, "- attempting to fix"))
    
    tryCatch({
      layer_data <- sf::st_make_valid(layer_data)
      
      # Recheck validity
      still_invalid <- sum(!sf::st_is_valid(layer_data), na.rm = TRUE)
      if (still_invalid > 0) {
        warning(paste(still_invalid, "geometries remain invalid after fix attempt"))
      } else {
        message(paste("Successfully fixed all invalid geometries in", layer_name))
      }
    }, error = function(e) {
      warning(paste("Geometry fixing failed for", layer_name, ":", as.character(e)))
    })
  }
  
  layer_data
}

#' Calculate linkage statistics between parcels and assessor data
#' 
#' @param parcel_loc_ids Unique LOC_IDs from parcels
#' @param assessor_loc_ids Unique LOC_IDs from assessor data
#' @return data.frame with linkage statistics
calculate_linkage_stats <- function(parcel_loc_ids, assessor_loc_ids) {
  parcels_without <- length(setdiff(parcel_loc_ids, assessor_loc_ids))
  assessor_without <- length(setdiff(assessor_loc_ids, parcel_loc_ids))
  successful <- length(intersect(parcel_loc_ids, assessor_loc_ids))
  
  data.frame(
    parcels_without_assessor = parcels_without,
    assessor_without_parcels = assessor_without,
    successful_linkages = successful,
    linkage_rate = successful / length(parcel_loc_ids) * 100
  )
}

#' Import and filter a layer from the MassGIS Level 3 assessor geodatabase
#' 
#' @param gdb_path Path to the MassGIS_L3_Parcels.gdb geodatabase
#' @param layer_name Name of the layer to import
#' @param mbta_town_ids Vector of TOWN_ID values for MBTA communities (1-351)
#' @param select_fields Character vector of field names to import (NULL for all)
#' @param validate_geometry Logical, whether to validate spatial geometries
#' @return sf object (for spatial layers) or data.frame (for tables)
import_assessor_layer <- function(gdb_path, 
                                layer_name, 
                                mbta_town_ids, 
                                select_fields = NULL,
                                validate_geometry = TRUE,
                                limit = NULL) {
  
  # Validate inputs
  if (!dir.exists(gdb_path)) {
    stop(paste("Geodatabase not found at:", gdb_path))
  }
  
  available_layers <- sf::st_layers(gdb_path)$name
  if (!layer_name %in% available_layers) {
    stop(paste("Layer", layer_name, "not found in geodatabase. Available layers:", 
               paste(available_layers, collapse = ", ")))
  }
  
  message(paste("Importing layer:", layer_name))
  
  tryCatch({
    # Determine if in test mode
    test_mode <- !is.null(limit) && limit < TEST_MODE_LIMIT
    if (test_mode) {
      message(paste("Test mode: Loading data for", TEST_MODE_TOWNS, "towns"))
    }
    
    # Build SQL query
    query <- build_assessor_query(layer_name, mbta_town_ids, select_fields, test_mode)
    
    # Read layer from geodatabase
    layer_data <- read_layer_from_gdb(gdb_path, layer_name, query)
    
    # Fix geometries if requested
    if (validate_geometry) {
      layer_data <- fix_layer_geometries(layer_data, layer_name)
    }
    
    # Ensure TOWN_ID is integer type
    if ("TOWN_ID" %in% names(layer_data)) {
      layer_data$TOWN_ID <- as.integer(layer_data$TOWN_ID)
    }
    
    message(paste("Successfully imported", nrow(layer_data), "records from", layer_name))
    return(layer_data)
    
  }, error = function(e) {
    stop(paste("Failed to import layer", layer_name, ":", as.character(e)))
  })
}

#' Import tax parcel polygons (L3_TAXPAR_POLY) for MBTA communities
#' 
#' @param gdb_path Path to the MassGIS_L3_Parcels.gdb geodatabase
#' @param mbta_town_ids Vector of TOWN_ID values for MBTA communities
#' @param target_crs Target CRS for output (default: MA State Plane)
#' @return sf object with tax parcel polygons
import_taxpar_polygons <- function(gdb_path, 
                                 mbta_town_ids,
                                 target_crs = "EPSG:26986",
                                 limit = NULL) {
  
  # Essential fields for tax parcels
  # Updated based on actual L3_TAXPAR_POLY schema
  essential_fields <- c(
    "LOC_ID", "TOWN_ID", "MAP_PAR_ID", "POLY_TYPE", "MAP_NO",
    "SHAPE_Length", "SHAPE_Area", "SHAPE"
  )
  
  # Import tax parcel polygons
  taxpar_data <- import_assessor_layer(
    gdb_path = gdb_path,
    layer_name = "L3_TAXPAR_POLY",
    mbta_town_ids = mbta_town_ids,
    select_fields = essential_fields,
    validate_geometry = TRUE,
    limit = limit
  )
  
  # Transform to target CRS if needed
  if (!sf::st_crs(taxpar_data) == sf::st_crs(target_crs)) {
    message("Transforming tax parcels to target CRS")
    taxpar_data <- sf::st_transform(taxpar_data, target_crs)
  }
  
  # Add derived fields
  taxpar_data$CALC_AREA_SQFT <- as.numeric(sf::st_area(taxpar_data))
  taxpar_data$CALC_AREA_ACRES <- taxpar_data$CALC_AREA_SQFT / SQFT_PER_ACRE
  
  return(taxpar_data)
}

#' Import assessor extract table (L3_ASSESS) for MBTA communities
#' 
#' @param gdb_path Path to the MassGIS_L3_Parcels.gdb geodatabase
#' @param mbta_town_ids Vector of TOWN_ID values for MBTA communities
#' @return data.frame with assessor data
import_assessor_table <- function(gdb_path, mbta_town_ids, limit = NULL) {
  
  # Key assessor fields for MBTA compliance analysis
  # Updated based on actual L3_ASSESS schema
  key_fields <- c(
    "PROP_ID", "LOC_ID", "TOWN_ID", "FY",
    "OWNER1", "OWN_ADDR", "OWN_CITY", "OWN_STATE", "OWN_ZIP",
    "SITE_ADDR", "ADDR_NUM", "FULL_STR", "LOCATION",
    "USE_CODE", "ZONING", "UNITS", "BLD_AREA", "RES_AREA",
    "YEAR_BUILT", "NUM_ROOMS", "STYLE", "STORIES_NUM",
    "TOTAL_VAL", "LAND_VAL", "BLDG_VAL", "OTHER_VAL",
    "LOT_SIZE", "LS_DATE", "LS_PRICE"
  )
  
  # Import assessor data - this is a table, not spatial
  assessor_data <- import_assessor_layer(
    gdb_path = gdb_path,
    layer_name = "L3_ASSESS",
    mbta_town_ids = mbta_town_ids,
    select_fields = key_fields,
    validate_geometry = FALSE,
    limit = limit
  )
  
  # Convert to regular data.frame (not sf)
  if (inherits(assessor_data, "sf")) {
    assessor_data <- sf::st_drop_geometry(assessor_data)
  }
  
  # Define field types
  field_types <- list(
    # Numeric fields
    TOTAL_VAL = "numeric", LAND_VAL = "numeric", BLDG_VAL = "numeric", OTHER_VAL = "numeric",
    LOT_SIZE = "numeric", LS_PRICE = "numeric", BLD_AREA = "numeric", RES_AREA = "numeric",
    NUM_ROOMS = "numeric", UNITS = "numeric", YEAR_BUILT = "numeric", STORIES_NUM = "numeric",
    # Character fields
    OWNER1 = "character", OWN_ADDR = "character", OWN_CITY = "character", 
    OWN_STATE = "character", OWN_ZIP = "character", SITE_ADDR = "character",
    FULL_STR = "character", LOCATION = "character", USE_CODE = "character", 
    ZONING = "character", STYLE = "character",
    # Integer fields
    TOWN_ID = "integer", FY = "integer", ADDR_NUM = "integer"
  )
  
  # Apply type conversions
  assessor_data <- ensure_field_types(assessor_data, field_types)
  
  return(assessor_data)
}

#' Import lookup tables for assessor data
#' 
#' @param gdb_path Path to the MassGIS_L3_Parcels.gdb geodatabase
#' @return list with lookup tables (L3_LUT and L3_UC_LUT)
import_lookup_tables <- function(gdb_path) {
  
  message("Importing lookup tables")
  
  tryCatch({
    # Import general lookup table (no TOWN_ID filter as it contains all codes)
    lut_general <- sf::st_read(gdb_path, layer = "L3_LUT", quiet = TRUE)
    if (inherits(lut_general, "sf")) {
      lut_general <- sf::st_drop_geometry(lut_general)
    }
    
    # Import use code lookup table
    lut_use_codes <- sf::st_read(gdb_path, layer = "L3_UC_LUT", quiet = TRUE)
    if (inherits(lut_use_codes, "sf")) {
      lut_use_codes <- sf::st_drop_geometry(lut_use_codes)
    }
    
    lookup_tables <- list(
      general_codes = lut_general,
      use_codes = lut_use_codes
    )
    
    message(paste("Imported", nrow(lut_general), "general lookup codes and", 
                  nrow(lut_use_codes), "use code lookups"))
    
    return(lookup_tables)
    
  }, error = function(e) {
    stop(paste("Failed to import lookup tables:", as.character(e)))
  })
}

#' Validate assessor data quality and linkages
#' 
#' @param taxpar_data sf object with tax parcel polygons
#' @param assessor_data data.frame with assessor extract
#' @param municipality_lookup Municipality lookup table with TOWN_ID
#' @return list with validation results (simplified structure)
validate_assessor_data_quality <- function(taxpar_data, assessor_data, municipality_lookup) {
  
  message("Validating assessor data quality and linkages")
  
  # 1. Calculate overall linkage statistics
  parcel_loc_ids <- unique(taxpar_data$LOC_ID)
  assessor_loc_ids <- unique(assessor_data$LOC_ID)
  linkage_stats <- calculate_linkage_stats(parcel_loc_ids, assessor_loc_ids)
  
  # 2. Calculate municipality summaries using vectorized approach
  municipality_summary <- merge(
    aggregate(LOC_ID ~ TOWN_ID, taxpar_data, function(x) length(unique(x))),
    aggregate(LOC_ID ~ TOWN_ID, assessor_data, function(x) length(unique(x))),
    by = "TOWN_ID", all = TRUE, suffixes = c("_parcels", "_assessor")
  )
  names(municipality_summary)[2:3] <- c("unique_parcels", "unique_assessor")
  
  # Add counts
  parcel_counts <- aggregate(LOC_ID ~ TOWN_ID, taxpar_data, length)
  names(parcel_counts)[2] <- "parcel_count"
  assessor_counts <- aggregate(LOC_ID ~ TOWN_ID, assessor_data, length)
  names(assessor_counts)[2] <- "assessor_count"
  
  municipality_summary <- merge(municipality_summary, parcel_counts, by = "TOWN_ID", all.x = TRUE)
  municipality_summary <- merge(municipality_summary, assessor_counts, by = "TOWN_ID", all.x = TRUE)
  municipality_summary <- merge(municipality_summary, municipality_lookup[c("TOWN_ID", "TOWN")], by = "TOWN_ID")
  
  # Replace NAs with 0
  municipality_summary[is.na(municipality_summary)] <- 0
  
  # 3. Data quality checks - simplified
  data_quality <- data.frame(
    issue = character(),
    count = integer(),
    stringsAsFactors = FALSE
  )
  
  # Check missing required fields
  required_fields <- c("LOC_ID", "TOWN_ID", "PROP_ID")
  for (field in required_fields) {
    if (field %in% names(assessor_data)) {
      missing <- sum(is.na(assessor_data[[field]]) | assessor_data[[field]] == "")
      if (missing > 0) {
        data_quality <- rbind(data_quality, 
          data.frame(issue = paste0("missing_", field), count = missing))
      }
    }
  }
  
  # Check TOWN_ID ranges
  invalid_parcels <- sum(taxpar_data$TOWN_ID < 1 | taxpar_data$TOWN_ID > MAX_TOWN_ID, na.rm = TRUE)
  invalid_assessor <- sum(assessor_data$TOWN_ID < 1 | assessor_data$TOWN_ID > MAX_TOWN_ID, na.rm = TRUE)
  
  if (invalid_parcels > 0) {
    data_quality <- rbind(data_quality, 
      data.frame(issue = "invalid_town_ids_parcels", count = invalid_parcels))
  }
  if (invalid_assessor > 0) {
    data_quality <- rbind(data_quality, 
      data.frame(issue = "invalid_town_ids_assessor", count = invalid_assessor))
  }
  
  # Return simplified structure
  validation_results <- list(
    summary = data.frame(
      metric = c("total_parcels", "total_assessor_records", "overall_linkage_rate"),
      value = c(nrow(taxpar_data), nrow(assessor_data), round(linkage_stats$linkage_rate, 2))
    ),
    linkage_stats = linkage_stats,
    municipality_summary = municipality_summary,
    data_quality_issues = data_quality
  )
  
  message(paste("Validation complete. Overall linkage rate:", 
                round(linkage_stats$linkage_rate, 2), "%"))
  
  return(validation_results)
}

#' Generate comprehensive assessor data summary report
#' 
#' @param validation_results Output from validate_assessor_data_quality()
#' @param output_file Optional path to save report
#' @return data.frame with municipality-level summary
generate_assessor_summary_report <- function(validation_results, output_file = NULL) {
  
  # Use the municipality_summary data frame directly
  municipality_df <- validation_results$municipality_summary
  
  # Calculate additional statistics
  municipality_df$records_per_parcel <- round(
    municipality_df$assessor_count / municipality_df$parcel_count, 2
  )
  
  # Calculate linkage rates
  municipality_df$linkage_rate <- round(
    pmin(municipality_df$unique_parcels, municipality_df$unique_assessor) / 
    municipality_df$unique_parcels * 100, 2
  )
  
  # Sort by TOWN_ID
  municipality_df <- municipality_df[order(municipality_df$TOWN_ID), ]
  
  # Save report if requested
  if (!is.null(output_file)) {
    readr::write_csv(municipality_df, output_file)
    message(paste("Assessor data summary report saved to:", output_file))
  }
  
  return(municipality_df)
}