# MBTA Communities Data Pipeline

Data processing pipeline for MBTA Communities Act compliance analysis in Massachusetts. This pipeline ingests spatial data, processes property assessments, and generates optimized databases for web visualization.

## Overview

This pipeline processes 12GB+ of spatial data across 177 Massachusetts municipalities to support MBTA Communities Act compliance analysis. The output is a high-performance DuckDB spatial database with pre-computed geometries and indexed queries.

## Technology Stack

- **targets** - Reproducible data pipeline framework
- **DuckDB** with spatial extension - High-performance spatial database
- **sf** - Spatial data processing
- **terra** - Performance-critical spatial operations
- **AWS S3** - Cloud storage for pipeline artifacts
- **data.table** - Fast data operations

## Quick Start

### Prerequisites

```r
# Install required packages
install.packages(c(
  "targets", "tarchetypes", "crew", "mirai",
  "sf", "terra", "duckdb", "rmapshaper",
  "data.table", "tidycensus", "dplyr", "purrr",
  "tibble", "readr", "qs", "paws.storage"
))
```

### AWS Configuration

1. Set up AWS credentials in `~/.aws/credentials`
2. Copy `.Renviron.example` to `.Renviron` and configure:
   ```
   AWS_DEFAULT_REGION=us-east-1
   AWS_PROFILE=your-profile
   ```

### Running the Pipeline

```r
# Check what needs updating
targets::tar_outdated()

# Run the full pipeline
targets::tar_make()

# View pipeline structure
targets::tar_visnetwork()

# Load specific outputs
targets::tar_load(municipality_list)
```

## Pipeline Outputs

The pipeline generates:

- **DuckDB Database** (`data/processed/mbta_spatial.duckdb`)
  - Simplified municipal boundaries
  - Property parcels with spatial indices
  - Assessor data joined to parcels
  - MBTA district overlays

- **S3 Sync Artifacts**
  - Processed targets objects
  - Pipeline metadata
  - Cached intermediate results

## Data Sources

- **MassGIS**: Municipal boundaries, zoning districts, property parcels
- **Municipal Assessor Data**: Property valuations and characteristics
- **US Census**: Demographic data via tidycensus
- **MBTA**: Transit service areas and compliance zones

## Performance Features

- **Parallel Processing**: 10 concurrent workers via crew
- **Geometry Simplification**: ~95% reduction for web performance
- **Spatial Indexing**: R-tree indices for fast queries
- **Cloud Sync**: Automatic S3 backup of pipeline results

## Directory Structure

```
.
├── _targets.R              # Pipeline configuration
├── R/                      # Data processing functions
│   ├── database_functions.R
│   ├── spatial_validation_functions.R
│   └── duckdb_spatial_functions.R
├── data/
│   ├── raw/               # Source data (12GB, not in git)
│   └── processed/         # Pipeline outputs
├── docs/                  # Documentation
│   ├── aws_s3_sync.md
│   ├── duckdb_spatial.md
│   └── targets.md
└── _targets/              # Pipeline cache (not in git)
```

## Common Commands

```r
# Pipeline management
targets::tar_make()                    # Run pipeline
targets::tar_outdated()               # Check what needs updating
targets::tar_load(target_name)        # Load specific target

# AWS S3 sync
targets::tar_meta_download()          # Download metadata from S3
targets::tar_meta_upload()            # Upload metadata to S3

# Data inspection
con <- DBI::dbConnect(duckdb::duckdb(), "data/processed/mbta_spatial.duckdb")
DBI::dbListTables(con)
DBI::dbDisconnect(con)
```

## Output Database Schema

The generated DuckDB database contains these key tables:

- `municipal_boundaries` - Simplified town/city polygons
- `mbta_districts` - MBTA compliance zones
- `parcels_simplified` - Property parcels (web-optimized)
- `assessor_data` - Property assessments and characteristics

Each table includes spatial indices for fast geospatial queries.

## AWS S3 Integration

Pipeline artifacts are automatically synced to S3 bucket `mbta-communities-targets-dhidalgo`:

- **Metadata sync**: Enables seamless work between local and server environments
- **Incremental updates**: Only changed targets are re-computed
- **Cost optimization**: Large geodatabases remain local (12GB)

See `docs/aws_s3_sync.md` for detailed setup instructions.

## Contributing

1. Run the pipeline locally to ensure it works
2. Test with a subset of municipalities if needed
3. Update documentation for any new functions
4. Ensure S3 sync is working before committing

## Related Projects

- **MBTA Communities App**: Shiny web application consuming this pipeline's outputs
- **MassGIS Tools**: Companion utilities for Massachusetts spatial data

## License

This project is for public policy research and analysis supporting Massachusetts housing compliance.