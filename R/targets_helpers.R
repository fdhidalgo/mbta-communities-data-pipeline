# Helper functions for targets pipeline
# Load configuration
source(file.path("R", "targets_config.R"))

#' Load and validate municipal district data
#'
#' @param municipality_list List of municipalities to process
#' @param municipality_files Named list of files for each municipality
#' @param mbta_municipal_boundaries SF object with municipal boundaries
#' @return Validation results from validate_municipal_district_relationships_by_town_id
load_and_validate_districts <- function(
  municipality_list,
  municipality_files,
  mbta_municipal_boundaries
) {
  # Read district shapefiles for validation using TOWN_ID-based mapping
  district_data <- list()
  folder_to_town_mapping <- create_folder_to_town_mapping(
    municipality_list,
    unique(mbta_municipal_boundaries$TOWN)
  )

  for (muni in municipality_list) {
    files <- municipality_files[[muni]]
    if (length(files) > 0) {
      tryCatch(
        {
          shp <- read_shapefile_validated(files[1], validate = TRUE)
          if (!is.null(shp)) {
            # Use TOWN name as key (mapped from folder name) for proper matching
            town_name <- folder_to_town_mapping[muni]

            # Get expected TOWN_ID for this municipality
            expected_town_id <- mbta_municipal_boundaries$TOWN_ID[
              mbta_municipal_boundaries$TOWN == town_name
            ]
            if (length(expected_town_id) == 1) {
              # Validate and standardize Muni_ID field to match TOWN_ID
              muni_id_validation <- validate_muni_id_town_id_mapping(
                shp,
                expected_town_id,
                town_name
              )
              if (length(muni_id_validation$messages) > 0) {
                for (msg in muni_id_validation$messages) {
                  message(paste("Muni_ID validation for", town_name, ":", msg))
                }
              }
              # Use corrected data
              district_data[[town_name]] <- muni_id_validation$corrected_data
            } else {
              district_data[[town_name]] <- shp
              warning(paste("Could not find unique TOWN_ID for", town_name))
            }
          }
        },
        error = function(e) {
          warning(paste(
            "Failed to read district data for",
            muni,
            ":",
            as.character(e)
          ))
        }
      )
    }
  }

  # Validate relationships using TOWN_ID-based approach
  validate_municipal_district_relationships_by_town_id(
    mbta_municipal_boundaries,
    district_data
  )
}

#' Create comprehensive spatial data index
#'
#' @param municipality_lookup_table Table with TOWN_ID as primary key
#' @param municipality_list List of municipalities
#' @param municipal_district_validation Validation results from district processing
#' @return Enhanced index with district availability and coverage information
create_spatial_data_index <- function(
  municipality_lookup_table,
  municipality_list,
  municipal_district_validation
) {
  # Create comprehensive index of all spatial data by TOWN_ID
  index <- municipality_lookup_table

  # Create municipality folder name to TOWN_ID mapping for district data availability
  # Map municipality folder names to TOWN names, then check availability
  folder_to_town_mapping <- create_folder_to_town_mapping(
    municipality_list,
    unique(index$TOWN)
  )
  available_towns <- folder_to_town_mapping[municipality_list]

  # Add district availability information using proper TOWN_ID-based matching
  index$has_district_data <- index$TOWN %in% available_towns

  # Add validation results using TOWN_ID-based matching
  if (
    length(
      municipal_district_validation$municipalities_without_districts_town_id
    ) >
      0
  ) {
    index$missing_districts <- as.character(index$TOWN_ID) %in%
      municipal_district_validation$municipalities_without_districts_town_id
  } else {
    index$missing_districts <- FALSE
  }

  return(index)
}

#' Enhance spatial data index with assessor data information
#'
#' @param spatial_data_index Base spatial data index
#' @param mbta_assessor_data Assessor data with TOWN_ID
#' @param mbta_tax_parcels Tax parcel data with TOWN_ID
#' @param assessor_data_validation Validation results from assessor data processing
#' @return Enhanced index with assessor data availability and statistics
enhance_index_with_assessor <- function(
  spatial_data_index,
  mbta_assessor_data,
  mbta_tax_parcels,
  assessor_data_validation
) {
  # Start with existing spatial data index
  index_updated <- spatial_data_index

  # Add assessor data availability by TOWN_ID
  assessor_town_ids <- unique(mbta_assessor_data$TOWN_ID)
  parcel_town_ids <- unique(mbta_tax_parcels$TOWN_ID)

  index_updated$has_assessor_data <- index_updated$TOWN_ID %in%
    assessor_town_ids
  index_updated$has_parcel_data <- index_updated$TOWN_ID %in% parcel_town_ids

  # Add parcel counts by municipality
  parcel_counts <- table(mbta_tax_parcels$TOWN_ID)
  assessor_counts <- table(mbta_assessor_data$TOWN_ID)

  index_updated$parcel_count <- as.integer(parcel_counts[as.character(
    index_updated$TOWN_ID
  )])
  index_updated$assessor_record_count <- as.integer(assessor_counts[as.character(
    index_updated$TOWN_ID
  )])

  # Replace NA with 0 for municipalities without data
  index_updated$parcel_count[is.na(index_updated$parcel_count)] <- 0L
  index_updated$assessor_record_count[is.na(
    index_updated$assessor_record_count
  )] <- 0L

  # Add linkage rate from validation results
  validation_summary <- assessor_data_validation$municipality_summary
  if (!is.null(validation_summary) && nrow(validation_summary) > 0) {
    # Calculate linkage rate as percentage of parcels with assessor data
    linkage_summary <- validation_summary |>
      dplyr::group_by(TOWN_ID) |>
      dplyr::summarise(
        total_parcels = dplyr::first(unique_parcels),
        total_assessor = dplyr::first(unique_assessor),
        .groups = "drop"
      ) |>
      dplyr::mutate(
        assessor_linkage_rate = round(
          pmin(total_assessor / total_parcels * 100, 100),
          2
        )
      ) |>
      dplyr::select(TOWN_ID, assessor_linkage_rate)

    # Use left join to add linkage rates
    index_updated <- dplyr::left_join(
      index_updated,
      linkage_summary,
      by = "TOWN_ID"
    )
  } else {
    index_updated$assessor_linkage_rate <- NA_real_
  }

  return(index_updated)
}

# Helper functions for process_mbta_district_geometries ----------------------

#' Read and validate a single municipality shapefile
#'
#' @param shapefile_path Path to the shapefile
#' @param municipality_name Name of the municipality (for error messages)
#' @return SF object or NULL if reading fails
read_municipality_shapefile <- function(shapefile_path, municipality_name) {
  tryCatch(
    {
      # Read with validation and transform to MA State Plane CRS
      shp <- read_shapefile_validated(
        shapefile_path,
        validate = TRUE,
        target_crs = "EPSG:26986"
      )
      if (!is.null(shp) && nrow(shp) > 0) {
        return(shp)
      } else {
        return(NULL)
      }
    },
    error = function(e) {
      warning(paste(
        "Failed to read district data for",
        municipality_name,
        ":",
        as.character(e)
      ))
      return(NULL)
    }
  )
}

#' Standardize district columns using declarative approach
#'
#' @param shp SF object with district data
#' @param town_id Integer TOWN_ID for this municipality
#' @param town_name Character name of the town
#' @return SF object with standardized columns
standardize_district_columns <- function(shp, town_id, town_name) {
  # Get geometry column name
  geom_col <- attr(shp, "sf_column")

  # Check which columns exist
  has_muni <- "Muni" %in% names(shp)
  has_muni_id <- "Muni_ID" %in% names(shp)
  has_zone_name <- "ZoneName" %in% names(shp)
  has_zone_abbr <- "ZoneAbbr" %in% names(shp)
  has_zone_code <- "ZoneCode" %in% names(shp)
  has_is_overlay <- "IsOverlay" %in% names(shp)
  has_date <- "Date" %in% names(shp)

  # Use dplyr to declaratively transform columns
  result <- shp |>
    dplyr::mutate(
      # Required columns with specific values
      TOWN_ID = as.integer(town_id),

      # Columns with defaults if missing
      Muni = if (has_muni) as.character(Muni) else town_name,
      Muni_ID = if (has_muni_id) as.integer(Muni_ID) else as.integer(town_id),

      # Optional columns with NA defaults
      ZoneName = if (has_zone_name) as.character(ZoneName) else NA_character_,
      ZoneAbbr = if (has_zone_abbr) as.character(ZoneAbbr) else NA_character_,
      ZoneCode = if (has_zone_code) as.character(ZoneCode) else NA_character_,
      IsOverlay = if (has_is_overlay) as.integer(IsOverlay) else NA_integer_,

      # Date with format handling
      Date = if (has_date) {
        TYPE_CONVERTERS[["Date"]](Date)
      } else {
        as.Date(NA)
      }
    ) |>
    # Select only essential columns plus geometry
    dplyr::select(dplyr::all_of(c(DISTRICT_ESSENTIAL_COLUMNS, geom_col)))

  return(result)
}

#' Process a single municipality's district data
#'
#' @param muni Municipality folder name
#' @param files Vector of file paths for this municipality
#' @param folder_to_town_mapping Named vector mapping folder names to town names
#' @param mbta_municipal_boundaries SF object with municipal boundaries
#' @return List with processed data and messages, or NULL if processing fails
process_single_municipality <- function(
  muni,
  files,
  folder_to_town_mapping,
  mbta_municipal_boundaries
) {
  messages <- character()

  if (length(files) == 0) {
    return(NULL)
  }

  # Read the first shapefile
  shp <- read_municipality_shapefile(files[1], muni)
  if (is.null(shp)) {
    return(NULL)
  }

  # Get the proper TOWN name and ID
  town_name <- folder_to_town_mapping[muni]
  town_id <- mbta_municipal_boundaries$TOWN_ID[
    mbta_municipal_boundaries$TOWN == town_name
  ]

  if (length(town_id) != 1) {
    messages <- c(
      messages,
      paste("Could not find unique TOWN_ID for", town_name)
    )
    return(list(data = NULL, messages = messages))
  }

  # Standardize columns
  standardized <- standardize_district_columns(shp, town_id, town_name)

  # Validate Muni_ID matches TOWN_ID
  muni_id_validation <- validate_muni_id_town_id_mapping(
    standardized,
    town_id,
    town_name
  )
  if (length(muni_id_validation$messages) > 0) {
    messages <- c(
      messages,
      paste(
        "Muni_ID validation for",
        town_name,
        ":",
        muni_id_validation$messages
      )
    )
    standardized <- muni_id_validation$corrected_data
  }

  return(list(data = standardized, messages = messages))
}

#' Combine and summarize district geometries
#'
#' @param district_list List of processed district data
#' @return Combined SF object with summary messages
combine_district_geometries <- function(district_list) {
  # Filter out NULL entries
  valid_districts <- district_list[!sapply(district_list, is.null)]
  valid_districts <- valid_districts[sapply(valid_districts, function(x) {
    !is.null(x$data)
  })]

  if (length(valid_districts) == 0) {
    warning("No district data successfully loaded")
    return(NULL)
  }

  # Extract data frames
  district_data <- lapply(valid_districts, function(x) x$data)

  # Combine all districts
  combined_districts <- do.call(rbind, district_data)

  # Generate summary
  summary_info <- list(
    municipalities_processed = length(valid_districts),
    total_districts = nrow(combined_districts),
    unique_municipalities = length(unique(combined_districts$Muni)),
    districts_with_zone_names = sum(!is.na(combined_districts$ZoneName)),
    overlay_districts = sum(combined_districts$IsOverlay == 1, na.rm = TRUE),
    districts_with_dates = sum(!is.na(combined_districts$Date))
  )

  attr(combined_districts, "summary_info") <- summary_info

  # Collect all messages
  all_messages <- unlist(lapply(valid_districts, function(x) x$messages))
  if (length(all_messages) > 0) {
    attr(combined_districts, "processing_messages") <- all_messages
  }

  return(combined_districts)
}

#' Process MBTA district geometries from shapefiles
#'
#' @param municipality_list List of municipalities to process
#' @param municipality_files Named list of files for each municipality
#' @param mbta_municipal_boundaries SF object with municipal boundaries
#' @return SF object with all district geometries and proper TOWN_ID field
process_mbta_district_geometries <- function(
  municipality_list,
  municipality_files,
  mbta_municipal_boundaries
) {
  # Create folder to town mapping
  folder_to_town_mapping <- create_folder_to_town_mapping(
    municipality_list,
    unique(mbta_municipal_boundaries$TOWN)
  )

  # Process each municipality
  district_list <- lapply(municipality_list, function(muni) {
    process_single_municipality(
      muni,
      municipality_files[[muni]],
      folder_to_town_mapping,
      mbta_municipal_boundaries
    )
  })

  # Combine and return results
  combined <- combine_district_geometries(district_list)

  # Print summary if available
  if (!is.null(combined)) {
    summary_info <- attr(combined, "summary_info")
    if (!is.null(summary_info)) {
      message("Processing MBTA district shapefiles...")
      message(paste(
        "\nSuccessfully processed districts for",
        summary_info$municipalities_processed,
        "municipalities"
      ))
      message(paste(
        "Combined",
        summary_info$total_districts,
        "district polygons"
      ))

      message("\n=== Combined District Summary ===")
      message(paste("Total districts:", summary_info$total_districts))
      message(paste("Municipalities:", summary_info$unique_municipalities))
      message(paste(
        "Districts with zone names:",
        summary_info$districts_with_zone_names
      ))
      message(paste("Overlay districts:", summary_info$overlay_districts))
      message(paste("Districts with dates:", summary_info$districts_with_dates))
    }

    # Print any processing messages
    processing_messages <- attr(combined, "processing_messages")
    if (!is.null(processing_messages) && length(processing_messages) > 0) {
      message("\n=== Processing Messages ===")
      for (msg in processing_messages) {
        message(paste("  ", msg))
      }
    }
  }

  return(combined)
}

#' Filter municipalities to only those with district shapefile data
#'
#' @param municipality_lookup_table Full municipality lookup table
#' @param mbta_district_geometries District geometries with TOWN_ID
#' @return Filtered municipality lookup table with only compliant municipalities
filter_compliant_municipalities <- function(
  municipality_lookup_table,
  mbta_district_geometries
) {
  # Get unique TOWN_IDs from district geometries
  district_town_ids <- unique(mbta_district_geometries$TOWN_ID)

  # Filter to only municipalities with district data
  compliant_munis <- municipality_lookup_table |>
    dplyr::filter(TOWN_ID %in% district_town_ids) |>
    dplyr::arrange(TOWN)

  # Add summary information as attribute
  attr(compliant_munis, "summary_message") <- paste(
    "Found",
    nrow(compliant_munis),
    "municipalities with compliant zones"
  )

  return(compliant_munis)
}

#' Create final spatial index with only compliant municipalities
#'
#' @param spatial_data_index_with_assessor Full spatial data index
#' @param compliant_municipalities Filtered municipality list
#' @return Filtered spatial index for pipeline outputs
create_final_spatial_index <- function(
  spatial_data_index_with_assessor,
  compliant_municipalities
) {
  spatial_data_index_with_assessor |>
    dplyr::filter(TOWN_ID %in% compliant_municipalities$TOWN_ID)
}
