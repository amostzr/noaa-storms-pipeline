#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# pipeline.sh
#
# Process NOAA storm events data for a given year from the NOAA HTTPS server,
# decompresses it, and converts it to a single GeoParquet with point geometry.
#
# Usage:    ./pipeline.sh 2024
#           ./pipeline.sh          # defaults to 2024
#           ./pipeline.sh 2023
#
# Inputs:   None — downloads from NOAA public HTTPS.
# Outputs:  data/processed/storms_{YEAR}.parquet
#
# Prerequisites:
#   - GDAL (ogr2ogr --version)
#   - curl, gunzip
# ---------------------------------------------------------------------------

set -euo pipefail
# -e          exit on first failing command
# -u          kills the script on an unset/typo'd variable,not expanding to empty string
# -o pipefail Pipe fails if any command in the pipe fails, not just the last one


# --- Configuration ---------------------------------------------------------

# Year to process. Uses $1 if given, otherwise the default.
# The ":-" syntax is required here: under `set -u`, a bare $1 with no argument
# would abort the script instead of falling back.
YEAR="${1:-2024}"                       # default year

# NOAA reissues each year's file periodically and stamps the rebuild date into
# the filename. The file changes as NOAA rebuilds the dataset. If a download process fails, use the following directory
# Link to find the current filename: https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles/


BASE_URL="https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles"     # NOAA csvfiles directory URL

CREATED_DATE=$(curl -s "$BASE_URL/" | grep -o "d${YEAR}_c[0-9]*" | head -1 | sed 's/.*_c//' || true)

if [ -z "$CREATED_DATE" ]; then
    echo "ERROR: no Storm Events file found for year $YEAR" >&2
    echo "       Check available years at $BASE_URL/" >&2
    exit 1
fi

# Resolve paths relative to the script, not the caller's working directory,
# so `bash /some/path/pipeline.sh` still lands data inside the repo.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="$SCRIPT_DIR/data"
RAW_DIR="$DATA_DIR/raw"                  
PROCESSED_DIR="$DATA_DIR/processed"      

# Derived filenames — build these from $YEAR and $CREATED_DATE so changing the
# year at the top is the only edit needed.
GZ_FILE="StormEvents_details-ftp_v1.0_d${YEAR}_c${CREATED_DATE}.csv.gz"          
CSV_FILE="StormEvents_details_d${YEAR}.csv"               
PARQUET_FILE="storms_${YEAR}.parquet"


# --- Step 1: Set up --------------------------------------------------------

echo "NOAA Storm Events pipeline — year ${YEAR}"

mkdir -p "$RAW_DIR" "$PROCESSED_DIR"

echo "  raw:       $RAW_DIR"
echo "  processed: $PROCESSED_DIR"

# fail early with a clear message if ogr2ogr is not on PATH.

if ! command -v ogr2ogr > /dev/null 2>&1; then
    echo "ERROR: ogr2ogr not found. Install GDAL and retry." >&2
    exit 1
fi


# --- Step 2: Download ------------------------------------------------------
# Full path to the compressed download. Defined here rather than in the config
# block because it is a join of two things already configured above.
GZ_PATH="$RAW_DIR/$GZ_FILE"


if [ -s "$GZ_PATH" ]; then
    echo "Already downloaded: $GZ_FILE"
else
    echo "Downloading $GZ_FILE ..."

    # -L follows redirects, -o writes to this path, --progress-bar shows progress.
    # --fail is the one that matters: without it curl treats a 404 as a successful
    # transfer of an error page and exits 0, so set -e never fires and the HTML
    # would flow downstream to ogr2ogr.
    curl -L --fail -o "$GZ_PATH" "$BASE_URL/$GZ_FILE"

    # --fail catches a server that says no; this catches a transfer that succeeded
    # at the HTTP level but produced garbage. Delete the bad file before exiting,
    # or the -s check above treats it as a good download on the next run.

    FILE_SIZE=$(wc -c < "$GZ_PATH")
    if [ "$FILE_SIZE" -lt 10000 ]; then
        echo "ERROR: $GZ_FILE is only $FILE_SIZE bytes — download likely failed." >&2
        rm -f "$GZ_PATH"
        exit 1
    fi

    echo "Downloaded: $GZ_FILE ($FILE_SIZE bytes)"
fi

# --- Step 3: Extract -------------------------------------------------------
CSV_PATH="$RAW_DIR/$CSV_FILE"


if [ -s "$CSV_PATH" ]; then
    echo "Already extracted: $CSV_FILE"
else
    echo "Extracting $GZ_FILE ..."


    gunzip -c "$GZ_PATH" > "$CSV_PATH"

    ROW_COUNT=$(( $(wc -l < "$CSV_PATH") - 1 ))
    echo "Extracted: $CSV_FILE ($ROW_COUNT events)"
fi


# --- Step 4: Convert -------------------------------------------------------
PARQUET_PATH="$PROCESSED_DIR/$PARQUET_FILE"

if [ -s "$PARQUET_PATH" ]; then
    echo "Already converted: $PARQUET_FILE"
else
    echo "Converting to GeoParquet ..."

    # The Parquet driver cannot overwrite in place, and an interrupted run can leave
    # a partial file that blocks every retry. -f so a missing file is not an error,
    # which would otherwise kill the script on the very first run.
    rm -f "$PARQUET_PATH"

    # -oo AUTODETECT_TYPE=YES reads column types from the data; without it all 51
    # columns land as strings, including the numeric ones.
    # 
    #NOAA gives four coordinate columns. GeoParquet holds one geometry per row,
    # so we use BEGIN_LAT/BEGIN_LON — for 76% of events with coordinates the
    # begin and end points are identical anyway, and for tracked events like
    # tornadoes the begin point is where it touched down.
    #
    # -a_srs assigns a CRS; a CSV has no way to declare one, so the coordinates
    # arrive unreferenced. -t_srs would reproject, which needs a source CRS to
    # convert from and would move the values. NOAA already publishes WGS 84
    # degrees, so labelling is all that's needed.

    ogr2ogr \
        -f "Parquet" \
        "$PARQUET_PATH" \
        "$CSV_PATH" \
        -oo AUTODETECT_TYPE=YES \
        -oo X_POSSIBLE_NAMES=BEGIN_LON \
        -oo Y_POSSIBLE_NAMES=BEGIN_LAT \
        -a_srs EPSG:4326 
        

    echo "Created: $PARQUET_FILE ($(wc -c < "$PARQUET_PATH") bytes)"
fi


echo "Done."
