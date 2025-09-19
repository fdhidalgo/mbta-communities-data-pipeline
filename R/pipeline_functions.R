# MBTA Communities Pipeline Functions
# Functions used for shapefile metadata processing in the targets pipeline

#' Null coalescing operator
#' @param x First value
#' @param y Alternative value if x is NULL
#' @return x if not NULL, otherwise y
`%||%` <- function(x, y) {
  if (is.null(x)) y else x
}

#' Extract metadata from shapefile
#' 
#' @param shp_path Path to shapefile
#' @return list with metadata
extract_shapefile_metadata <- function(shp_path) {
  tryCatch({
    # Read shapefile to get metadata
    shp <- sf::st_read(shp_path, quiet = TRUE)
    
    # Extract metadata
    bbox <- sf::st_bbox(shp)
    crs_obj <- sf::st_crs(shp)
    # Extract just the input string from CRS object
    crs_string <- if (!is.na(crs_obj)) crs_obj$input else NA_character_
    
    metadata <- list(
      file_path = shp_path,
      crs = crs_string,
      geometry_type = as.character(sf::st_geometry_type(shp)[1]),
      feature_count = nrow(shp),
      extent_xmin = as.numeric(bbox[1]),
      extent_ymin = as.numeric(bbox[2]), 
      extent_xmax = as.numeric(bbox[3]),
      extent_ymax = as.numeric(bbox[4]),
      attribute_fields = paste(names(shp)[names(shp) != attr(shp, "sf_column")], collapse = "; "),
      file_size = file.info(shp_path)$size
    )
    
    return(metadata)
  }, error = function(e) {
    # Return error information if file can't be read
    list(
      file_path = shp_path,
      error = as.character(e),
      file_size = file.info(shp_path)$size
    )
  })
}

#' Parse filename to extract metadata
#' 
#' @param filename Name of the shapefile
#' @param municipality Municipality name for context
#' @return list with parsed metadata
parse_filename_metadata <- function(filename, municipality = NULL) {
  # Remove .shp extension
  base_name <- gsub("\\.shp$", "", filename, ignore.case = TRUE)
  
  # Initialize metadata
  metadata <- list(
    original_filename = filename,
    municipality_from_filename = NA,
    date_extracted = NA,
    version_indicator = NA
  )
  
  # Extract municipality name if present in standardized format
  if (grepl("^[A-Za-z\\s]+_MBTA", base_name, ignore.case = TRUE)) {
    muni_match <- regmatches(base_name, regexpr("^[A-Za-z\\s]+(?=_MBTA)", base_name, ignore.case = TRUE, perl = TRUE))
    if (length(muni_match) > 0) {
      metadata$municipality_from_filename <- muni_match
    }
  }
  
  # Extract date in YYYYMMDD format
  date_pattern <- "\\b(20\\d{6})\\b"
  date_match <- regmatches(base_name, regexpr(date_pattern, base_name))
  if (length(date_match) > 0) {
    metadata$date_extracted <- date_match
  }
  
  # Extract version indicators (numbers, letters at end)
  version_pattern <- "(_\\d+|_[A-Za-z]+)$"
  version_match <- regmatches(base_name, regexpr(version_pattern, base_name))
  if (length(version_match) > 0) {
    metadata$version_indicator <- gsub("^_", "", version_match)
  }
  
  return(metadata)
}

#' Process all shapefiles and create comprehensive metadata
#' 
#' @param file_paths Vector of file paths to process
#' @return data.frame with complete metadata for all shapefiles
process_shapefile_metadata <- function(file_paths) {
  # Process each file and collect results in a list first
  metadata_list <- purrr::map(file_paths, function(shp_path) {
    # Extract municipality from path (parent directory of the shapefile)
    municipality <- basename(dirname(shp_path))
    file_name <- basename(shp_path)
    
    # Extract spatial metadata
    spatial_meta <- extract_shapefile_metadata(shp_path)
    
    # Parse filename metadata
    filename_meta <- parse_filename_metadata(file_name, municipality)
    
    # Create a single row data frame
    data.frame(
      municipality = municipality,
      file_name = file_name,
      file_path = spatial_meta$file_path %||% shp_path,
      crs = spatial_meta$crs %||% NA_character_,
      geometry_type = spatial_meta$geometry_type %||% NA_character_,
      feature_count = spatial_meta$feature_count %||% NA_integer_,
      extent_xmin = spatial_meta$extent_xmin %||% NA_real_,
      extent_ymin = spatial_meta$extent_ymin %||% NA_real_,
      extent_xmax = spatial_meta$extent_xmax %||% NA_real_,
      extent_ymax = spatial_meta$extent_ymax %||% NA_real_,
      attribute_fields = spatial_meta$attribute_fields %||% NA_character_,
      file_size = spatial_meta$file_size %||% NA_real_,
      original_filename = filename_meta$original_filename %||% NA_character_,
      municipality_from_filename = filename_meta$municipality_from_filename %||% NA_character_,
      date_extracted = filename_meta$date_extracted %||% NA_character_,
      version_indicator = filename_meta$version_indicator %||% NA_character_,
      stringsAsFactors = FALSE
    )
  })
  
  # Bind all rows together
  metadata_df <- do.call(rbind, metadata_list)
  
  return(metadata_df)
}