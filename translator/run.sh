#!/usr/bin/bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


system_dependencies=(
    "bwrap"
    "paplay"
    "python3"
)

python_dependencies=(
    "piper-tts[http]"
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

mkdir -p "$script_dir/models-translator"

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
    --bind "$script_dir/models-translator" "/app/models-translator"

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


        export NVM_DIR="$appdata_dir/nvm"
        mkdir -p "$NVM_DIR"
        curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.42.0/install.sh | bash
        source "$NVM_DIR/nvm.sh"
        nvm install 26

        npm install -g mtranserver@latest

        printf "%s\n" "Downloading translation models..."
        export MT_MODEL_DIR="/app/models-translator"
        mtranserver --download \
            da_en en_da \
            de_en en_de \
            en_es es_en \
            en_fi fi_en \
            en_fr fr_en \
            en_hu hu_en \
            en_it it_en \
            en_ja ja_en \
            en_ko ko_en \
            en_nb nb_en \
            en_nl nl_en \
            en_pl pl_en \
            en_pt pt_en \
            en_ro ro_en \
            en_ru ru_en \
            en_sv sv_en \
            en_tr tr_en \
            en_uk uk_en \
            en_zh-Hans zh-Hans_en \
            en_zh-Hant zh-Hant_en

        cp "/root/.config/mtran/server/records.json" "/app/models-translator/records.json"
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


        # Update NVM
#         export NVM_DIR="$appdata_dir/nvm"
#         curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.42.0/install.sh | bash
#         source "$NVM_DIR/nvm.sh"
#         nvm install 26

        # Update Node.js
        nvm install --lts
        nvm use --lts

        # Update npm
        npm install -g npm

        # Update the translation server
        npm install -g mtranserver@latest
    ' _ "$appdata_dir_sandboxed" "${python_dependencies[@]}"

    printf "%s\n" "Virtual environment updated!"

    exit
fi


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
    --tmpfs /tmp
    --ro-bind /bin /bin
    --ro-bind /lib /lib
    --ro-bind /lib64 /lib64
    --ro-bind /usr /usr
    --ro-bind /etc/alternatives /etc/alternatives
    --ro-bind /etc/resolv.conf /etc/resolv.conf

    --dir /app
    --chdir /app

    --ro-bind "/run/user/$UID/pulse/native" "/run/user/$UID/pulse/native"
    --ro-bind "$appdata_dir" "$appdata_dir_sandboxed"
    --ro-bind "$HOME/.steam/steam/steamapps/common/Team Fortress 2/tf/console.log" "/app/console.log"
    --ro-bind "$script_dir/translator.py" "/app/translator.py"
    --ro-bind "$script_dir/get_piper_voice.py" "/app/get_piper_voice.py"
    --ro-bind "$script_dir/get_translation.py" "/app/get_translation.py"
    --ro-bind "$script_dir/models-tts" "/app/models-tts"
    --ro-bind "$script_dir/models-translator" "/app/models-translator"

    --setenv PULSE_SERVER "unix:/run/user/$UID/pulse/native"
    --setenv HOME "/root"
)

exec bwrap "${runtime_options[@]}" "/usr/bin/bash" -c '
    appdata_dir="$1"
    venv="$appdata_dir/venv"
    source "$venv/bin/activate"
    source "$appdata_dir/nvm/nvm.sh"

    mkdir -p "/root/.config/mtran/server"
    ln -s "/app/models-translator/records.json" "/root/.config/mtran/server/records.json"

    export MT_MODEL_DIR="/app/models-translator"
    export MT_CPU_ONLY=true
    mtranserver \
        --host 127.0.0.1 \
        --port 5001 \
        --no-ui \
        >/dev/null 2>&1 &

    "$venv/bin/python3" -m piper.http_server --data-dir models-tts/ -m "en_US-joe-medium" >/dev/null 2>&1 &

    sleep 0.5

    "/app/translator.py"
' _ "$appdata_dir_sandboxed"
