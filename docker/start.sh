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
    "Supermassive black holes are among the most powerful and mysterious objects in the Universe."
    "Astronomers are using the James Webb Space Telescope to investigate how the earliest black holes formed."
    "Scientists are studying how black holes grow by pulling gas and dust from their surroundings."
    "The event horizon marks the boundary beyond which nothing, not even light, can escape a black hole."
    "Sagittarius A*, the supermassive black hole at the center of the Milky Way, continues to attract scientific attention."
    "Astronomers are investigating how some black holes became billions of times more massive than the Sun."
    "Powerful jets from active black holes can extend thousands of light-years into surrounding galaxies."
    "The collision of two black holes produces gravitational waves that travel across spacetime."
    "Scientists are using gravitational-wave detectors to discover black hole mergers across the Universe."
    "James Webb observations are helping astronomers investigate the mysterious origins of early supermassive black holes."
    "Could primordial black holes have formed moments after the Big Bang? Scientists continue investigating this possibility."
    "Black holes can bend spacetime so dramatically that even light follows curved paths around them."
    "Astronomers are studying accretion disks to understand how matter behaves near black holes."
    "The Event Horizon Telescope is advancing our understanding of black holes through horizon-scale imaging."
    "Scientists are investigating Hawking radiation and the possibility that black holes slowly lose energy over time."
    "Some black holes are surrounded by extremely hot gas that produces powerful X-ray emissions."
    "Intermediate-mass black holes may help explain the connection between stellar-mass and supermassive black holes."
    "Black holes are influencing the evolution of galaxies by releasing enormous amounts of energy into their surroundings."
    "Researchers are exploring whether merging black holes can create powerful gravitational recoil and unusual cosmic motion."
    "Every new black hole observation brings scientists closer to understanding gravity, spacetime, and the evolution of the Universe."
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
