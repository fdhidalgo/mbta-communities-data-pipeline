# S3 Data Handoff Functions for MBTA Communities Pipeline
#
# Functions for uploading and downloading the DuckDB database to/from S3
# for handoff between the data pipeline and Shiny application.

#' Upload DuckDB database to S3 with metadata
#'
#' @param db_path Path to the local DuckDB database file
#' @param bucket S3 bucket name
#' @param key S3 key/path for the database file
#' @param create_metadata Whether to create and upload metadata file
#' @return List with S3 paths and upload info
upload_database_to_s3 <- function(db_path,
                                  bucket = "mbta-communities-targets-dhidalgo",
                                  key = "releases/mbta_spatial.duckdb",
                                  create_metadata = TRUE,
                                  multipart_threshold = 100 * 1024^2) {  # 100MB threshold

  if (!file.exists(db_path)) {
    stop("Database file not found: ", db_path)
  }

  # Initialize S3 client
  s3 <- paws.storage::s3()

  # Get file info
  file_size <- file.size(db_path)
  file_size_mb <- round(file_size / 1024^2, 1)

  message("Uploading database to S3...")
  message("File: ", db_path)
  message("Size: ", file_size_mb, " MB")
  message("Bucket: ", bucket)
  message("Key: ", key)

  # Choose upload method based on file size
  if (file_size > multipart_threshold) {
    message("Using multipart upload for large file (>", round(multipart_threshold / 1024^2, 1), "MB)")
    result <- upload_large_file_multipart(db_path, bucket, key, s3)
  } else {
    message("Using simple upload for small file")
    result <- upload_simple(db_path, bucket, key, s3)
  }

  upload_time <- Sys.time()
  message("Upload completed at: ", upload_time)

  # Create and upload metadata if requested
  metadata_path <- NULL
  if (create_metadata) {
    metadata <- create_database_metadata(db_path, upload_time)
    metadata_key <- paste0(dirname(key), "/mbta_spatial_metadata.json")

    # Upload metadata as JSON
    metadata_json <- jsonlite::toJSON(metadata, pretty = TRUE, auto_unbox = TRUE)
    s3$put_object(
      Bucket = bucket,
      Key = metadata_key,
      Body = charToRaw(metadata_json),
      ContentType = "application/json"
    )

    metadata_path <- paste0("s3://", bucket, "/", metadata_key)
    message("Metadata uploaded to: ", metadata_path)
  }

  return(list(
    path = paste0("s3://", bucket, "/", key),
    metadata_path = metadata_path,
    upload_time = upload_time,
    file_size_mb = file_size_mb,
    etag = result$ETag
  ))
}

#' Upload file using simple put_object method
#'
#' @param file_path Path to the file to upload
#' @param bucket S3 bucket name
#' @param key S3 key/path for the file
#' @param s3 S3 client object
#' @return put_object result
upload_simple <- function(file_path, bucket, key, s3) {
  tryCatch({
    result <- s3$put_object(
      Bucket = bucket,
      Key = key,
      Body = file_path,
      ContentType = "application/octet-stream"
    )
    return(result)
  }, error = function(e) {
    stop("Failed to upload to S3 using simple method: ", e$message)
  })
}

#' Upload large file using multipart upload
#'
#' @param file_path Path to the file to upload
#' @param bucket S3 bucket name
#' @param key S3 key/path for the file
#' @param s3 S3 client object
#' @param chunk_size Size of each chunk in bytes (default 100MB)
#' @return Completed multipart upload result
upload_large_file_multipart <- function(file_path, bucket, key, s3, chunk_size = 100 * 1024^2) {

  file_size <- file.size(file_path)

  # Step 1: Initiate multipart upload
  message("Initiating multipart upload...")
  tryCatch({
    init_result <- s3$create_multipart_upload(
      Bucket = bucket,
      Key = key,
      ContentType = "application/octet-stream"
    )
    upload_id <- init_result$UploadId
    message("Upload ID: ", upload_id)
  }, error = function(e) {
    stop("Failed to initiate multipart upload: ", e$message)
  })

  # Step 2: Upload parts
  message("Uploading file in chunks...")
  parts <- list()
  part_number <- 1
  bytes_uploaded <- 0

  # Open file connection
  file_con <- file(file_path, "rb")
  on.exit(close(file_con), add = TRUE)

  tryCatch({
    while (bytes_uploaded < file_size) {
      # Calculate chunk size for this part
      remaining_bytes <- file_size - bytes_uploaded
      current_chunk_size <- min(chunk_size, remaining_bytes)

      # Read chunk
      chunk_data <- readBin(file_con, "raw", n = current_chunk_size)

      if (length(chunk_data) == 0) {
        break
      }

      # Upload part
      message("Uploading part ", part_number, " (",
              round(length(chunk_data) / 1024^2, 1), " MB)...")

      part_result <- s3$upload_part(
        Bucket = bucket,
        Key = key,
        PartNumber = part_number,
        UploadId = upload_id,
        Body = chunk_data
      )

      # Store part info for completion
      parts[[part_number]] <- list(
        ETag = part_result$ETag,
        PartNumber = part_number
      )

      bytes_uploaded <- bytes_uploaded + length(chunk_data)
      part_number <- part_number + 1

      # Progress update
      progress_pct <- round((bytes_uploaded / file_size) * 100, 1)
      message("Progress: ", progress_pct, "% (",
              round(bytes_uploaded / 1024^2, 1), "/",
              round(file_size / 1024^2, 1), " MB)")
    }

    # Step 3: Complete multipart upload
    message("Completing multipart upload...")
    complete_result <- s3$complete_multipart_upload(
      Bucket = bucket,
      Key = key,
      UploadId = upload_id,
      MultipartUpload = list(Parts = parts)
    )

    message("Multipart upload completed successfully")
    return(complete_result)

  }, error = function(e) {
    # Cleanup: abort multipart upload on error
    message("Error during multipart upload, aborting...")
    tryCatch({
      s3$abort_multipart_upload(
        Bucket = bucket,
        Key = key,
        UploadId = upload_id
      )
      message("Multipart upload aborted")
    }, error = function(abort_error) {
      message("Failed to abort multipart upload: ", abort_error$message)
    })

    stop("Failed to upload file using multipart upload: ", e$message)
  })
}

#' Download DuckDB database from S3 with caching
#'
#' @param local_path Local path where to save the database
#' @param bucket S3 bucket name
#' @param key S3 key/path for the database file
#' @param check_cache Whether to check if local file is recent enough
#' @param cache_hours How many hours to consider local file valid
#' @param force_download Force download even if cache is valid
#' @return Path to the local database file
download_database_from_s3 <- function(local_path,
                                      bucket = "mbta-communities-targets-dhidalgo",
                                      key = "releases/mbta_spatial.duckdb",
                                      check_cache = TRUE,
                                      cache_hours = 24,
                                      force_download = FALSE) {

  # Create directory if it doesn't exist
  dir.create(dirname(local_path), recursive = TRUE, showWarnings = FALSE)

  # Check if we need to download
  need_download <- force_download

  if (!need_download && check_cache && file.exists(local_path)) {
    # Check if local file is recent enough
    local_mtime <- file.mtime(local_path)
    age_hours <- as.numeric(difftime(Sys.time(), local_mtime, units = "hours"))

    if (age_hours < cache_hours) {
      message("Local database is recent (", round(age_hours, 1), " hours old). Skipping download.")
      return(local_path)
    } else {
      message("Local database is stale (", round(age_hours, 1), " hours old). Downloading update.")
      need_download <- TRUE
    }
  } else if (!file.exists(local_path)) {
    message("Local database not found. Downloading from S3.")
    need_download <- TRUE
  }

  if (need_download) {
    # Initialize S3 client
    s3 <- paws.storage::s3()

    message("Downloading database from S3...")
    message("Bucket: ", bucket)
    message("Key: ", key)
    message("Local path: ", local_path)

    tryCatch({
      # Download the file
      s3$download_file(
        Bucket = bucket,
        Key = key,
        Filename = local_path
      )

      # Verify the download
      if (!file.exists(local_path)) {
        stop("Download completed but file not found at: ", local_path)
      }

      file_size_mb <- round(file.size(local_path) / 1024^2, 1)
      message("Download completed. File size: ", file_size_mb, " MB")

    }, error = function(e) {
      stop("Failed to download from S3: ", e$message)
    })
  }

  return(local_path)
}

#' Create metadata for the database
#'
#' @param db_path Path to the DuckDB database
#' @param upload_time Time when database was uploaded (optional)
#' @return List with database metadata
create_database_metadata <- function(db_path, upload_time = Sys.time()) {

  # Basic file information
  file_info <- file.info(db_path)

  metadata <- list(
    file_name = basename(db_path),
    file_size_bytes = file_info$size,
    file_size_mb = round(file_info$size / 1024^2, 1),
    created_time = as.character(file_info$ctime),
    modified_time = as.character(file_info$mtime),
    upload_time = as.character(upload_time),
    md5_checksum = tools::md5sum(db_path)[[1]]
  )

  # Try to get database table information
  tryCatch({
    con <- DBI::dbConnect(duckdb::duckdb(), dbdir = db_path, read_only = TRUE)
    on.exit(DBI::dbDisconnect(con), add = TRUE)

    # Get table names and row counts
    tables <- DBI::dbListTables(con)
    table_info <- list()

    for (table in tables) {
      tryCatch({
        count_query <- paste0("SELECT COUNT(*) as count FROM ", table)
        count_result <- DBI::dbGetQuery(con, count_query)
        table_info[[table]] <- count_result$count[1]
      }, error = function(e) {
        table_info[[table]] <- "Error counting rows"
      })
    }

    metadata$tables <- table_info
    metadata$total_tables <- length(tables)

  }, error = function(e) {
    metadata$database_info_error <- e$message
  })

  # Try to get git commit info
  tryCatch({
    git_commit <- system("git rev-parse HEAD", intern = TRUE)
    git_branch <- system("git rev-parse --abbrev-ref HEAD", intern = TRUE)
    metadata$git_commit <- git_commit
    metadata$git_branch <- git_branch
  }, error = function(e) {
    metadata$git_info_error <- e$message
  })

  return(metadata)
}

#' Check if S3 database is newer than local version
#'
#' @param local_path Path to local database file
#' @param bucket S3 bucket name
#' @param metadata_key S3 key for metadata file
#' @return TRUE if S3 version is newer, FALSE otherwise
check_database_update <- function(local_path,
                                  bucket = "mbta-communities-targets-dhidalgo",
                                  metadata_key = "releases/mbta_spatial_metadata.json") {

  # If no local file, we need to download
  if (!file.exists(local_path)) {
    return(TRUE)
  }

  # Initialize S3 client
  s3 <- paws.storage::s3()

  tryCatch({
    # Get metadata from S3
    metadata_obj <- s3$get_object(Bucket = bucket, Key = metadata_key)
    metadata_json <- rawToChar(metadata_obj$Body)
    metadata <- jsonlite::fromJSON(metadata_json)

    # Compare with local file
    local_mtime <- file.mtime(local_path)
    s3_upload_time <- as.POSIXct(metadata$upload_time)

    # S3 version is newer if upload time is after local modification time
    is_newer <- s3_upload_time > local_mtime

    if (is_newer) {
      time_diff <- difftime(s3_upload_time, local_mtime, units = "hours")
      message("S3 database is ", round(time_diff, 1), " hours newer than local version")
    } else {
      message("Local database is up to date")
    }

    return(is_newer)

  }, error = function(e) {
    message("Could not check S3 metadata: ", e$message)
    message("Assuming update is needed")
    return(TRUE)
  })
}

#' Get S3 database information without downloading
#'
#' @param bucket S3 bucket name
#' @param key S3 key for database file
#' @param metadata_key S3 key for metadata file
#' @return List with S3 database information
get_s3_database_info <- function(bucket = "mbta-communities-targets-dhidalgo",
                                 key = "releases/mbta_spatial.duckdb",
                                 metadata_key = "releases/mbta_spatial_metadata.json") {

  s3 <- paws.storage::s3()

  info <- list()

  # Get database file info
  tryCatch({
    head_result <- s3$head_object(Bucket = bucket, Key = key)
    info$file_exists <- TRUE
    info$file_size_bytes <- head_result$ContentLength
    info$file_size_mb <- round(head_result$ContentLength / 1024^2, 1)
    info$last_modified <- head_result$LastModified
    info$etag <- head_result$ETag
  }, error = function(e) {
    info$file_exists <- FALSE
    info$error <- e$message
  })

  # Get metadata if available
  tryCatch({
    metadata_obj <- s3$get_object(Bucket = bucket, Key = metadata_key)
    metadata_json <- rawToChar(metadata_obj$Body)
    info$metadata <- jsonlite::fromJSON(metadata_json)
  }, error = function(e) {
    info$metadata_error <- e$message
  })

  return(info)
}