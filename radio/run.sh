#!/usr/bin/bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


system_dependencies=(
    "bwrap"
    "curl"
    "paplay"
    "python3"
    "tar"
)

python_dependencies=(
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
    --setenv HOME "/root"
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


mkdir -p "$script_dir/sounds"
mkdir -p "$script_dir/queue"

touch "$script_dir/radio.cfg"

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
    --bind "$HOME/.steam/steam/steamapps/common/Team Fortress 2/tf/cfg/overrides/message.cfg" "/app/message.cfg"
    --ro-bind "$script_dir/radio.py" "/app/radio.py"
    --bind "$script_dir/radio.cfg" "/app/radio.cfg"
    --ro-bind "$script_dir/sounds" "/app/sounds"
    --bind "$script_dir/queue" "/app/queue"

    --setenv PULSE_SERVER "unix:/run/user/$UID/pulse/native"
    --setenv HOME "/root"
)

exec bwrap "${runtime_options[@]}" "/usr/bin/bash" -c '
    appdata_dir="$1"
    venv="$appdata_dir/venv"
    source "$venv/bin/activate"

    "/app/radio.py"
' _ "$appdata_dir_sandboxed"
