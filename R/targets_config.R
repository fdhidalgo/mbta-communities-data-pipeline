# Configuration for targets pipeline
# This file contains configuration constants used throughout the targets pipeline

# District shapefile column specifications
# Defines the essential columns, their types, and default values
DISTRICT_COLUMN_SPECS <- list(
  TOWN_ID = list(type = "integer", default = NULL),  # Set from municipality lookup
  Muni_ID = list(type = "integer", default = "TOWN_ID"),  # Defaults to TOWN_ID
  Muni = list(type = "character", default = NULL),  # Set from town name
  ZoneName = list(type = "character", default = NA_character_),
  ZoneAbbr = list(type = "character", default = NA_character_),
  ZoneCode = list(type = "character", default = NA_character_),
  IsOverlay = list(type = "integer", default = NA_integer_),
  Date = list(type = "Date", default = as.Date(NA))
)

# Get column names from specs
DISTRICT_ESSENTIAL_COLUMNS <- names(DISTRICT_COLUMN_SPECS)

# Type conversion functions for each column type
TYPE_CONVERTERS <- list(
  integer = as.integer,
  character = as.character,
  Date = function(x) {
    if (is.character(x)) {
      # Try multiple date formats
      result <- as.Date(x, format = "%Y-%m-%d")
      if (any(is.na(result) & !is.na(x))) {
        result <- as.Date(x, format = "%m/%d/%Y")
      }
      return(result)
    } else if (inherits(x, "Date")) {
      return(x)
    } else {
      return(as.Date(x))
    }
  }
)