#!/bin/bash
set -euo pipefail

#############################################
# Validate Environment Variables
#############################################
if [ -z "${VIDEO_URL:-}" ]; then
    echo "ERROR: VIDEO_URL is not set"
    exit 1
fi
if [ -z "${YOUTUBE_STREAM_KEY:-}" ]; then
    echo "ERROR: YOUTUBE_STREAM_KEY is not set"
    exit 1
fi

echo "========================================"
echo "Starting 24/7 YouTube Stream (Clean Layout)"
echo "Output : 1280x720 @ 30fps"
echo "On screen : LIVE + Date/Time + Ticker"
echo "========================================"

FONT="font.ttf"
GOLD="0xE8A33D"
RED="0xE8453C"
ASSET_DIR="panel_assets"
INFO_FILE="galaxy_info.txt"
TICKER_SPEED=110  # pixels/second for the bottom ticker scroll

#############################################
# Auto-restart on failure
#############################################
MAX_RETRIES=5       # per-video retry attempts before moving on
RETRY_DELAY=5       # seconds between retries

mkdir -p "$ASSET_DIR"

#############################################
# Background clock writer
#############################################
date -u +'%d %b %Y  •  %H:%M:%S UTC' > "$ASSET_DIR/clock.txt"
(
    while true; do
        date -u +'%d %b %Y  •  %H:%M:%S UTC' > "$ASSET_DIR/clock.txt.tmp"
        mv -f "$ASSET_DIR/clock.txt.tmp" "$ASSET_DIR/clock.txt"
        sleep 1
    done
) &
CLOCK_PID=$!
trap 'kill "$CLOCK_PID" 2>/dev/null || true' EXIT

#############################################
# Default ticker headlines (used only if no
# headline file is found)
#############################################
DEFAULT_HEADLINES=(
    "The James Webb Space Telescope continues revealing the Universe in extraordinary infrared detail."
    "Webb is looking deeper into cosmic history, studying some of the earliest galaxies ever observed."
    "Astronomers are using Webb to investigate the atmospheres and chemistry of distant exoplanets."
    "Infrared observations are revealing stellar nurseries hidden behind dense clouds of cosmic dust."
    "Webb is helping scientists investigate how the first galaxies formed and evolved after the Big Bang."
    "Distant galaxies observed by Webb are giving astronomers new clues about the evolution of the cosmos."
    "Webb observations are revealing complex chemistry in the regions where stars and planets are born."
    "Young planetary systems are helping scientists understand how worlds form around distant stars."
    "Webb continues studying protoplanetary disks where the building blocks of new planets are taking shape."
    "Astronomers are using Webb to explore the environments surrounding supermassive black holes."
    "The Euclid mission is mapping billions of galaxies to investigate the nature of dark matter and dark energy."
    "The Vera C. Rubin Observatory is beginning a new era of wide-field astronomical observations of the Southern Sky."
    "Gravitational-wave observatories are opening another window onto violent events across the Universe."
    "Scientists are combining observations from Webb and other observatories to build a more complete picture of cosmic evolution."
    "Every deep-space observation adds another piece to the story of how galaxies, stars, and planets came to exist."
)

#############################################
# prepare_ticker: builds the ticker text for
# the video about to stream.
# Priority: <videoname>.headlines.txt (in order)
#   -> galaxy_info.txt (shuffled)
#   -> built-in defaults (shuffled)
#############################################
prepare_ticker() {
    local url="$1"
    local base line
    base="${url##*/}"
    base="${base%.*}"

    local lines=()
    if [ -f "${base}.headlines.txt" ]; then
        echo "Using curated headlines: ${base}.headlines.txt"
        while IFS= read -r line || [ -n "$line" ]; do
            line="${line%$'\r'}"
            [ -n "${line//[[:space:]]/}" ] && lines+=("$line")
        done < "${base}.headlines.txt"
    fi

    if [ "${#lines[@]}" -eq 0 ]; then
        local pool=()
        if [ -f "$INFO_FILE" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                line="${line%$'\r'}"
                [ -n "${line//[[:space:]]/}" ] && pool+=("$line")
            done < "$INFO_FILE"
        fi
        [ "${#pool[@]}" -eq 0 ] && pool=("${DEFAULT_HEADLINES[@]}")
        mapfile -t lines < <(printf '%s\n' "${pool[@]}" | shuf)
    fi

    local ticker=""
    for line in "${lines[@]}"; do
        ticker+="${line}     •     "
    done
    printf '%s' "$ticker" > "$ASSET_DIR/ticker.txt"
}

#############################################
# Video filter: full-screen video with
# LIVE (top-left), date/time (top-right),
# and the bottom ticker
#############################################
FILTER="[0:v]scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2:black,setsar=1,fps=30"
# LIVE badge (blinking red dot)
FILTER+=",drawbox=x=27:y=28:w=11:h=11:color=${RED}:t=fill:enable='lt(mod(t\,1)\,0.6)'"
FILTER+=",drawtext=fontfile=${FONT}:text='LIVE':fontcolor=white:fontsize=30:x=44:y=19:borderw=2:bordercolor=black@0.6"
# Date and time
FILTER+=",drawtext=fontfile=${FONT}:textfile=${ASSET_DIR}/clock.txt:reload=1:expansion=none:fontcolor=white:fontsize=17:x=w-text_w-24:y=24:borderw=2:bordercolor=black@0.6"
# Ticker bar
FILTER+=",drawbox=x=0:y=680:w=1280:h=40:color=black@0.72:t=fill"
FILTER+=",drawbox=x=0:y=680:w=1280:h=2:color=${GOLD}@0.9:t=fill"
FILTER+=",drawtext=fontfile=${FONT}:textfile=${ASSET_DIR}/ticker.txt:expansion=none:fontcolor=white:fontsize=17:borderw=2:bordercolor=black@0.6:y=695:x='w-mod(t*${TICKER_SPEED}\,text_w+w)'"
# BULLETIN tag (part of the ticker)
FILTER+=",drawbox=x=0:y=680:w=120:h=40:color=black@0.85:t=fill"
FILTER+=",drawbox=x=0:y=682:w=113:h=38:color=${GOLD}:t=fill"
FILTER+=",drawtext=fontfile=${FONT}:text='BULLETIN':fontcolor=black:fontsize=16:x=17:y=695"
FILTER+="[final]"

#############################################
# Stream one video with automatic retry
#############################################
run_video() {
    local url="$1"
    local attempt=1
    local exit_code

    prepare_ticker "$url"

    while [ "$attempt" -le "$MAX_RETRIES" ]; do
        echo "----------------------------------------"
        echo "Streaming (attempt ${attempt}/${MAX_RETRIES}):"
        echo "$url"
        echo "----------------------------------------"

        exit_code=0
        ffmpeg \
        -hide_banner \
        -loglevel info \
        -reconnect 1 \
        -reconnect_streamed 1 \
        -reconnect_delay_max 5 \
        -re \
        -i "$url" \
        -filter_complex "$FILTER" \
        -map "[final]" \
        -map 0:a:0? \
        -c:v libx264 \
        -preset ultrafast \
        -tune zerolatency \
        -threads 2 \
        -profile:v high \
        -level 4.1 \
        -pix_fmt yuv420p \
        -b:v 3000k \
        -maxrate 3000k \
        -bufsize 6000k \
        -g 60 \
        -keyint_min 60 \
        -sc_threshold 0 \
        -c:a aac \
        -b:a 128k \
        -ar 48000 \
        -ac 2 \
        -f flv \
        "rtmp://a.rtmp.youtube.com/live2/${YOUTUBE_STREAM_KEY}" || exit_code=$?

        if [ "$exit_code" -eq 0 ]; then
            echo "Video finished normally."
            return 0
        fi

        echo "WARNING: ffmpeg exited with code ${exit_code} (attempt ${attempt}/${MAX_RETRIES})."
        attempt=$((attempt + 1))
        if [ "$attempt" -le "$MAX_RETRIES" ]; then
            echo "Retrying in ${RETRY_DELAY}s..."
            sleep "$RETRY_DELAY"
        fi
    done

    echo "ERROR: Max retries reached for this video. Moving on."
    return 1
}

#############################################
# Stream loop
#############################################
IFS=',' read -ra RAW_URLS <<< "$VIDEO_URL"
URLS=()
for u in "${RAW_URLS[@]}"; do
    u="${u#"${u%%[![:space:]]*}"}"
    u="${u%"${u##*[![:space:]]}"}"
    [ -n "$u" ] && URLS+=("$u")
done
NUM_URLS=${#URLS[@]}
if [ "$NUM_URLS" -eq 0 ]; then
    echo "ERROR: VIDEO_URL contained no valid entries after parsing"
    exit 1
fi

# Shuffle playback order for every run
if [ "$NUM_URLS" -gt 1 ]; then
    mapfile -t URLS < <(printf '%s\n' "${URLS[@]}" | shuf)
    echo "Shuffled playback order for this run:"
    for u in "${URLS[@]}"; do
        echo "  - $u"
    done
fi

while true; do
    for ((i = 0; i < NUM_URLS; i++)); do
        # "|| ..." stops one broken video from ending the whole stream
        run_video "${URLS[$i]}" || echo "Skipping failed video."
        echo "Loading next video..."
        echo ""
    done
done
