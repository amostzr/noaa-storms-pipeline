#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# pipeline.sh
#
#Process NOAA storm events data for a given year from the NOAA HTTPS server,
#decompresses it, and converts it to a single GeoParquet with point geometry.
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
#Link to find the current filename: https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles/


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

# TODO(16): skip the download when the file is already on disk.
#           Which test operator means "exists and is not empty"?
if [ -s "$GZ_PATH" ]; then
    echo "Already downloaded: $GZ_FILE"
else
    echo "Downloading $GZ_FILE ..."

    # TODO(17): fetch "$BASE_URL/$GZ_FILE" and write it to "$GZ_PATH".
    #   -L             follow redirects (NOAA may redirect to a mirror)
    #   -o <path>      write to this file instead of stdout
    #   --fail         TODO(18): what does this change on a 404, and why does
    #                  that matter given `set -e` at the top? without --fail, curl treats a 404 as a successful transfer of an error page and exits 0, so set 
    #                  -e never fires and the HTML flows downstream. That "exits 0" detail is the non-obvious part, and it's what makes this comment worth rubric item 9
    #   --progress-bar optional, but nice on a 40MB download
    curl -L --fail -o "$GZ_PATH" "$BASE_URL/$GZ_FILE"

    # TODO(19): even a "successful" curl can leave a useless file on disk
    #           (an HTML error page, a truncated transfer). Check the size and
    #           bail out if it is implausibly small for this dataset.
    #             FILE_SIZE=$(wc -c < "$GZ_PATH")
    #           Delete the bad file before you exit — otherwise the check on
    #           line 16 above treats it as a good download on the next run.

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

# TODO(20): same skip-or-do shape as Step 2. Which test, on which path?
if [ ____ "$CSV_PATH" ]; then
    echo "Already extracted: $CSV_FILE"
else
    echo "Extracting $GZ_FILE ..."

    # TODO(21): decompress "$GZ_PATH" to "$CSV_PATH".
    #   Plain `gunzip "$GZ_PATH"` has two problems here:
    #     1. it DELETES the .gz when it finishes, so your Step 2 check finds
    #        nothing next run and re-downloads 12MB
    #     2. it names the output after the input, giving you the long NOAA
    #        filename rather than $CSV_FILE
    #   Two ways out. The exercise used `gunzip -k` then `mv`
    #   (process_storm_data.sh lines 80-83). The other uses `gunzip -c`, which
    #   writes to stdout, plus a `>` redirect to land it at the name you want
    #   in a single command. Pick one, and say in a comment why.
    ____

    # TODO(22): report the event count. `wc -l < "$CSV_PATH"` counts lines,
    #   and the file has a header row, so events = lines - 1.
    #   Arithmetic in bash: $(( expression ))
    ROW_COUNT=____
    echo "Extracted: $CSV_FILE (____ events)"
fi


# --- Step 4: Convert -------------------------------------------------------
# TODO: ogr2ogr CSV -> GeoParquet at $PROCESSED_DIR/$PARQUET_FILE


echo "Done."
