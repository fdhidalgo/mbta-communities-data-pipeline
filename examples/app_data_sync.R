# MBTA Communities Shiny App - Data Sync Example
#
# This file demonstrates how to integrate the S3 data handoff functions
# into a Shiny application for automatic database synchronization.
#
# Copy this code into your Shiny app repository and adapt as needed.

# ============================================================================
# SETUP: Copy s3_data_handoff.R to your Shiny app's R/ directory
# ============================================================================

# You'll need to copy R/s3_data_handoff.R from this repository to your
# Shiny app's R/ directory, then source it:
# source("R/s3_data_handoff.R")

# Required packages (add to your app's dependencies)
# library(paws.storage)
# library(jsonlite)
# library(DBI)
# library(duckdb)

# ============================================================================
# MAIN SYNC FUNCTION - Use this in your app's global.R
# ============================================================================

#' Sync database from data pipeline with smart caching
#'
#' This function checks if a newer version of the database is available
#' in S3 and downloads it if needed. Use this in your app's startup.
#'
#' @param local_dir Directory where to store the database locally
#' @param force_download Force download even if local file is recent
#' @param cache_hours How many hours to consider local file valid
#' @return Path to the local database file
sync_database_from_pipeline <- function(local_dir = "data/processed",
                                       force_download = FALSE,
                                       cache_hours = 24) {

  # Ensure local directory exists
  if (!dir.exists(local_dir)) {
    dir.create(local_dir, recursive = TRUE, showWarnings = FALSE)
  }

  local_path <- file.path(local_dir, "mbta_spatial.duckdb")

  # Check if update needed
  if (force_download || check_database_update(local_path)) {
    message("=== MBTA Communities Database Sync ===")
    message("Downloading latest database from S3...")

    tryCatch({
      download_database_from_s3(
        local_path = local_path,
        check_cache = TRUE,
        cache_hours = cache_hours,
        force_download = force_download
      )
      message("Database sync completed successfully")

    }, error = function(e) {
      message("Error downloading database: ", e$message)
      if (file.exists(local_path)) {
        message("Using existing local database")
      } else {
        stop("No database available locally or from S3")
      }
    })

  } else {
    message("Local database is up to date")
  }

  # Verify database file exists and is valid
  if (!file.exists(local_path)) {
    stop("Database file not found after sync: ", local_path)
  }

  # Quick connection test
  tryCatch({
    con <- DBI::dbConnect(duckdb::duckdb(), dbdir = local_path, read_only = TRUE)
    tables <- DBI::dbListTables(con)
    DBI::dbDisconnect(con)
    message("Database verified: ", length(tables), " tables available")
  }, error = function(e) {
    stop("Database file appears corrupted: ", e$message)
  })

  return(local_path)
}

# ============================================================================
# GLOBAL.R INTEGRATION EXAMPLE
# ============================================================================

# Add this to your global.R file:

# # Load S3 data handoff functions
# source("R/s3_data_handoff.R")
#
# # Sync database on app startup
# message("Starting MBTA Communities Shiny App...")
# db_path <- sync_database_from_pipeline(
#   local_dir = "data/processed",
#   force_download = FALSE,  # Set to TRUE for development/testing
#   cache_hours = 24        # Cache for 24 hours in production
# )
#
# # Verify database is ready
# message("Database ready at: ", db_path)
# message("File size: ", round(file.size(db_path) / 1024^2, 1), " MB")

# ============================================================================
# DATABASE CONNECTION HELPER
# ============================================================================

#' Create a read-only connection to the synced database
#'
#' @param db_path Path to the local database (from sync_database_from_pipeline)
#' @return DBI connection object
connect_to_database <- function(db_path) {
  if (!file.exists(db_path)) {
    stop("Database file not found: ", db_path)
  }

  con <- DBI::dbConnect(
    duckdb::duckdb(),
    dbdir = db_path,
    read_only = TRUE
  )

  return(con)
}

# ============================================================================
# USAGE IN SHINY SERVER/UI
# ============================================================================

# Example usage in your Shiny server function:

# server <- function(input, output, session) {
#
#   # Create reactive database connection
#   db_connection <- reactive({
#     connect_to_database(db_path)
#   })
#
#   # Example: Query municipalities
#   municipalities <- reactive({
#     con <- db_connection()
#     on.exit(DBI::dbDisconnect(con))
#
#     DBI::dbGetQuery(con, "
#       SELECT DISTINCT TOWN
#       FROM municipal_boundaries
#       ORDER BY TOWN
#     ")
#   })
#
#   # Example: Query parcels for selected town
#   parcels_data <- reactive({
#     req(input$selected_town)
#
#     con <- db_connection()
#     on.exit(DBI::dbDisconnect(con))
#
#     DBI::dbGetQuery(con, "
#       SELECT *
#       FROM parcels
#       WHERE TOWN = ?
#       LIMIT 1000
#     ", params = list(input$selected_town))
#   })
#
#   # Your existing server logic...
# }

# ============================================================================
# DEVELOPMENT HELPERS
# ============================================================================

#' Check database status and metadata
#'
#' @param db_path Path to local database
#' @return List with database information
check_database_status <- function(db_path = "data/processed/mbta_spatial.duckdb") {
  status <- list()

  # Local file info
  if (file.exists(db_path)) {
    status$local_exists <- TRUE
    status$local_size_mb <- round(file.size(db_path) / 1024^2, 1)
    status$local_modified <- file.mtime(db_path)

    # Test database connection
    tryCatch({
      con <- DBI::dbConnect(duckdb::duckdb(), dbdir = db_path, read_only = TRUE)
      status$local_tables <- DBI::dbListTables(con)
      status$local_table_count <- length(status$local_tables)
      DBI::dbDisconnect(con)
      status$local_valid <- TRUE
    }, error = function(e) {
      status$local_valid <- FALSE
      status$local_error <- e$message
    })
  } else {
    status$local_exists <- FALSE
  }

  # S3 info
  tryCatch({
    s3_info <- get_s3_database_info()
    status$s3_exists <- s3_info$file_exists
    if (s3_info$file_exists) {
      status$s3_size_mb <- s3_info$file_size_mb
      status$s3_modified <- s3_info$last_modified
      if (!is.null(s3_info$metadata)) {
        status$s3_metadata <- s3_info$metadata
      }
    }
  }, error = function(e) {
    status$s3_error <- e$message
  })

  return(status)
}

#' Force refresh database from S3
#'
#' @param local_dir Directory for local database
#' @return Path to refreshed database
force_database_refresh <- function(local_dir = "data/processed") {
  message("Forcing database refresh from S3...")
  return(sync_database_from_pipeline(
    local_dir = local_dir,
    force_download = TRUE
  ))
}

# ============================================================================
# EXAMPLE DEPLOYMENT SCRIPT
# ============================================================================

# Example for Docker deployment or server setup:

# deploy_app_with_database <- function() {
#   message("=== MBTA Communities App Deployment ===")
#
#   # 1. Ensure required packages are installed
#   required_packages <- c("shiny", "duckdb", "DBI", "paws.storage", "jsonlite")
#   missing_packages <- required_packages[!required_packages %in% installed.packages()[,1]]
#   if (length(missing_packages) > 0) {
#     install.packages(missing_packages)
#   }
#
#   # 2. Download latest database
#   db_path <- sync_database_from_pipeline(force_download = TRUE)
#
#   # 3. Verify database
#   status <- check_database_status(db_path)
#   if (!status$local_valid) {
#     stop("Database validation failed")
#   }
#
#   message("Deployment ready. Database: ", status$local_table_count, " tables, ",
#           status$local_size_mb, " MB")
#
#   return(db_path)
# }

# ============================================================================
# MONITORING AND MAINTENANCE
# ============================================================================

#' Generate database sync report
#'
#' @return Formatted report string
generate_sync_report <- function() {
  status <- check_database_status()

  report <- paste0(
    "=== MBTA Communities Database Status ===\n",
    "Local Database:\n",
    "  Exists: ", status$local_exists, "\n"
  )

  if (status$local_exists) {
    report <- paste0(report,
      "  Size: ", status$local_size_mb, " MB\n",
      "  Modified: ", status$local_modified, "\n",
      "  Valid: ", status$local_valid, "\n",
      "  Tables: ", status$local_table_count, "\n"
    )
  }

  report <- paste0(report,
    "\nS3 Database:\n",
    "  Exists: ", status$s3_exists, "\n"
  )

  if (status$s3_exists) {
    report <- paste0(report,
      "  Size: ", status$s3_size_mb, " MB\n",
      "  Modified: ", status$s3_modified, "\n"
    )
  }

  return(report)
}

# Usage examples:
# cat(generate_sync_report())
# status <- check_database_status()
# db_path <- force_database_refresh()