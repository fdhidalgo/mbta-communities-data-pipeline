# Repository Split Plan: MBTA Communities Project

## Overview
Refactor the current monorepo structure to separate data processing (targets pipeline) from the Shiny application for better maintainability and modularity.

## Current State
- Single repository: `mbta_communities_shiny_app` contains both data pipeline and Shiny app
- 12GB data processing with targets pipeline
- DuckDB spatial database generation
- AWS S3 sync for targets metadata

## Proposed Architecture
Split into two focused repositories:
1. **mbta-communities-data-pipeline**: Data processing and database generation
2. **mbta-communities-app**: Golem-based Shiny application (future phase)

## Implementation Plan

### Phase 1: Create Data Pipeline Repository (IMMEDIATE FOCUS)
**New repo:** `mbta-communities-data-pipeline`

**Files to migrate:**
- `_targets.R` and `_targets/` directory
- `R/` functions (only data processing: `database_functions.R`, `spatial_functions.R`)
- `data/` structure with .gitkeep files
- AWS S3 configuration from `.Renviron`
- `docs/` relevant documentation (aws_s3_sync.md, duckdb_spatial.md, targets.md)

**New additions:**
- Focused README for data pipeline usage
- Documentation for pipeline outputs
- Consider `pins` package for versioned data sharing (for future app integration)

**Notes:**
- No GitHub Actions needed initially (infrequent updates)
- Manual pipeline runs via `targets::tar_make()`
- Existing S3 bucket continues working as-is

### Phase 2: Create Golem Shiny App (FUTURE)
- Initialize new repo with Golem structure
- Port Shiny components to modules
- Implement S3 data fetching on app startup
- Use `pins` or versioned S3 keys for data sync

### Phase 3: Data Handoff Strategy (FUTURE)
- Versioned DuckDB files in S3
- App downloads/caches latest version
- Metadata tracking for version management

### Phase 4: Clean Up (FUTURE)
- Archive current monorepo
- Update documentation and references

## Acceptance Criteria - Phase 1 Only
- [ ] New `mbta-communities-data-pipeline` repo created
- [ ] Targets pipeline runs successfully in new repo
- [ ] S3 sync continues working
- [ ] Clear README with usage instructions
- [ ] Original repo remains functional until Phase 2

## Benefits
- Cleaner, focused codebases
- Independent versioning and deployment
- Easier testing and maintenance
- Better separation of concerns
- Potential for multiple data consumers

## Next Steps
1. Create new GitHub repository: `mbta-communities-data-pipeline`
2. Initialize with git and basic structure
3. Copy relevant files from current repo
4. Test pipeline execution
5. Document usage and outputs