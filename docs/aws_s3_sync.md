# AWS S3 Sync for targets Pipeline

This document describes the AWS S3 synchronization setup for the MBTA Communities targets pipeline, enabling seamless work between server and local environments.

## Overview

The pipeline is configured to automatically sync processed data and metadata to AWS S3 while keeping large raw geodatabases local for performance. This hybrid approach provides:

- **Automatic syncing** of processed targets between machines
- **Change detection** for all source files
- **Cost efficiency** by keeping large geodatabases (12GB) local
- **Simple workflow** with built-in targets commands

## Configuration

### S3 Bucket
- **Bucket name**: `mbta-communities-targets-dhidalgo`
- **Prefix**: `pipeline/`
- **Region**: Default (us-east-1)

### Pipeline Configuration (_targets.R)

The pipeline uses a hybrid storage approach:

```r
# Global S3 configuration
tar_option_set(
  repository = "aws",           # Most targets go to S3
  repository_meta = "aws",      # Metadata syncs to S3
  resources = tar_resources(
    aws = tar_resources_aws(
      bucket = "mbta-communities-targets-dhidalgo",
      prefix = "pipeline"
    )
  )
)

# Local-only geodatabase targets (large directories)
tar_files(
  name = municipal_boundaries_gdb,
  command = "data/organized/municipal_boundaries/townssurvey_gdb/townssurvey.gdb",
  repository = "local"  # Keeps large geodatabases local
)
```

### Storage Strategy

| Target Type | Storage Location | Reason |
|-------------|------------------|---------|
| Raw geodatabases | Local only | Large directories (12GB), expensive to sync |
| Processed spatial data | S3 | Smaller, valuable to share between machines |
| Shapefiles | S3 | Individual files, good for change detection |
| CSV files | S3 | Small, frequently updated |
| Metadata | S3 | Essential for pipeline state |

## Workflow

### Server Workflow
```bash
# Run pipeline - automatically uploads to S3
Rscript -e "targets::tar_make()"
```

### Local Machine Workflow
```bash
# First time setup or when switching machines
Rscript -e "targets::tar_meta_download()"

# Run pipeline - downloads from S3 as needed
Rscript -e "targets::tar_make()"
```

### Key Commands

| Command | Purpose |
|---------|---------|
| `tar_make()` | Run pipeline with automatic S3 sync |
| `tar_meta_download()` | Download latest metadata from S3 |
| `tar_meta_upload()` | Manually upload metadata to S3 |
| `tar_progress()` | Check pipeline status |
| `tar_outdated()` | See which targets need updates |

## Setup on New Machine

1. **Install required packages**:
   ```r
   install.packages(c("targets", "paws.storage"))
   ```

2. **Configure AWS credentials** (one-time setup):
   - Ensure `~/.aws/credentials` and `~/.aws/config` are configured
   - Test with: `Rscript -e "paws.storage::s3()$list_buckets()"`

3. **Clone repository and sync**:
   ```bash
   git clone <repository>
   cd mbta_communities_shiny_app
   Rscript -e "targets::tar_meta_download()"
   ```

4. **Copy large geodatabase files** (12GB):
   - Copy `data/raw/assessors_database/` from another machine
   - Copy `data/organized/municipal_boundaries/` from another machine

5. **Run pipeline**:
   ```bash
   Rscript -e "targets::tar_make()"
   ```

## Troubleshooting

### Common Issues

**Process lock error**:
```r
targets::tar_unblock_process(store = "_targets")
```

**S3 connection issues**:
```r
# Test S3 access
paws.storage::s3()$list_buckets()

# Check bucket exists
paws.storage::s3()$head_bucket(Bucket = "mbta-communities-targets-dhidalgo")
```

**Metadata out of sync**:
```bash
# Force download latest metadata
Rscript -e "targets::tar_meta_download()"
```

**Large file upload timeout**:
- Large targets may timeout during upload
- S3 sync happens automatically in background
- Check AWS console to verify uploads completed

### Performance Notes

- **First run**: Uploads ~1GB of processed data to S3
- **Subsequent runs**: Only uploads changed targets
- **Cross-machine**: Downloads only needed data
- **Geodatabases**: Stay local, no transfer needed

## Cost Considerations

- **Storage**: ~1GB in S3 for processed data
- **Transfer**: Only changed targets transfer
- **Requests**: Minimal API calls with targets optimization

Estimated monthly cost: <$1 for typical usage patterns.

## Security

- Uses standard AWS credentials (`~/.aws/`)
- Bucket is private by default
- No sensitive data in target names or metadata
- All data encrypted at rest in S3

## Monitoring

Check sync status:
```bash
# See what's in S3
aws s3 ls s3://mbta-communities-targets-dhidalgo/pipeline/ --recursive

# Check local pipeline status
Rscript -e "targets::tar_progress()"
```