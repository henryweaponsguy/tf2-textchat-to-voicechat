#!/usr/bin/bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


# Add '-condebug' to TF2's launch parameters.
# Alternatively, add "con_logfile <logfile location>" to TF2's autoexec.cfg,
# e.g. "con_logfile console.log". This will create a console.log file in the tf/ directory
console_log="${script_dir}/console.log"

# User blacklist:
blacklisted_users=(
    # Example:
    # "John"
    # "pablo.gonzales.2007"
    # "Engineer Gaming"
)

# Alternatively, a whitelist:
whitelisted_users=()

# Word blacklist (supports regex):
blacklisted_words=(
    # Example:
    # "dQw4w9WgXcQ"
    # "dwDns8x3Jb4"
    # "Rick Astley"
    # "Around the World"
)


re_line="^(\*DEAD\*|\*SPEC\*)?(\(TEAM\))? ?(.+) :   *![rR][eE][qQ][uU][eE][sS][tT] +(.+)"
re_url="(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)([A-Za-z0-9_-]+)"

if (( ${#blacklisted_words[@]} )); then
    re_blacklisted_words="$(IFS='|' printf "%s" "${blacklisted_words[*]}")"
else
    re_blacklisted_words="$^"
fi

declare -A blacklisted_users_set
for value in "${blacklisted_users[@]}"; do
    blacklisted_users_set["$value"]=1
done

declare -A whitelisted_users_set
for value in "${whitelisted_users[@]}"; do
    whitelisted_users_set["$value"]=1
done


while IFS= read -r line; do
    # Search for lines containing a command
    if [[ "$line" =~ $re_line ]]; then
        # Extract the username and the video URL
        username="${BASH_REMATCH[3]}"
        message="${BASH_REMATCH[4]}"
    else
        continue
    fi

    # Remove messages from blacklisted players
    if [[ -v '$blacklisted_users_set[$username]' ]]; then
        continue
    fi

    # Keep messages only from whitelisted players
    if (( ${#whitelisted_users_set[@]} )) && [[ ! -v '$whitelisted_users_set[$username]' ]]; then
        continue
    fi

    # Remove messages with blacklisted words
    shopt -s nocasematch
    if [[ "$message" =~ $re_blacklisted_words ]]; then
        continue
    fi
    shopt -u nocasematch

    title=""
    channel=""
    # Check if the video URL is valid
    if [[ "$message" =~ $re_url ]]; then
        video_id="${BASH_REMATCH[4]}"

        yt_dlp_output="$(
            yt-dlp \
                --js-runtimes "deno" \
                --add-headers "User-Agent:Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36" \
                --limit-rate 500K \
                --skip-download \
                --no-warnings \
                -o "%(title)s" \
                --print-json \
                -- "$video_id" 2>&1
        )"

        title="$(jq -r '.filename' <<< "$yt_dlp_output")"
        channel="$(jq -r '.channel' <<< "$yt_dlp_output")"
    fi

    printf "%s\t%s\t%s\t%s\n" "$username" "$message" "$title" "$channel"
# Continuously read the last line of the log as it is updated
done < <(tail -fn 0 "$console_log")

