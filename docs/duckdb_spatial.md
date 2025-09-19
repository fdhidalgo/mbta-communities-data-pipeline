<img src="https://r2cdn.perplexity.ai/pplx-full-logo-primary-dark%402x.png" class="logo" width="120"/>

# DuckDB Spatial: A Comprehensive Guide for Spatial Data Processing

DuckDB is a fast, in-process SQL database system designed for analytical workloads that includes powerful spatial capabilities through its spatial extension[^1][^2]. The spatial extension provides support for geospatial data processing directly within DuckDB, allowing users to perform complex spatial queries and transformations without the overhead of managing a separate database server[^3][^2].

## Installation and Setup

### Installing the Spatial Extension

To enable spatial functionality in DuckDB, you must install and load the spatial extension[^1][^4]:

```sql
INSTALL spatial;
LOAD spatial;
```

This extension is officially supported and provides no runtime dependencies as it statically bundles GDAL, GEOS, and PROJ libraries[^2][^5]. The extension is available as pre-built binaries for 10 platforms[^5].

## Core Spatial Data Types

### The GEOMETRY Type

The core of DuckDB's spatial functionality is the `GEOMETRY` type, which follows the Simple Features geometry model standard used by many databases and GIS software[^1][^4]. This type stores various geometry subtypes including[^1][^4]:

- `POINT` - Single coordinate points
- `LINESTRING` - Connected line segments
- `POLYGON` - Closed shapes with boundaries
- `MULTIPOINT` - Collections of points
- `MULTILINESTRING` - Collections of linestrings
- `MULTIPOLYGON` - Collections of polygons
- `GEOMETRYCOLLECTION` - Mixed geometry collections


### Native Geometry Types

DuckDB also provides experimental non-standard geometry types that offer better performance for specific use cases[^1][^6]:

- `POINT_2D` - Based on DuckDB's STRUCT type
- `LINESTRING_2D` - Columnar storage for line data
- `POLYGON_2D` - Optimized polygon representation
- `BOX_2D` - Bounding box type

These native types are stored in a columnar fashion with coordinate dimensions in separate vectors, enabling better compression and faster operations[^6]. All native types can be implicitly cast to `GEOMETRY` with a small conversion cost[^1][^4].

## Creating Spatial Data

### From Well-Known Text (WKT)

The most common way to create geometry objects is using Well-Known Text format with the `ST_GeomFromText` function[^7][^8]:

```sql
-- Create a point
SELECT ST_GeomFromText('POINT(103.8505 1.3038)');

-- Create a polygon
SELECT ST_GeomFromText('POLYGON((0 0, 0 1, 1 1, 1 0, 0 0))');

-- Create a linestring
SELECT ST_GeomFromText('LINESTRING(10.01 20.01, 10.01 30.01, 10.01 40.01)');
```


### From Coordinates

You can create point geometries directly from coordinate values[^9][^10]:

```sql
-- Create a 2D point
SELECT ST_Point(longitude, latitude);

-- Create a 3D point
SELECT ST_Point3D(x, y, z);

-- Create a 4D point
SELECT ST_Point4D(x, y, z, m);
```


### From Other Formats

DuckDB supports conversion from various spatial formats[^9]:

```sql
-- From GeoJSON
SELECT ST_GeomFromGeoJSON('{"type":"Point","coordinates":[1.0,2.0]}');

-- From WKB (Well-Known Binary)
SELECT ST_GeomFromWKB(wkb_blob);

-- From HEX-encoded WKB
SELECT ST_GeomFromHEXWKB(hex_string);
```


## Reading and Writing Spatial Data

### Reading Spatial Files

DuckDB can read various geospatial file formats using the `ST_Read` function, which is based on GDAL[^3][^11]:

```sql
-- Read from a Shapefile
CREATE TABLE zones AS 
SELECT zone, LocationId, borough, geom
FROM ST_Read('path/to/shapefile.shp');

-- Read from GeoJSON
CREATE TABLE features AS
SELECT * FROM ST_Read('data.geojson');
```

The `ST_Read` function produces a table with a `wkb_geometry` column containing WKB-encoded geometry data, which should be converted to the `GEOMETRY` type using `ST_GeomFromWKB`[^11].

### Writing Spatial Data

Export spatial data using the GDAL-based `COPY` function[^3][^12]:

```sql
-- Export to GeoJSON
COPY spatial_table TO 'output.geojson' 
WITH (FORMAT GDAL, DRIVER 'GeoJSON');

-- Export to Shapefile
COPY spatial_table TO 'output.shp' 
WITH (FORMAT GDAL, DRIVER 'ESRI Shapefile');
```


## Essential Spatial Functions

### Geometric Properties

DuckDB provides comprehensive functions for analyzing geometric properties[^9]:

```sql
-- Calculate area
SELECT ST_Area(geometry_column);

-- Calculate length/perimeter
SELECT ST_Length(geometry_column);
SELECT ST_Perimeter(geometry_column);

-- Get centroid
SELECT ST_Centroid(geometry_column);

-- Get bounding box
SELECT ST_Envelope(geometry_column);
SELECT ST_Extent(geometry_column);
```


### Spatial Relationships

Test spatial relationships between geometries[^9][^13]:

```sql
-- Check if geometries intersect
SELECT ST_Intersects(geom1, geom2);

-- Check containment
SELECT ST_Contains(geom1, geom2);
SELECT ST_Within(geom1, geom2);

-- Check proximity
SELECT ST_DWithin(geom1, geom2, distance);

-- Calculate distance
SELECT ST_Distance(geom1, geom2);
```


### Coordinate Transformations

Transform geometries between coordinate reference systems using `ST_Transform`[^2][^11]:

```sql
-- Transform from WGS84 to NAD83
SELECT ST_Transform(
    geometry_column, 
    'EPSG:4326',    -- Source CRS
    'ESRI:102718'   -- Target CRS
);
```


## Working with Real-World Data

### Spatial Joins

Perform spatial joins to find relationships between datasets[^3][^13]:

```sql
-- Find points within polygons
SELECT p.*, z.zone_name
FROM points p
JOIN zones z ON ST_Within(p.geom, z.geom);

-- Find features within a distance
SELECT a.*, b.*
FROM table_a a
JOIN table_b b ON ST_DWithin(a.geom, b.geom, 1000);
```


### Filtering with Spatial Predicates

Combine spatial and non-spatial filters for efficient querying[^3][^14]:

```sql
-- Two-step spatial filtering for performance
SELECT *
FROM points
WHERE longitude BETWEEN 7.0 AND 7.5  -- Bounding box filter first
  AND ST_DWithin(geom, ST_Point(7.25, 45.5), 2000);  -- Then precise spatial filter
```


### Aggregating Spatial Data

Use spatial aggregate functions to combine geometries[^9]:

```sql
-- Union all geometries
SELECT ST_Union_Agg(geometry_column) FROM spatial_table;

-- Calculate extent of all geometries
SELECT ST_Extent_Agg(geometry_column) FROM spatial_table;

-- Collect geometries into a collection
SELECT ST_Collect(list(geometry_column)) FROM spatial_table;
```


## Performance Optimization

### Spatial Indexing

DuckDB automatically creates zonemaps (min-max indexes) for spatial data that can significantly improve query performance[^15]. The effectiveness depends on data ordering - spatially clustered data performs much better than randomly distributed data[^15].

### Memory and Processing

DuckDB's vectorized processing engine optimizes spatial operations by processing data in batches rather than row-by-row[^5]. The columnar storage of native geometry types (`POINT_2D`, `LINESTRING_2D`, etc.) provides additional performance benefits for homogeneous geometry collections[^6].

### Query Optimization Tips

1. **Use bounding box filters first**: Apply simple coordinate range filters before expensive spatial operations[^3][^14]
2. **Order your data spatially**: Pre-sort data by spatial coordinates when possible[^15]
3. **Choose appropriate geometry types**: Use native types for homogeneous collections when performance is critical[^6]
4. **Leverage DuckDB's query optimizer**: Complex spatial queries benefit from DuckDB's automatic optimization[^5]

## Integration with Programming Languages

### Python Integration

DuckDB spatial works seamlessly with Python data science workflows[^16][^5]:

```python
import duckdb

# Execute spatial queries
conn = duckdb.connect()
conn.execute("INSTALL spatial; LOAD spatial;")

# Convert to various formats
result = conn.sql("SELECT * FROM spatial_table")
pandas_df = result.df()        # To Pandas
polars_df = result.pl()        # To Polars
numpy_dict = result.fetchnumpy()  # To NumPy
```


### R Integration

The `duckspatial` package provides R integration with the `sf` ecosystem[^17][^16]:

```r
library(duckdb)
library(duckspatial)

# Setup connection
conn <- dbConnect(duckdb())
ddbs_install(conn)
ddbs_load(conn)

# Convert to sf objects
sf_object <- to_sf(duckdb_table)
```


## Common Use Cases and Examples

### Taxi Trip Analysis

A typical spatial analysis workflow involves calculating distances and transforming coordinate systems[^2][^11]:

```sql
-- Compare trip distance to aerial distance
CREATE TABLE analyzed_trips AS 
SELECT 
    ST_Point(pickup_latitude, pickup_longitude) as pickup_point,
    ST_Point(dropoff_latitude, dropoff_longitude) as dropoff_point,
    trip_distance,
    ST_Distance(
        ST_Transform(pickup_point, 'EPSG:4326', 'ESRI:102718'),
        ST_Transform(dropoff_point, 'EPSG:4326', 'ESRI:102718')
    ) / 5280 as aerial_distance_miles
FROM taxi_trips;
```


### Point-in-Polygon Analysis

Find which administrative zones contain specific locations[^3][^14]:

```sql
-- Assign points to zones
SELECT 
    p.id,
    p.name,
    z.zone_name,
    z.borough
FROM points_of_interest p
LEFT JOIN administrative_zones z 
    ON ST_Contains(z.geom, p.geom);
```


## Best Practices for LLM Agents

When working with DuckDB spatial data programmatically:

1. **Always install and load the extension first**: Start every spatial workflow with `INSTALL spatial; LOAD spatial;`[^1][^4]
2. **Handle coordinate reference systems carefully**: Be explicit about source and target CRS in transformations[^2][^11]
3. **Use appropriate data types**: Choose between `GEOMETRY` for flexibility or native types for performance[^1][^6]
4. **Validate input data**: Use functions like `ST_IsValid()` to check geometry validity[^9]
5. **Consider memory usage**: DuckDB can handle large datasets but be mindful of memory limits for very large spatial operations[^18]
6. **Combine with DuckDB's other extensions**: Leverage JSON, HTTP, and other extensions for comprehensive data pipelines[^2][^5]

This comprehensive guide provides the foundation for effectively using DuckDB's spatial capabilities in analytical workflows, whether for interactive analysis or automated processing by AI agents.

<div style="text-align: center">⁂</div>

[^1]: https://duckdb.org/docs/stable/core_extensions/spatial/overview.html

[^2]: https://duckdb.org/2023/04/28/spatial.html

[^3]: https://motherduck.com/blog/geospatial-for-beginner-duckdb-spatial-motherduck/

[^4]: https://duckdb.org/docs/1.0/extensions/spatial

[^5]: https://blobs.duckdb.org/papers/duckdb-spatial-geopython-2024.pdf

[^6]: https://github.com/duckdb/duckdb_spatial/blob/main/docs/internals.md

[^7]: https://ai.gopubby.com/geospatial-data-analysis-using-duckdb-b4356a9aec38

[^8]: https://help.hcltechsw.com/onedb/current/spat/ids_spat_164.html

[^9]: https://duckdb.org/docs/stable/core_extensions/spatial/functions.html

[^10]: https://search.r-project.org/CRAN/refmans/duckdbfs/html/to_sf.html

[^11]: https://github.com/duckdb/duckdb_spatial/blob/main/docs/example.md

[^12]: https://gdal.org/en/latest/drivers/vector/geojson.html

[^13]: https://rdrr.io/cran/duckdbfs/man/spatial_join.html

[^14]: https://dev.to/savo/spatial-data-analysis-with-duckdb-40j9

[^15]: https://duckdb.org/docs/stable/guides/performance/indexing.html

[^16]: https://github.com/duckdb/duckdb-r/issues/117

[^17]: https://cidree.github.io/duckspatial/

[^18]: https://duckdb.org/docs/stable/operations_manual/limits.html

[^19]: https://github.com/duckdb/duckdb-spatial

[^20]: https://www.itc.nl/about-itc/centres-of-expertise/big-geodata/talks/event/duckdb-spatial/

[^21]: https://duckdb.org/docs/stable/sql/functions/list.html

[^22]: https://gis.stackexchange.com/questions/479451/convert-wkb-geometry-to-wkt

[^23]: https://duckdb.org/duckdb-docs.pdf

[^24]: https://developmentseed.org/lonboard/latest/ecosystem/duckdb/

[^25]: https://github.com/duckdb/duckdb_spatial/issues/211

[^26]: https://postgis.net/docs/ST_Transform.html

[^27]: https://github.com/duckdb/duckdb_spatial/discussions/303

[^28]: https://github.com/duckdb/duckdb_spatial/issues/370

