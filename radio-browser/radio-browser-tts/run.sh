#!/usr/bin/bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


exit_cleanup() {
    # Terminate the sandbox
    if [[ -n "${bwrap_pid:-}" ]]; then
        kill "$bwrap_pid" 2>/dev/null
        wait "$bwrap_pid" 2>/dev/null
    fi

    # Remove the virtual speaker and microphone
    if [[ -f "$virtual_cable_modules" ]]; then
        while IFS= read -r module; do
            pactl unload-module "$module"
        done < "$virtual_cable_modules"

        rm -f "$virtual_cable_modules"
    fi
}


# Exit cleanly on CTRL+C and system shutdown
trap exit_cleanup SIGINT SIGTERM EXIT


virtual_speaker_name="radio_input"
virtual_microphone_name="radio_output"
virtual_cable_modules="/tmp/radio_virtual_cable_modules"


system_dependencies=(
    "bwrap"
    "curl"
    "ffmpeg"
    "pactl"
    "paplay"
    "pw-link"
    "python3"
    "tar"
)

python_dependencies=(
    "piper-tts[http]"
    "yt-dlp[default]"
    "yt-dlp[deno]"
)

missing_dependencies=()
for dependency in "${system_dependencies[@]}"; do
    if ! command -v "$dependency" >/dev/null 2>&1; then
        missing_dependencies+=("$dependency")
    fi
done

if ! python3 -m venv --help >/dev/null 2>&1; then
    missing_dependencies+=("python3-venv")
fi

if (( ${#missing_dependencies[@]} )); then
    printf "%s\n" "ERROR: Missing dependencies: ${missing_dependencies[*]}"

    exit 1
fi

appdata_dir="$script_dir/.appdata"
appdata_dir_sandboxed="/app/.appdata"
venv="$appdata_dir/venv"

setup_options=(
    --new-session
    --die-with-parent
    --unshare-user
    --unshare-ipc
    --unshare-pid
    --unshare-uts
    --unshare-cgroup

    --proc /proc
    --dev /dev
    --tmpfs /tmp
    --ro-bind /bin /bin
    --ro-bind /lib /lib
    --ro-bind /lib64 /lib64
    --ro-bind /usr /usr
    --ro-bind /etc /etc

    --dir /app
    --chdir /app

    --bind "$HOME/.cache/pip" "/pip-cache"
    --bind "$appdata_dir" "$appdata_dir_sandboxed"

    --setenv PIP_CACHE_DIR "/pip-cache"
)

if [[ ! -x "$venv/bin/python3" ]]; then
    printf "%s\n" "Creating a virtual environment..."

    [[ -d "$venv" ]] && rm -rf "$venv"

    mkdir -p "$venv"

    bwrap "${setup_options[@]}" "/bin/bash" -c '
        appdata_dir="$1"
        venv="$appdata_dir/venv"
        venv_pip="$venv/bin/pip"
        python_dependencies=("${@:2}")

        python3 -m venv "$venv"

        for dependency in "${python_dependencies[@]}"; do
            "$venv_pip" install "$dependency"
        done

        curl -L -o master_me.tar.xz https://github.com/trummerschlunk/master_me/releases/download/1.3.1/master_me-1.3.1-linux-x86_64.tar.xz
        tar -xJf master_me.tar.xz --strip-components=1 master_me-1.3.1/master_me-ladspa.so
        mkdir -p "$appdata_dir/usr/lib/ladspa"
        mv master_me-ladspa.so "$appdata_dir/usr/lib/ladspa/"
        rm -f master_me.tar.xz
    ' _ "$appdata_dir_sandboxed" "${python_dependencies[@]}"

    printf "%s\n" "Virtual environment created!"
fi

if [[ "${1:-}" == "update" ]]; then
    printf "%s\n" "Updating the virtual environment..."

    bwrap "${setup_options[@]}" "/bin/bash" -c '
        appdata_dir="$1"
        venv="$appdata_dir/venv"
        venv_pip="$venv/bin/pip"
        python_dependencies=("${@:2}")

        for dependency in "${python_dependencies[@]}"; do
            "$venv_pip" install --upgrade "$dependency"
        done
    ' _ "$appdata_dir_sandboxed" "${python_dependencies[@]}"

    printf "%s\n" "Virtual environment updated!"

    exit
fi


mkdir -p "$script_dir/models"
mkdir -p "$script_dir/queue"

touch "$script_dir/radio.cfg"

if [[ ! -f "$virtual_cable_modules" ]]; then
    touch "$virtual_cable_modules"

    # Create a virtual speaker
    pactl load-module module-null-sink \
    sink_name="$virtual_speaker_name" \
    sink_properties=device.description="$virtual_speaker_name" \
    >> "$virtual_cable_modules"

    # Create a virtual microphone
    pactl load-module module-null-sink \
    sink_name="$virtual_microphone_name" \
    sink_properties=device.description="$virtual_microphone_name" \
    media.class=Audio/Source/Virtual \
    channel_map=front-left,front-right \
    >> "$virtual_cable_modules"

    # Link the virtual speaker and microphone
    pw-link "$virtual_speaker_name":monitor_FL "$virtual_microphone_name":input_FL
    pw-link "$virtual_speaker_name":monitor_FR "$virtual_microphone_name":input_FR
fi

runtime_options=(
    --new-session
    --die-with-parent
    --clearenv
    --unshare-user
    --unshare-ipc
    --unshare-pid
    --unshare-uts
    --unshare-cgroup

    --proc /proc
    --dev /dev
    --tmpfs /tmp
    --ro-bind /bin /bin
    --ro-bind /lib /lib
    --ro-bind /lib64 /lib64
    --ro-bind /usr /usr
    --ro-bind /etc/alternatives /etc/alternatives
    --ro-bind /etc/resolv.conf /etc/resolv.conf

    --overlay-src /usr/lib
    --overlay-src "$appdata_dir/usr/lib"
    --ro-overlay /usr/lib

    --dir /app
    --chdir /app

    --ro-bind "/run/user/$UID/pulse/native" "/run/user/$UID/pulse/native"
    --ro-bind "$appdata_dir" "$appdata_dir_sandboxed"
    --ro-bind "$HOME/.steam/steam/steamapps/common/Team Fortress 2/tf/console.log" "/app/console.log"
    --ro-bind "$script_dir/index.html" "/app/index.html"
    --ro-bind "$script_dir/radio.py" "/app/radio.py"
    --bind "$script_dir/radio.cfg" "/app/radio.cfg"
    --ro-bind "$script_dir/models" "/app/models"
    --bind "$script_dir/queue" "/app/queue"

    --setenv PULSE_SERVER "unix:/run/user/$UID/pulse/native"
)

bwrap "${runtime_options[@]}" "/usr/bin/bash" -c '
    appdata_dir="$1"
    venv="$appdata_dir/venv"
    source "$venv/bin/activate"

    bypass="0"
    target="-32"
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
    limiter_bypass="0"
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

    ffmpeg \
        -f "pulse" -name "FFmpeg Filter" -i "radio_output" \
        -af "ladspa=file=/usr/lib/ladspa/master_me-ladspa.so:plugin=master_me:controls=$bypass|$target|$input_gain|$phase_l|$phase_r|$mono|$dc_blocker|$stereo_correct|$gate_bypass|$gate_threshold|$gate_attack|$gate_hold|$gate_release|$eq_bypass|$eq_highpass_freq|$eq_tilt_gain|$eq_side_gain|$eq_side_freq|$eq_side_bandwidth|$leveler_bypass|$leveler_speed|$leveler_brake_threshold|$leveler_max_plus|$leveler_max_minus|$kneecomp_bypass|$kneecomp_strength|$kneecomp_threshold|$kneecomp_attack|$kneecomp_release|$kneecomp_knee|$kneecomp_link|$kneecomp_fffb|$kneecomp_makeup|$kneecomp_drywet|$mscomp_bypass|$low_strength|$low_threshold|$low_attack|$low_release|$low_knee|$low_link|$low_crossover|$high_strength|$high_threshold|$high_attack|$high_release|$high_knee|$high_link|$high_crossover|$makeup|$limiter_bypass|$limiter_strength|$limiter_threshold|$limiter_attack|$limiter_release|$limiter_knee|$limiter_fffb|$limiter_makeup|$brickwall_bypass|$brickwall_ceiling|$brickwall_release" \
        -f "pulse" -name "FFmpeg Filter" -device "virtual_speaker" "FFmpeg Filter" >/dev/null 2>&1 &

    python3 -m piper.http_server --data-dir models/ -m "en_US-joe-medium" >/dev/null 2>&1 &

    sleep 0.5

    "/app/radio.py"
' _ "$appdata_dir_sandboxed" &

bwrap_pid="$!"
wait "$bwrap_pid"
