# MBTA Communities Geometry Utility Functions
# Functions for handling geometric operations, particularly linearization of curved geometries

#' Linearize curved geometries and remove Z/M dimensions from an sf object
#'
#' This function detects curved geometry types (e.g., CURVEPOLYGON) and
#' converts them to their linear approximations (e.g., POLYGON). It uses
#' GDAL's GeoPackage driver which automatically linearizes curves on write.
#' Additionally, it removes Z and M dimensions to ensure 2D geometries.
#'
#' @param sf_obj An sf object
#' @param check_first Logical, whether to check for curves before processing (default: TRUE)
#' @return An sf object with linearized 2D geometries
#' @export
linearize_geometries <- function(sf_obj, check_first = TRUE) {
  require(sf)
  
  if (is.null(sf_obj) || nrow(sf_obj) == 0) {
    return(sf_obj)
  }
  
  # Remove Z and M dimensions if present
  # Note: Even after st_zm, WKT output may still contain Z markers with zero values
  # Using WKB for database loading is more robust
  geom_types <- unique(sf::st_geometry_type(sf_obj))
  has_z_or_m <- any(grepl(" Z| M|ZM", as.character(geom_types)))
  
  if (has_z_or_m) {
    message("Removing Z/M dimensions from geometries...")
    tryCatch({
      sf_obj <- sf::st_zm(sf_obj, drop = TRUE, what = "ZM")
    }, error = function(e) {
      message("Warning: Could not remove Z/M dimensions: ", e$message)
    })
  }
  
  # Check if linearization is needed
  if (check_first) {
    geom_types <- unique(sf::st_geometry_type(sf_obj))
    has_curves <- any(grepl("CURVE|SURFACE", as.character(geom_types)))
    
    if (!has_curves) {
      message("No curved geometries detected, returning processed object")
      return(sf_obj)
    }
  }
  
  message("Linearizing curved geometries via GDAL...")
  
  # Use temporary file for GDAL processing
  # Note: /vsimem/ requires GDAL >= 2.3 and proper sf configuration
  # Using regular temp file for compatibility
  temp_gpkg <- tempfile(fileext = ".gpkg")
  
  # Ensure cleanup
  on.exit({
    if (file.exists(temp_gpkg)) {
      unlink(temp_gpkg)
    }
  })
  
  # Write to GeoPackage - GDAL automatically linearizes curves
  sf::st_write(sf_obj, temp_gpkg, 
               driver = "GPKG",
               layer = "linearized",
               layer_options = c("SPATIAL_INDEX=NO"),
               quiet = TRUE,
               append = FALSE)
  
  # Read back linearized geometries
  sf_linear <- sf::st_read(temp_gpkg, 
                          layer = "linearized",
                          quiet = TRUE)
  
  # No need to reorder columns - sf handles this properly
  
  return(sf_linear)
}

#' Check if an sf object contains curved geometries
#'
#' @param sf_obj An sf object
#' @return Logical indicating if curved geometries are present
#' @export
has_curved_geometries <- function(sf_obj) {
  if (is.null(sf_obj) || nrow(sf_obj) == 0) {
    return(FALSE)
  }
  
  geom_types <- unique(sf::st_geometry_type(sf_obj))
  return(any(grepl("CURVE|SURFACE", as.character(geom_types))))
}

#' Safely apply st_make_valid to geometries
#'
#' This function attempts to fix invalid geometries, with fallback options
#' if st_make_valid fails (which can happen with certain geometry types).
#'
#' @param sf_obj An sf object
#' @param verbose Logical, whether to print messages (default: TRUE)
#' @return An sf object with validated geometries
#' @export
safe_make_valid <- function(sf_obj, verbose = TRUE) {
  require(sf)
  
  if (is.null(sf_obj) || nrow(sf_obj) == 0) {
    return(sf_obj)
  }
  
  # Check for invalid geometries
  invalid_idx <- which(!sf::st_is_valid(sf_obj))
  
  if (length(invalid_idx) == 0) {
    if (verbose) message("All geometries are valid")
    return(sf_obj)
  }
  
  if (verbose) {
    message(sprintf("Found %d invalid geometries, attempting to fix...", 
                   length(invalid_idx)))
  }
  
  # Try to fix each invalid geometry
  for (i in invalid_idx) {
    tryCatch({
      # First try st_make_valid
      sf_obj[i, ] <- sf::st_make_valid(sf_obj[i, ])
    }, error = function(e) {
      # If that fails, try buffer(0)
      tryCatch({
        sf_obj[i, ] <- sf::st_buffer(sf_obj[i, ], 0)
      }, error = function(e2) {
        # Last resort: skip this geometry
        if (verbose) {
          warning(sprintf("Could not fix geometry at row %d, keeping original", i))
        }
      })
    })
  }
  
  # Final check
  still_invalid <- which(!sf::st_is_valid(sf_obj))
  if (length(still_invalid) > 0 && verbose) {
    warning(sprintf("Still have %d invalid geometries after attempted fixes", 
                   length(still_invalid)))
  }
  
  return(sf_obj)
}