# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with the MBTA Communities Data Pipeline repository.

## Project Overview

This is a data processing pipeline for MBTA Communities Act compliance analysis in Massachusetts. The pipeline ingests spatial data from MassGIS, processes property assessments, and generates optimized DuckDB databases for web visualization.

## Technology Stack

- **targets** - Reproducible data preprocessing pipeline
- **DuckDB** with spatial extension - High-performance spatial queries
- **sf** - Vector spatial processing
- **terra** - Performance-critical spatial operations
- **data.table** - Fast data operations
- **AWS S3** - Cloud storage for pipeline artifacts

## Common Commands

### Data Pipeline
```bash
# Run the targets pipeline to process data (syncs to AWS S3 automatically)
Rscript -e "targets::tar_make()"

# Check which targets are outdated
Rscript -e "targets::tar_outdated()"

# Visualize the pipeline
Rscript -e "targets::tar_visnetwork()"

# Load specific processed data
Rscript -e "targets::tar_load(municipality_list)"
```

### AWS S3 Sync Workflow
```bash
# Download latest metadata from S3
Rscript -e "targets::tar_meta_download()"

# Upload metadata to S3 after pipeline run
Rscript -e "targets::tar_meta_upload()"

# Sync metadata bidirectionally
Rscript -e "targets::tar_meta_sync()"
```

### Data Handoff to Shiny Application
```bash
# Publish database to S3 for app consumption (automatic when database changes)
Rscript -e "targets::tar_make(publish_database_to_s3)"

# Manually upload database to S3
Rscript -e "source('R/s3_data_handoff.R'); upload_database_to_s3('data/processed/mbta_spatial.duckdb')"

# Check S3 database status
Rscript -e "source('R/s3_data_handoff.R'); get_s3_database_info()"
```

### Development
```bash
# Install required packages
Rscript -e "install.packages(c('targets', 'tarchetypes', 'crew', 'mirai', 'duckdb', 'sf', 'terra', 'rmapshaper', 'data.table', 'tidycensus', 'dplyr', 'purrr', 'tibble', 'readr', 'qs', 'paws.storage'))"

# Check package versions
Rscript -e "sessionInfo()"
```

## Architecture

### Data Pipeline (_targets.R)
- Ingests raw spatial data from MassGIS
- Simplifies geometries for web performance
- Creates DuckDB spatial database with indices
- Processes data for each municipality in parallel
- Outputs cached results to AWS S3

### Key Functions by File
- **R/database_functions.R**: DuckDB setup and spatial database creation (legacy/fallback)
- **R/duckdb_spatial_functions.R**: Optimized DuckDB spatial loading with ST_Read() and performance enhancements
- **R/spatial_validation_functions.R**: Geometry validation and QA
- **R/targets_helpers.R**: Pipeline orchestration functions
- **R/geometry_utils.R**: Spatial processing utilities
- **R/s3_data_handoff.R**: S3 upload/download functions for data handoff to Shiny applications

### Data Flow
1. Raw shapefiles → spatial processing → simplified geometries
2. Municipal data → parallel processing → DuckDB database
3. Pipeline outputs → S3 sync → cloud storage
4. DuckDB database → S3 multipart upload → Shiny application download

### Performance Considerations
- Pre-process all expensive spatial operations in pipeline
- Use DuckDB spatial indices for fast queries
- Simplify geometries to ~5% vertices for web display
- Parallel processing with 10 workers via crew

## Project Directory Structure

```
.
├── _targets/               # targets pipeline cache (not in git)
├── _targets.R              # Pipeline configuration
├── data/                   # Data storage
│   ├── processed/          # Pipeline outputs
│   │   └── .gitkeep
│   └── raw/                # Original data files (not in git)
│       └── .gitkeep
├── docs/                   # Documentation
│   ├── aws_s3_sync.md      # AWS S3 sync setup guide
│   ├── duckdb_spatial.md   # DuckDB spatial extension guide
│   ├── data_handoff.md     # S3 data handoff to Shiny application
│   └── targets.md          # targets pipeline guide
├── examples/               # Usage examples
│   └── app_data_sync.R     # Shiny app integration example
├── R/                      # R functions and utilities
├── .gitignore              # Git ignore patterns
├── .Renviron               # AWS configuration (not in git)
├── CLAUDE.md               # AI assistant guidance
└── README.md               # Project overview
```

## Key Implementation Details

### targets Pipeline Best Practices
- Define pipeline in `_targets.R` ending with a list of `tar_target()` calls
- Use `tar_option_set(packages = c(...))` to specify required packages
- Implement dynamic branching for processing 177 municipalities in parallel
- Run `tar_make()` to execute pipeline, `tar_outdated()` to check what needs updating
- Use `tar_visnetwork()` to visualize pipeline dependencies
- Store custom functions in `R/` for clean organization

### DuckDB Spatial Setup
```r
# Initialize optimized spatial extension with performance settings
con <- init_optimized_duckdb_connection(
  db_path = "data/processed/mbta_spatial.duckdb",
  memory_limit = "8GB",
  threads = 10
)

# Direct spatial import for optimal performance
load_spatial_direct(con, "parcels.shp", "parcels",
                   indices = list("geometry" = "RTREE"))

# Alternative: Use optimized bulk loading
load_parcels_optimized(con, parcels_sf, use_direct_import = FALSE)
```

### AWS S3 Integration
- Pipeline configured with `repository = "aws"` in `_targets.R`
- Automatic sync of targets metadata and results
- Bucket: `mbta-communities-targets-dhidalgo`
- Large geodatabases (12GB) remain local for cost efficiency

### S3 Data Handoff Strategy
- **DuckDB Database Publishing**: Automatic S3 multipart upload for 2.7GB database
- **Multipart Upload**: Files >100MB uploaded in 100MB chunks for reliability
- **Smart Triggering**: Only uploads when database content changes (not every pipeline run)
- **Metadata Tracking**: JSON metadata with checksums, table counts, and timestamps
- **App Integration**: Shiny applications download with caching and version checking
- **Storage Location**: `s3://mbta-communities-targets-dhidalgo/releases/`

### Performance Optimization
- **DuckDB Spatial**: Use `R/duckdb_spatial_functions.R` for 5-10x faster database creation
- **Memory**: 8GB memory limit for large spatial datasets (up from 4GB)
- **Threading**: 10 threads for parallel spatial processing (up from 4)
- **Bulk Loading**: ST_Read() direct import + temporary GeoPackage strategy
- **Geometry Processing**: Streamlined validation and 2D conversion
- **Indices**: Automatic RTREE spatial indices for all geometry columns
- Simplify geometries with `rmapshaper::ms_simplify()` in pipeline
- Parallel processing with `crew_controller_local(workers = 10)`
- Pre-process all expensive operations, not in downstream apps

## Data Outputs

### Primary Output
- **DuckDB Database**: `data/processed/mbta_spatial.duckdb` (~2.7GB, ~2 minutes to create)
  - Municipal boundaries (167 records, simplified)
  - Property parcels (1.28M records with RTREE spatial indices)
  - Assessor data (1.27M records joined to geometries)
  - MBTA district overlays (11.9K records)
  - Optimized for fast spatial queries and web visualization

### Secondary Outputs
- Individual municipality datasets
- Simplified geometries for web display
- Metadata files for data consumers

## AWS S3 Sync Configuration

This pipeline uses AWS S3 for synchronizing targets metadata between environments:

### Configuration
- **Bucket**: `mbta-communities-targets-dhidalgo`
- **Strategy**: Metadata and processed results sync to S3, large geodatabases stay local
- **Automatic sync**: Enabled with `repository = "aws"` in targets config

### Setup Requirements
1. **AWS credentials**: Configured in `~/.aws/` directory
2. **Required packages**: `paws.storage` for S3 integration
3. **Large geodatabases**: Must be copied manually between machines

See **docs/aws_s3_sync.md** for detailed setup instructions and troubleshooting.

## Deployment Strategy

### Pipeline Execution
- Run `tar_make()` to execute full pipeline
- Results automatically uploaded to S3
- Large database files remain local
- Metadata enables cross-environment synchronization

### Data Consumers
- Shiny applications can download processed DuckDB files
- Use S3 for distributing final datasets
- Version outputs by date for rollback capability

## Best Practices

### Pipeline Development
- Test with subset of municipalities first
- Use `tar_outdated()` before running full pipeline
- Monitor memory usage with large spatial datasets
- Implement validation checks for each major step

### Avoiding Over-Engineering
- **Fix data issues upstream**: Address data quality problems at the source rather than building elaborate error handling
- **Minimize defensive programming**: Once data pipeline is proven stable, remove unnecessary try-catch blocks and redundant validations
- **Trust proven processes**: Avoid complex fallback mechanisms for operations that consistently work
- **Simple error handling**: Use basic error detection for genuine edge cases, not anticipated normal operations
- **Data-first approach**: Prefer cleaning/fixing input data over building complex code to handle messy inputs
- **Fail fast principle**: Let the pipeline fail quickly on real data issues rather than masking problems with complex workarounds

### Data Quality
- **Spatial Integrity**: 99.99% valid geometries after processing
- **Performance**: Spatial joins complete in 2-3 seconds for complex queries
- Validate geometries after simplification
- Check coordinate reference systems consistency
- Verify spatial indices are created properly
- Test database queries for performance

### Documentation
- Document any new data sources in README
- Update pipeline visualization after major changes
- Keep AWS configuration instructions current
- Record pipeline execution times for monitoring