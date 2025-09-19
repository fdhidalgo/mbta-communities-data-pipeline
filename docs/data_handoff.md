# Data Handoff: Pipeline to Shiny Application

This document describes how the processed DuckDB database is handed off from the data pipeline to the Shiny application using S3 storage.

## Overview

The MBTA Communities data pipeline generates a 2.7GB DuckDB spatial database that needs to be consumed by a separate Shiny application repository. We use direct S3 upload/download with the `paws.storage` package for efficient transfer of this large database file.

## S3 Storage Structure

### Bucket and Paths
- **Bucket**: `mbta-communities-targets-dhidalgo`
- **Database**: `s3://mbta-communities-targets-dhidalgo/releases/mbta_spatial.duckdb`
- **Metadata**: `s3://mbta-communities-targets-dhidalgo/releases/mbta_spatial_metadata.json`

### File Organization
```
s3://mbta-communities-targets-dhidalgo/
├── pipeline/                    # targets pipeline cache and results
└── releases/                    # Published databases for app consumption
    ├── mbta_spatial.duckdb      # Latest database file (~2.7GB)
    └── mbta_spatial_metadata.json  # Database metadata and info
```

## Pipeline Side: Publishing Data

### Automatic Publishing
The pipeline includes a `publish_database_to_s3` target that automatically uploads the database when it changes:

```r
# In _targets.R
tar_target(
  name = publish_database_to_s3,
  command = {
    s3_result <- upload_database_to_s3(
      db_path = mbta_duckdb,
      bucket = "mbta-communities-targets-dhidalgo",
      key = "releases/mbta_spatial.duckdb",
      create_metadata = TRUE
    )
    return(s3_result)
  },
  # Only runs when mbta_duckdb changes (efficient)
)
```

### Manual Publishing
You can also manually publish the database:

```r
# Load the function
source("R/s3_data_handoff.R")

# Upload database to S3
result <- upload_database_to_s3(
  db_path = "data/processed/mbta_spatial.duckdb",
  create_metadata = TRUE
)

print(result$path)  # S3 location
```

### Pipeline Commands
```bash
# Run full pipeline including S3 upload
Rscript -e "targets::tar_make()"

# Upload database only (if already generated)
Rscript -e "targets::tar_make(publish_database_to_s3)"

# Check what would be uploaded
Rscript -e "targets::tar_outdated()"
```

## Application Side: Consuming Data

### Basic Download
```r
# Load the S3 handoff functions
source("R/s3_data_handoff.R")  # Copy this file to your app repo

# Download latest database
local_path <- download_database_from_s3(
  local_path = "data/processed/mbta_spatial.duckdb",
  check_cache = TRUE,
  cache_hours = 24
)

# Connect to the database
con <- DBI::dbConnect(duckdb::duckdb(), dbdir = local_path, read_only = TRUE)
```

### Smart Sync Function
For app startup, use the smart sync function that checks for updates:

```r
sync_database_from_pipeline <- function(local_dir = "data/processed",
                                       force_download = FALSE) {
  local_path <- file.path(local_dir, "mbta_spatial.duckdb")

  # Check if update needed
  if (force_download || check_database_update(local_path)) {
    message("Downloading latest database from S3...")
    download_database_from_s3(local_path)
  } else {
    message("Local database is up to date")
  }

  return(local_path)
}

# Use in global.R or app initialization
db_path <- sync_database_from_pipeline()
```

### Metadata Inspection
```r
# Get S3 database info without downloading
info <- get_s3_database_info()
print(info$file_size_mb)  # File size
print(info$metadata$tables)  # Table row counts
print(info$metadata$upload_time)  # When it was generated
```

## Configuration

### AWS Credentials
Both pipeline and app need AWS credentials configured:

```bash
# ~/.aws/credentials
[default]
aws_access_key_id = YOUR_ACCESS_KEY
aws_secret_access_key = YOUR_SECRET_KEY

# ~/.aws/config
[default]
region = us-east-1
```

### Required R Packages
```r
# Required for S3 operations
install.packages(c("paws.storage", "jsonlite", "DBI", "duckdb"))
```

## Workflow Examples

### Development Workflow
1. **Pipeline side**: Run `tar_make()` to generate and upload database
2. **App side**: Run `sync_database_from_pipeline()` to get latest version
3. **App development**: Use local cached database for fast iteration

### Production Deployment
1. **Pipeline**: Scheduled runs upload new database versions
2. **App startup**: Check for updates and download if needed
3. **App runtime**: Use local cached database for performance

### Manual Updates
```bash
# Force download latest version
Rscript -e "
source('R/s3_data_handoff.R')
download_database_from_s3(
  'data/processed/mbta_spatial.duckdb',
  force_download = TRUE
)"
```

## Performance Considerations

### File Size and Transfer
- **Database size**: ~2.7GB
- **Upload method**: Automatic multipart upload for files >100MB
- **Upload time**: ~3-6 minutes (depends on connection, uploads in 100MB chunks)
- **Download time**: ~1-3 minutes (depends on connection)
- **Storage cost**: ~$0.06/month for one database copy

### Multipart Upload Details
For files larger than 100MB (like our 2.7GB database), the system automatically uses S3 multipart upload:
- **Chunk size**: 100MB per part
- **Progress tracking**: Real-time upload progress
- **Error recovery**: Failed parts can be retried without restarting entire upload
- **Efficiency**: Only uploads when database actually changes (not every pipeline run)

### Caching Strategy
- Local files are cached for 24 hours by default
- Use `cache_hours` parameter to adjust caching duration
- Set `force_download = TRUE` to bypass cache
- Check `file.mtime()` of local database to see age

### Network Optimization
- Downloads only occur when needed (metadata comparison)
- Large file transfers use S3's optimized protocols
- Resume downloads are handled automatically by paws

## Troubleshooting

### Common Issues

**Upload/Download Failures**:
```r
# Check AWS credentials
paws.storage::s3()$list_buckets()

# Verify bucket access
get_s3_database_info()
```

**Database File Corruption**:
```r
# Verify with MD5 checksum
info <- get_s3_database_info()
local_md5 <- tools::md5sum("data/processed/mbta_spatial.duckdb")
s3_md5 <- info$metadata$md5_checksum
identical(local_md5[[1]], s3_md5)
```

**Permission Errors**:
- Ensure AWS credentials have S3 read/write access to the bucket
- Check bucket policy allows your IAM user/role

**Slow Transfers**:
- Large file transfers take time (2.7GB)
- Use caching to avoid repeated downloads
- Consider using AWS CLI for very large files if needed

### Debug Commands
```r
# Check if S3 database exists
get_s3_database_info()

# Force re-upload from pipeline
upload_database_to_s3("data/processed/mbta_spatial.duckdb", create_metadata = TRUE)

# Check local vs S3 versions
check_database_update("data/processed/mbta_spatial.duckdb")
```

## Future Enhancements

### Versioning (Optional)
Currently using "latest" strategy. Could add:
- Date-based versions: `mbta_spatial_2025-09-19.duckdb`
- Rollback capability to previous versions
- Multiple environment support (dev/staging/prod)

### Compression (Optional)
For even better transfer performance:
- Pre-compress with gzip before S3 upload
- Decompress after download
- Trade CPU time for network time

### Monitoring (Optional)
- CloudWatch metrics for upload/download times
- Alerts for failed transfers
- Usage tracking for cost optimization

## Security

- All data transfers use HTTPS/TLS encryption
- S3 bucket has private access (not public)
- AWS credentials follow principle of least privilege
- No sensitive data exposed in file names or metadata
- Database files are encrypted at rest in S3