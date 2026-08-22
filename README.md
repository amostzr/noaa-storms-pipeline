# NOAA Storms Pipeline

A one-command pipeline that downloads a year of NOAA Storm Events data,
converts it to GeoParquet, and lands it ready for analysis in DuckDB,
GeoPandas, or QGIS.

## What it does

`pipeline.sh` takes a year (default: 2024), pulls the raw `details` file
from NOAA's public archive, decompresses it, and converts it to a single
GeoParquet file at `data/processed/storms_{YEAR}.parquet`.

The script resolves NOAA's filename automatically. Each year's file carries a
rebuild date in its name (`..._d2024_c20260728.csv.gz`) that changes whenever
NOAA reissues the data, so the script scrapes the current one rather than
hardcoding a value that goes stale.

Every stage is idempotent — rerunning skips any step whose output already
exists, so an interrupted run resumes instead of starting over.

Total runtime: about 10 seconds for a typical year on a fast connection;
budget a minute or two on a slower one. The 2024 file is 12 MB compressed,
70 MB as CSV, and 16 MB as GeoParquet.

## The data

- Source: NOAA Storm Events Database
- License: Public domain (US federal data)
- What's in it: every recorded storm event in the United States for the
  given year, including type, location, and damages
- 2024: 69,801 events across 51 columns

Two quirks worth knowing before you query it:

- About 40% of events (27,611 of 69,801 in 2024) have **no coordinates**.
  These are county-level reports — heat, drought, area-wide flooding — where
  NOAA leaves the lat/lon fields blank. They become rows with NULL geometry.
- `DAMAGE_PROPERTY` and `DAMAGE_CROPS` are **strings**, not numbers. NOAA
  writes values like `2.5K` and `10.00M`, so they need parsing before you can
  aggregate them.

## How to run it

Requires GDAL (for `ogr2ogr`) and standard Unix utilities.

    git clone https://github.com/{your-username}/noaa-storms-pipeline.git
    cd noaa-storms-pipeline
    chmod +x pipeline.sh
    ./pipeline.sh

To run for a specific year:

    ./pipeline.sh 2023

Verify the output:

    ogrinfo -so data/processed/storms_2024.parquet storms_2024

## What I learned

The silent failureץ set -euo pipefail turned a missing year into a completely blank exit — grep signals "no match" with exit code 1, pipefail propagated it, and set -e killed the script at the config line before any of your error handling ran. I fixed it by isolating the lookup with || true and validating explicitly. This is the strongest one: a specific interaction between three flags, diagnosed and fixed.

Stale filenames. The exercise hardcoded c20260421; NOAA had since reissued as c20260728, so it would 404. Scraping the current filename costs an ordering dependency — BASE_URL has to be defined before the lookup — but survives reissues.

The 40% NULL geometry. Not a pipeline bug, but the kind of thing you only find by checking the output instead of trusting exit code 0.

## Stack

- bash
- curl
- GDAL / ogr2ogr
- GeoParquet
