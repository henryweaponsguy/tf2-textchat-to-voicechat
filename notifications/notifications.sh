#!/usr/bin/bash

shopt -s nullglob

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


# Notification sounds directory
sound_dir="${script_dir}/sounds"

# Add '-condebug' to TF2's launch parameters.
# Alternatively add "con_logfile <logfile location>" to TF2's autoexec.cfg,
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

# Word whitelist (supports regex):
whitelisted_words=(
    # Example:
    # "your_username"
    # "helo"
    # "afk"
)


player_process=""
previous_line=""

re_line="^(\*DEAD\*|\*SPEC\*)?(\(TEAM\))? ?(.+) :  "

if (( ${#whitelisted_words[@]} )); then
    re_whitelisted_words="$(IFS='|' printf "%s" "${whitelisted_words[*]}")"
else
    re_whitelisted_words=".*"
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
    # Skip the incoming notification if there is one playing already
    if [[ -n "$player_process" ]] && kill -0 "$player_process" 2>/dev/null; then
        continue
    fi

    # Search for lines containing a message
    if [[ "$line" =~ $re_line ]]; then
        # Extract the username and the message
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

    # Remove duplicate messages
#     if [[ "$line" == "$previous_line" ]]; then
#         continue
#     fi
#     previous_line="$line"

    # Keep messages only with whitelisted words
    shopt -s nocasematch
    if [[ ! "$message" =~ $re_whitelisted_users ]]; then
        continue
    fi
    shopt -u nocasematch

    matched_files=( "$sound_dir/"*.* )

    if (( ${#matched_files[@]} )); then
        selected_file="${matched_files[RANDOM % ${#matched_files[@]}]}"

        paplay --client-name=chat-notification "$selected_file" >/dev/null 2>&1 &
        player_process="$!"
    fi
# Continuously read the last line of the log as it is updated
done < <(tail -fn 0 "$console_log")
