#!/usr/bin/bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


system_dependencies=(
    "bwrap"
    "paplay"
    "python3"
)

python_dependencies=(
    "piper-tts[http]"
    "sounddevice"
    "vosk"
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

if ! python3 -c "import pyaudio" >/dev/null 2>&1; then
    missing_dependencies+=("python3-pyaudio")
fi

if (( ${#missing_dependencies[@]} )); then
    printf "%s\n" "ERROR: Missing dependencies: ${missing_dependencies[*]}"

    exit 1
fi

venv="$script_dir/.appdata"
venv_sandboxed="/app/.appdata"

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
    --bind "$venv" "$venv_sandboxed"

    --setenv PIP_CACHE_DIR "/pip-cache"
    --setenv HOME "/root"
)

if [[ ! -x "$venv/bin/python3" ]]; then
    printf "%s\n" "Creating a virtual environment..."

    [[ -d "$venv" ]] && rm -rf "$venv"

    mkdir -p "$venv"

    bwrap "${setup_options[@]}" "/bin/bash" -c '
        venv="$1"
        venv_pip="$venv/bin/pip"
        python_dependencies=("${@:2}")

        python3 -m venv "$venv"

        for dependency in "${python_dependencies[@]}"; do
            "$venv_pip" install "$dependency"
        done
    ' _ "$venv_sandboxed" "${python_dependencies[@]}"

    printf "%s\n" "Virtual environment created!"
fi

if [[ "${1:-}" == "update" ]]; then
    printf "%s\n" "Updating the virtual environment..."

    bwrap "${setup_options[@]}" "/bin/bash" -c '
        venv="$1"
        venv_pip="$venv/bin/pip"
        python_dependencies=("${@:2}")

        for dependency in "${python_dependencies[@]}"; do
            "$venv_pip" install --upgrade "$dependency"
        done
    ' _ "$venv_sandboxed" "${python_dependencies[@]}"

    printf "%s\n" "Virtual environment updated!"

    exit
fi


mkdir -p "$script_dir/models"
mkdir -p "$script_dir/models-tts"

runtime_options=(
    --new-session
    --die-with-parent
    --clearenv
    --unshare-user
    --unshare-ipc
    --unshare-pid
    --unshare-uts
    --unshare-cgroup
    --unshare-net

    --proc /proc
    --dev /dev
    --dev-bind /dev/snd /dev/snd
    --tmpfs /tmp
    --ro-bind /bin /bin
    --ro-bind /lib /lib
    --ro-bind /lib64 /lib64
    --ro-bind /usr /usr
    --ro-bind /usr/sbin /sbin
    --ro-bind /etc/alternatives /etc/alternatives
    --ro-bind /etc/resolv.conf /etc/resolv.conf
    --ro-bind /etc/ld.so.cache /etc/ld.so.cache

    --dir /app
    --chdir /app

    --ro-bind "/run/user/$UID/pulse/native" "/run/user/$UID/pulse/native"
    --ro-bind "$venv" "$venv_sandboxed"
    --ro-bind "$HOME/.steam/steam/steamapps/common/Team Fortress 2/tf/console.log" "/app/console.log"
    --ro-bind "$script_dir/speech_to_speech.py" "/app/speech_to_speech.py"
    --ro-bind "$script_dir/models" "/app/models"
    --ro-bind "$script_dir/models-tts" "/app/models-tts"

    --setenv PULSE_SERVER "unix:/run/user/$UID/pulse/native"
    --setenv HOME "/root"
)

exec bwrap "${runtime_options[@]}" "/usr/bin/bash" -c '
    venv="$1"
    source "$venv/bin/activate"

    python3 -m piper.http_server --data-dir models-tts/ -m "en_US-joe-medium" >/dev/null 2>&1 &

    sleep 0.5

    "/app/speech_to_speech.py" ${2:+"$2"}
' _ "$venv_sandboxed" "${1:-}"
