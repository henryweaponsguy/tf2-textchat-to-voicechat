#!/usr/bin/bash

if [[ -z "$1" ]]; then
    echo "Usage: ${0} <directory>"
    exit 1
fi

input_directory="$1"

if [[ -f "./master_me-ladspa.so" ]]; then
    master_me_bin="./master_me-ladspa.so"
elif [[ -f "/usr/lib/ladspa/master_me-ladspa.so" ]]; then
    master_me_bin="/usr/lib/ladspa/master_me-ladspa.so"
else
    echo "ERROR: master_me is missing!"
    exit 1
fi

# master_me normalization parameters
bypass="0"
target="-27"
input_gain="0"
phase_l="0"
phase_r="0"
mono="0"
dc_blocker="0"
stereo_correct="0"
gate_bypass="1"
gate_threshold="-90"
gate_attack="1"
gate_hold="50"
gate_release="430.5"
eq_bypass="0"
eq_highpass_freq="5"
eq_tilt_gain="0"
eq_side_gain="1"
eq_side_freq="600"
eq_side_bandwidth="1"
leveler_bypass="0"
leveler_speed="20"
leveler_brake_threshold="-20"
leveler_max_plus="20"
leveler_max_minus="20"
kneecomp_bypass="0"
kneecomp_strength="20"
kneecomp_threshold="-4"
kneecomp_attack="20"
kneecomp_release="340"
kneecomp_knee="6"
kneecomp_link="60"
kneecomp_fffb="50"
kneecomp_makeup="0"
kneecomp_drywet="50"
mscomp_bypass="0"
low_strength="10"
low_threshold="-3"
low_attack="15"
low_release="150"
low_knee="12"
low_link="70"
low_crossover="60"
high_strength="30"
high_threshold="-12"
high_attack="8"
high_release="30"
high_knee="12"
high_link="30"
high_crossover="8000"
makeup="1"
limiter_bypass="1"
limiter_strength="80"
limiter_threshold="6"
limiter_attack="3"
limiter_release="40"
limiter_knee="3"
limiter_fffb="50"
limiter_makeup="0"
brickwall_bypass="0"
brickwall_ceiling="-1"
brickwall_release="75"

for file in "$input_directory"/*; do
    # Only process audio files
    if [[ ! -f "$file" ]] || ! (
            ffprobe \
                -hide_banner \
                -v error \
                -select_streams a:0 \
                -show_entries stream=codec_type \
                -of csv=p=0 "$file" 2>/dev/null |
            grep -q audio); then
        echo "Skipping:   $file (not an audio file)"
        continue
    fi

    echo "Processing: $file"

    temp_file="${file%.*}-tmp.${file##*.}"

    # Get codec, sample rate, channel count and duration
    IFS=$'\t' read codec sample_rate channels duration < <(
        ffprobe \
            -hide_banner \
            -v error \
            -select_streams a:0 \
            -show_entries stream=codec_name,sample_rate,channels \
            -show_entries format=duration \
            -of json \
            "$file" |
        jq -r '[.streams[0].codec_name, .streams[0].sample_rate, .streams[0].channels, .format.duration] | @tsv'
    )

    [[ "$codec" == "opus" ]] && codec="libopus"
    [[ "$codec" == "vorbis" ]] && codec="libvorbis"

    # master_me cannot process sample rates below 22050 Hz
    temp_sample_rate=""
    if (( sample_rate < 22050 )); then
        temp_sample_rate="aresample=48000,"
    fi

    # Normalize the file
    ffmpeg \
        -hide_banner \
        -loglevel error \
        -i "$file" \
        -filter:a \
            "${temp_sample_rate}ladspa=file=$master_me_bin:plugin=master_me:controls=$bypass|$target|$input_gain|$phase_l|$phase_r|$mono|$dc_blocker|$stereo_correct|$gate_bypass|$gate_threshold|$gate_attack|$gate_hold|$gate_release|$eq_bypass|$eq_highpass_freq|$eq_tilt_gain|$eq_side_gain|$eq_side_freq|$eq_side_bandwidth|$leveler_bypass|$leveler_speed|$leveler_brake_threshold|$leveler_max_plus|$leveler_max_minus|$kneecomp_bypass|$kneecomp_strength|$kneecomp_threshold|$kneecomp_attack|$kneecomp_release|$kneecomp_knee|$kneecomp_link|$kneecomp_fffb|$kneecomp_makeup|$kneecomp_drywet|$mscomp_bypass|$low_strength|$low_threshold|$low_attack|$low_release|$low_knee|$low_link|$low_crossover|$high_strength|$high_threshold|$high_attack|$high_release|$high_knee|$high_link|$high_crossover|$makeup|$limiter_bypass|$limiter_strength|$limiter_threshold|$limiter_attack|$limiter_release|$limiter_knee|$limiter_fffb|$limiter_makeup|$brickwall_bypass|$brickwall_ceiling|$brickwall_release" \
        -acodec "$codec" \
        -ar "$sample_rate" \
        -ac "$channels" \
        -y \
        "$temp_file" \
    && mv "$temp_file" "$file"

    # Remove metadata
    ffmpeg \
        -hide_banner \
        -loglevel error \
        -i "$file" \
        -fflags +bitexact -flags:a +bitexact \
        -map a:0 \
        -map_metadata -1 \
        -c:a copy \
        "$temp_file" \
    && mv "$temp_file" "$file"
done
