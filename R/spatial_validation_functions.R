# MBTA Communities Spatial Validation Functions
# Functions used for spatial data validation and processing in the targets pipeline

# Note: This file contains only the spatial validation and processing functions
# that are actually used in the targets pipeline. Many validation functions
# from the original spatial_functions.R have been removed as they were unused.

# Utility Functions -------------------------------------------------------

#' Standardize names for matching
#' 
#' @param names Character vector of names to standardize
#' @return Character vector of standardized names (uppercase, trimmed)
#' @export
standardize_names <- function(names) {
  toupper(trimws(names))
}

#' Safe null coalesce operator
#' 
#' @param x Value to check
#' @param default Default value if x is NULL
#' @return x if not NULL, otherwise default
`%||%` <- function(x, default) {
  if (is.null(x)) default else x
}

#' Validate shapefile spatial properties
#' 
#' @param shp_path Path to shapefile
#' @return list with validation results (valid = TRUE/FALSE, message = character, data = optional)
validate_shapefile_spatial <- function(shp_path) {
  tryCatch({
    # Read shapefile
    shp <- sf::st_read(shp_path, quiet = TRUE)
    
    issues <- character()
    
    # Check geometry validity
    invalid_geoms <- which(!sf::st_is_valid(shp))
    if (length(invalid_geoms) > 0) {
      issues <- c(issues, sprintf("%d invalid geometries", length(invalid_geoms)))
    }
    
    # Check for empty geometries
    empty_geoms <- which(sf::st_is_empty(shp))
    if (length(empty_geoms) > 0) {
      issues <- c(issues, sprintf("%d empty geometries", length(empty_geoms)))
    }
    
    # Check CRS
    crs <- sf::st_crs(shp)
    if (is.na(crs)) {
      issues <- c(issues, "No CRS defined")
    }
    
    # Return simplified result
    if (length(issues) == 0) {
      return(list(
        valid = TRUE,
        message = "Shapefile spatial properties are valid",
        data = list(
          geometry_count = nrow(shp),
          geometry_types = as.character(unique(sf::st_geometry_type(shp))),
          crs = if (!is.na(crs)) crs$input else NA_character_
        )
      ))
    } else {
      return(list(
        valid = FALSE,
        message = paste("Issues found:", paste(issues, collapse = "; ")),
        data = list(
          geometry_count = nrow(shp),
          invalid_count = length(invalid_geoms),
          empty_count = length(empty_geoms)
        )
      ))
    }
    
  }, error = function(e) {
    return(list(
      valid = FALSE,
      message = sprintf("Failed to read shapefile: %s", as.character(e)),
      data = NULL
    ))
  })
}

#' Standardize CRS of shapefile
#' 
#' @param shp_path Path to input shapefile
#' @param target_crs Target CRS (default: MA State Plane)
#' @param output_dir Output directory (if NULL, overwrites input)
#' @return Path to output shapefile
standardize_crs <- function(shp_path, target_crs = "EPSG:26986", output_dir = NULL) {
  # Read shapefile
  shp <- sf::st_read(shp_path, quiet = TRUE)
  
  # Transform to target CRS
  shp_transformed <- sf::st_transform(shp, target_crs)
  
  # Determine output path
  if (!is.null(output_dir)) {
    if (!dir.exists(output_dir)) {
      dir.create(output_dir, recursive = TRUE)
    }
    output_path <- file.path(output_dir, basename(shp_path))
  } else {
    output_path <- shp_path
  }
  
  # Write transformed shapefile
  sf::st_write(shp_transformed, output_path, quiet = TRUE, append = FALSE)
  
  return(output_path)
}

#' Validate shapefile attributes
#' 
#' @param shp_path Path to shapefile
#' @return list with validation results (valid = TRUE/FALSE, message = character, data = optional)
validate_shapefile_attributes <- function(shp_path) {
  tryCatch({
    # Read shapefile
    shp <- sf::st_read(shp_path, quiet = TRUE)
    
    # Get attribute names (excluding geometry)
    geom_col <- attr(shp, "sf_column")
    attribute_names <- names(shp)[names(shp) != geom_col]
    
    issues <- character()
    
    # Check for required fields
    required_fields <- c("Muni_ID", "Muni", "ZoneName")
    missing_required <- setdiff(required_fields, attribute_names)
    if (length(missing_required) > 0) {
      issues <- c(issues, sprintf("Missing recommended fields: %s", 
                                paste(missing_required, collapse = ", ")))
    }
    
    # Check for empty attributes
    empty_attrs <- character()
    for (attr_name in attribute_names) {
      if (all(is.na(shp[[attr_name]]) | shp[[attr_name]] == "")) {
        empty_attrs <- c(empty_attrs, attr_name)
      }
    }
    if (length(empty_attrs) > 0) {
      issues <- c(issues, sprintf("Empty attributes: %s", 
                                paste(empty_attrs, collapse = ", ")))
    }
    
    # Return simplified result
    if (length(issues) == 0) {
      return(list(
        valid = TRUE,
        message = "Shapefile attributes are valid",
        data = list(
          attribute_count = length(attribute_names),
          attribute_names = attribute_names
        )
      ))
    } else {
      return(list(
        valid = FALSE,
        message = paste("Issues found:", paste(issues, collapse = "; ")),
        data = list(
          attribute_count = length(attribute_names),
          missing_fields = missing_required,
          empty_fields = empty_attrs
        )
      ))
    }
    
  }, error = function(e) {
    return(list(
      valid = FALSE,
      message = sprintf("Failed to read attributes: %s", as.character(e)),
      data = NULL
    ))
  })
}

#' Comprehensive shapefile validation
#' 
#' @param shp_path Path to shapefile
#' @return list with validation results (valid = TRUE/FALSE, message = character, data = optional)
validate_shapefile_comprehensive <- function(shp_path) {
  # Run spatial validation
  spatial_validation <- validate_shapefile_spatial(shp_path)
  
  # Run attribute validation
  attribute_validation <- validate_shapefile_attributes(shp_path)
  
  # Combine results
  if (spatial_validation$valid && attribute_validation$valid) {
    return(list(
      valid = TRUE,
      message = "Shapefile is valid",
      data = list(
        file_path = shp_path,
        spatial_data = spatial_validation$data,
        attribute_data = attribute_validation$data
      )
    ))
  } else {
    messages <- character()
    if (!spatial_validation$valid) {
      messages <- c(messages, paste("Spatial:", spatial_validation$message))
    }
    if (!attribute_validation$valid) {
      messages <- c(messages, paste("Attributes:", attribute_validation$message))
    }
    
    return(list(
      valid = FALSE,
      message = paste(messages, collapse = "; "),
      data = list(
        file_path = shp_path,
        spatial_issues = if (!spatial_validation$valid) spatial_validation$data else NULL,
        attribute_issues = if (!attribute_validation$valid) attribute_validation$data else NULL
      )
    ))
  }
}

#' Read shapefile with optional validation
#' 
#' @param shp_path Path to shapefile
#' @param validate Logical, whether to run validation before reading
#' @param target_crs Target CRS to transform to (NULL = no transformation)
#' @return sf object or NULL if reading fails
#' @export
read_shapefile_validated <- function(shp_path, validate = TRUE, target_crs = NULL) {
  
  # Validate if requested
  if (validate) {
    validation <- validate_shapefile_comprehensive(shp_path)
    
    if (!validation$valid) {
      warning(paste("Shapefile validation issues for:", shp_path))
      warning(validation$message)
      # Continue reading despite validation issues
    }
  }
  
  # Read shapefile
  tryCatch({
    shp <- sf::st_read(shp_path, quiet = TRUE)
    
    # Transform CRS if requested
    if (!is.null(target_crs)) {
      current_crs <- sf::st_crs(shp)
      if (is.na(current_crs) || current_crs$input != target_crs) {
        message(paste("Transforming CRS to", target_crs))
        shp <- sf::st_transform(shp, target_crs)
      }
    }
    
    return(shp)
    
  }, error = function(e) {
    warning(paste("Failed to read shapefile:", shp_path))
    warning(paste("Error:", as.character(e)))
    return(NULL)
  })
}

#' Fix invalid geometries in an sf object
#' 
#' @param shp sf object
#' @return sf object with valid geometries
#' @export
fix_invalid_geometries <- function(shp) {
  if (any(!sf::st_is_valid(shp))) {
    message("Fixing invalid geometries...")
    shp <- sf::st_make_valid(shp)
  }
  return(shp)
}

#' Generate validation report for multiple shapefiles
#' 
#' @param file_paths Vector of shapefile paths to validate
#' @param output_file Optional CSV file to save results
#' @return data.frame with validation results
#' @export
generate_validation_report <- function(file_paths, output_file = NULL) {
  
  # Validate each file using base R
  validation_results <- lapply(file_paths, function(shp_path) {
    validation <- validate_shapefile_comprehensive(shp_path)
    
    # Extract key information for report
    data.frame(
      file_path = shp_path,
      file_name = basename(shp_path),
      municipality = basename(dirname(shp_path)),
      is_valid = validation$valid,
      validation_message = validation$message,
      geometry_count = if (!is.null(validation$data$spatial_data)) 
                         validation$data$spatial_data$geometry_count else NA,
      attribute_count = if (!is.null(validation$data$attribute_data)) 
                          validation$data$attribute_data$attribute_count else NA,
      stringsAsFactors = FALSE
    )
  })
  
  # Combine into single data frame
  report_df <- do.call(rbind, validation_results)
  
  # Save to file if requested
  if (!is.null(output_file)) {
    write.csv(report_df, output_file, row.names = FALSE)
    message(paste("Validation report saved to:", output_file))
  }
  
  # Print summary
  message("\n=== Validation Summary ===")
  message(paste("Total files validated:", nrow(report_df)))
  message(paste("Valid files:", sum(report_df$is_valid)))
  message(paste("Files with issues:", sum(!report_df$is_valid)))
  
  return(report_df)
}

#' Read municipal boundaries from geodatabase
#' 
#' @param gdb_path Path to geodatabase
#' @param layer_name Name of the layer to read (default: "TOWNSSURVEY_POLY")
#' @param target_crs Target CRS to transform to (default: "EPSG:26986")
#' @return sf object with municipal boundaries or NULL on error
#' @export
read_municipal_boundaries <- function(gdb_path = "data/organized/municipal_boundaries/townssurvey_gdb/townssurvey.gdb",
                                   layer_name = "TOWNSSURVEY_POLY",
                                   target_crs = "EPSG:26986") {
  
  tryCatch({
    # Check if geodatabase exists
    if (!file.exists(gdb_path)) {
      warning(sprintf("Geodatabase not found at: %s", gdb_path))
      return(NULL)
    }
    
    # List available layers
    available_layers <- sf::st_layers(gdb_path)
    message(sprintf("Available layers in geodatabase: %s", 
                    paste(available_layers$name, collapse = ", ")))
    
    # Check if requested layer exists
    if (!layer_name %in% available_layers$name) {
      warning(sprintf("Layer '%s' not found in geodatabase. Available layers: %s", 
                     layer_name, paste(available_layers$name, collapse = ", ")))
      return(NULL)
    }
    
    # Read the layer
    message(sprintf("Reading layer '%s' from geodatabase...", layer_name))
    boundaries <- sf::st_read(gdb_path, layer = layer_name, quiet = TRUE)
    
    # Transform to target CRS if needed
    current_crs <- sf::st_crs(boundaries)
    if (is.na(current_crs) || current_crs$input != target_crs) {
      message(sprintf("Transforming CRS from %s to %s", 
                      ifelse(is.na(current_crs), "unknown", current_crs$input), 
                      target_crs))
      boundaries <- sf::st_transform(boundaries, target_crs)
    }
    
    # Check for invalid geometries
    invalid_geoms <- which(!sf::st_is_valid(boundaries))
    if (length(invalid_geoms) > 0) {
      warning(sprintf("Found %d invalid geometries - consider using fix_invalid_geometries()", 
                     length(invalid_geoms)))
    }
    
    # Ensure required fields exist
    required_fields <- c("TOWN_ID", "TOWN")
    missing_fields <- setdiff(required_fields, names(boundaries))
    if (length(missing_fields) > 0) {
      warning(sprintf("Missing required fields: %s", paste(missing_fields, collapse = ", ")))
    }
    
    message(sprintf("Successfully loaded %d municipal boundaries", nrow(boundaries)))
    return(boundaries)
    
  }, error = function(e) {
    warning(sprintf("Failed to read municipal boundaries: %s", as.character(e)))
    return(NULL)
  })
}

#' Get list of MBTA communities from CSV
#' 
#' @param csv_path Path to MBTA communities CSV file
#' @return character vector of MBTA community names or NULL on error
#' @export
get_mbta_communities_list <- function(csv_path = "data/raw/MBTA Communities Community Categories and Capacity Calculations for web_June2025.csv") {
  
  tryCatch({
    # Check if file exists
    if (!file.exists(csv_path)) {
      warning(sprintf("MBTA communities CSV not found at: %s", csv_path))
      return(NULL)
    }
    
    # Read CSV - note this CSV has complex structure, we just need the community names
    mbta_data <- read.csv(csv_path, stringsAsFactors = FALSE)
    
    # The community names should be in the first column
    # Remove any NA values and trim whitespace
    community_names <- na.omit(trimws(mbta_data[[1]]))
    
    # Remove any header rows or summary rows that don't contain community names
    # Filter to only keep entries that look like town names (start with letter, no special characters except spaces/hyphens)
    community_names <- community_names[grepl("^[A-Z][A-Za-z\\s-]+$", community_names)]
    
    message(sprintf("Found %d MBTA communities in CSV", length(community_names)))
    
    return(community_names)
    
  }, error = function(e) {
    warning(sprintf("Failed to read MBTA communities list: %s", as.character(e)))
    return(NULL)
  })
}

#' Create mapping between MBTA community names and official names
#' 
#' @return named vector mapping variations to official names
create_mbta_name_mapping <- function() {
  # This function creates a mapping to handle name variations
  # between different data sources
  mapping <- c(
    # Handle common variations
    "MANCHESTER-BY-THE-SEA" = "MANCHESTER",
    "MANCHESTER BY THE SEA" = "MANCHESTER"
    
    # Add any other known variations here
    # Format: "VARIATION" = "OFFICIAL_NAME"
  )
  
  return(mapping)
}

#' Filter municipal boundaries to MBTA communities only
#' 
#' @param municipal_boundaries SF object with all municipal boundaries
#' @param mbta_communities_list Optional vector of MBTA community names
#' @return SF object with only MBTA community boundaries
#' @export
filter_to_mbta_communities <- function(municipal_boundaries, mbta_communities_list = NULL) {
  
  # Get MBTA communities list if not provided
  if (is.null(mbta_communities_list)) {
    mbta_communities_list <- get_mbta_communities_list()
    if (is.null(mbta_communities_list)) {
      warning("Failed to get MBTA communities list")
      return(municipal_boundaries[FALSE, ])  # Return empty sf object
    }
  }
  
  # Get name mapping for variations
  name_mapping <- create_mbta_name_mapping()
  
  # Standardize names for matching
  mbta_names_upper <- standardize_names(mbta_communities_list)
  boundary_names_upper <- standardize_names(municipal_boundaries$TOWN)
  
  # Apply name mapping to MBTA list
  for (variation in names(name_mapping)) {
    mbta_names_upper[mbta_names_upper == variation] <- name_mapping[variation]
  }
  
  # Find matches
  matches <- boundary_names_upper %in% mbta_names_upper
  
  # Filter boundaries
  mbta_boundaries <- municipal_boundaries[matches, ]
  
  # Report results
  message(sprintf("Filtered %d boundaries to %d MBTA communities", 
                  nrow(municipal_boundaries), nrow(mbta_boundaries)))
  
  # Check for unmatched MBTA communities
  matched_names <- boundary_names_upper[matches]
  unmatched <- setdiff(mbta_names_upper, matched_names)
  if (length(unmatched) > 0) {
    warning(sprintf("Could not find boundaries for %d MBTA communities: %s", 
                    length(unmatched), paste(unmatched, collapse = ", ")))
  }
  
  return(mbta_boundaries)
}

#' Create municipality lookup table
#' 
#' @param municipal_boundaries SF object with municipal boundaries
#' @param include_geometry Whether to include geometry in the lookup
#' @return data.frame or sf object with municipality information (TOWN_ID, TOWN, etc.)
#' @export
create_municipality_lookup <- function(municipal_boundaries, include_geometry = FALSE) {
  
  if (include_geometry) {
    # Return the full SF object as lookup
    lookup <- municipal_boundaries
  } else {
    # Create lookup without geometry
    lookup <- sf::st_drop_geometry(municipal_boundaries)
  }
  
  # Ensure we have key fields
  required_fields <- c("TOWN_ID", "TOWN")
  missing_fields <- setdiff(required_fields, names(lookup))
  if (length(missing_fields) > 0) {
    stop(sprintf("Missing required fields in municipal boundaries: %s", 
                 paste(missing_fields, collapse = ", ")))
  }
  
  # Sort by TOWN_ID for consistency
  lookup <- lookup[order(lookup$TOWN_ID), ]
  
  message(sprintf("Created municipality lookup with %d entries", nrow(lookup)))
  
  return(lookup)
}

#' Create mapping from folder names to official TOWN names
#' 
#' @param folder_names Vector of folder names from the file system
#' @param official_town_names Vector of official TOWN names from boundaries
#' @return Named character vector mapping folder names to official TOWN names
#' @export
create_folder_to_town_mapping <- function(folder_names, official_town_names) {
  # Standardize for comparison (uppercase, remove special characters except spaces)
  # Keep spaces for matching names like "Fall River" and "North Andover"
  folder_clean <- gsub("[^A-Z0-9 ]", "", toupper(folder_names))
  town_clean <- gsub("[^A-Z0-9 ]", "", toupper(official_town_names))
  
  # Create mapping
  mapping <- character(length(folder_names))
  names(mapping) <- folder_names
  
  for (i in seq_along(folder_names)) {
    # Try exact match first
    match_idx <- which(town_clean == folder_clean[i])
    
    if (length(match_idx) == 1) {
      mapping[i] <- official_town_names[match_idx]
    } else if (length(match_idx) == 0) {
      # Try without spaces for additional matching
      folder_no_space <- gsub(" ", "", folder_clean[i])
      town_no_space <- gsub(" ", "", town_clean)
      
      match_idx <- which(town_no_space == folder_no_space)
      if (length(match_idx) == 1) {
        mapping[i] <- official_town_names[match_idx]
      } else {
        # Try partial matching as fallback
        # This handles cases like "MANCHESTER" matching "MANCHESTERBYTHESEA"
        matches <- grep(folder_no_space, town_no_space, fixed = TRUE)
        if (length(matches) == 1) {
          mapping[i] <- official_town_names[matches]
        } else {
          # Reverse - check if town name is contained in folder name
          matches <- sapply(town_no_space, function(t) grepl(t, folder_no_space, fixed = TRUE))
          if (sum(matches) == 1) {
            mapping[i] <- official_town_names[which(matches)]
          } else {
            warning(paste("Could not match folder name:", folder_names[i]))
            mapping[i] <- folder_names[i]  # Use folder name as fallback
          }
        }
      }
    }
  }
  
  return(mapping)
}


#' Validate and standardize Muni_ID field to match TOWN_ID
#' 
#' @param district_shp SF object with district data
#' @param expected_town_id Expected TOWN_ID value
#' @param municipality_name Municipality name for reporting
#' @return List with validation results (valid, message, data)
#' @export
validate_muni_id_town_id_mapping <- function(district_shp, expected_town_id, municipality_name) {
  messages <- character()
  
  # Create or fix Muni_ID field
  if (!"Muni_ID" %in% names(district_shp)) {
    messages <- c(messages, "Missing Muni_ID field - created")
    district_shp$Muni_ID <- expected_town_id
  } else {
    # Standardize to expected TOWN_ID
    current_values <- unique(district_shp$Muni_ID)
    
    # Convert to numeric if needed
    if (is.character(district_shp$Muni_ID)) {
      district_shp$Muni_ID <- suppressWarnings(as.numeric(district_shp$Muni_ID))
    }
    
    # Check if any values differ from expected
    incorrect_values <- setdiff(na.omit(district_shp$Muni_ID), expected_town_id)
    if (length(incorrect_values) > 0) {
      messages <- c(messages, sprintf("Incorrect Muni_ID values: %s (expected %d)", 
                                    paste(incorrect_values, collapse = ", "), expected_town_id))
    }
    
    # Set all to expected value
    district_shp$Muni_ID <- expected_town_id
  }
  
  # Ensure integer type
  district_shp$Muni_ID <- as.integer(district_shp$Muni_ID)
  
  # Return result
  if (length(messages) == 0) {
    return(list(
      valid = TRUE,
      message = "Muni_ID field is valid",
      data = district_shp
    ))
  } else {
    return(list(
      valid = FALSE,
      message = paste("Fixed issues:", paste(messages, collapse = "; ")),
      data = district_shp
    ))
  }
}

#' Validate relationships between municipal boundaries and district shapefiles using TOWN_ID
#' 
#' @param municipal_boundaries SF object with municipal boundaries
#' @param district_shapefiles List of district SF objects keyed by TOWN name
#' @return List with validation results
validate_municipal_district_relationships_by_town_id <- function(municipal_boundaries, district_shapefiles) {
  
  validation_results <- list(
    total_municipalities = nrow(municipal_boundaries),
    total_with_districts = length(district_shapefiles),
    municipalities_without_districts = character(),
    municipalities_without_districts_town_id = character(),
    spatial_mismatches = list()
  )
  
  # Check which municipalities don't have district data
  municipalities_with_districts <- names(district_shapefiles)
  all_municipalities <- municipal_boundaries$TOWN
  missing <- setdiff(all_municipalities, municipalities_with_districts)
  
  if (length(missing) > 0) {
    validation_results$municipalities_without_districts <- missing
    # Get TOWN_IDs for missing municipalities
    validation_results$municipalities_without_districts_town_id <- as.character(
      municipal_boundaries$TOWN_ID[municipal_boundaries$TOWN %in% missing]
    )
    message(sprintf("Found %d municipalities without district shapefiles", length(missing)))
  }
  
  # For municipalities with districts, check spatial relationships
  for (town_name in municipalities_with_districts) {
    # Get municipal boundary by TOWN name
    muni_boundary <- municipal_boundaries[municipal_boundaries$TOWN == town_name, ]
    
    if (nrow(muni_boundary) == 0) {
      warning(sprintf("No boundary found for municipality: %s", town_name))
      next
    }
    
    # Use TOWN_ID as key for results
    town_id <- as.character(muni_boundary$TOWN_ID[1])
    
    # Get district data
    districts <- district_shapefiles[[town_name]]
    
    if (!is.null(districts) && nrow(districts) > 0) {
      tryCatch({
        # Ensure same CRS
        if (sf::st_crs(muni_boundary) != sf::st_crs(districts)) {
          districts <- sf::st_transform(districts, sf::st_crs(muni_boundary))
        }
        
        # Check for districts outside municipal boundary
        districts_union <- sf::st_union(districts)
        districts_diff <- sf::st_difference(districts_union, muni_boundary)
        if (!sf::st_is_empty(districts_diff)) {
          outside_area <- sf::st_area(districts_diff)
          validation_results$spatial_mismatches[[town_id]] <- list(
            area_outside_boundary = as.numeric(outside_area),
            percentage_outside = as.numeric(outside_area / sf::st_area(districts_union) * 100)
          )
        }
        
      }, error = function(e) {
        warning(sprintf("Error validating spatial relationship for %s (TOWN_ID: %s): %s", 
                       town_name, town_id, as.character(e)))
      })
    }
  }
  
  # Summary statistics
  message("\n=== District Validation Summary ===")
  message(sprintf("Municipalities with districts: %d", validation_results$total_with_districts))
  message(sprintf("Municipalities without districts: %d", length(validation_results$municipalities_without_districts)))
  
  return(validation_results)
}

#' Process municipal boundaries with all required transformations
#' 
#' @param gdb_path Path to geodatabase
#' @param target_crs Target CRS for all spatial data
#' @return List containing all_boundaries, mbta_boundaries, municipality_lookup, municipality_lookup_with_geom, mbta_communities_list
#' @export
process_municipal_boundaries <- function(gdb_path = "data/organized/municipal_boundaries/townssurvey_gdb/townssurvey.gdb",
                                       target_crs = "EPSG:26986") {
  
  # Read all municipal boundaries
  message("Reading municipal boundaries from geodatabase...")
  all_boundaries <- read_municipal_boundaries(gdb_path = gdb_path, target_crs = target_crs)
  
  # Get MBTA communities list
  message("\nIdentifying MBTA communities...")
  mbta_communities <- get_mbta_communities_list()
  
  # Filter to MBTA communities only
  mbta_boundaries <- filter_to_mbta_communities(all_boundaries, mbta_communities)
  
  # Create lookup tables
  message("\nCreating lookup tables...")
  municipality_lookup <- create_municipality_lookup(mbta_boundaries, include_geometry = FALSE)
  municipality_lookup_with_geom <- create_municipality_lookup(mbta_boundaries, include_geometry = TRUE)
  
  # Return all processed data
  return(list(
    all_boundaries = all_boundaries,
    mbta_boundaries = mbta_boundaries,
    municipality_lookup = municipality_lookup,
    municipality_lookup_with_geom = municipality_lookup_with_geom,
    mbta_communities_list = mbta_communities
  ))
}