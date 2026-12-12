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


timer_pid_file="/tmp/timer.pid"

re_line="^(\*DEAD\*|\*SPEC\*)?(\(TEAM\))? ?(.+) :   *![tT][iI][mM][eE][rR] +([0-9]+)"

declare -A blacklisted_users_set
for value in "${blacklisted_users[@]}"; do
    blacklisted_users_set["$value"]=1
done

declare -A whitelisted_users_set
for value in "${whitelisted_users[@]}"; do
    whitelisted_users_set["$value"]=1
done


while IFS= read -r line; do
    # Skip the incoming timer if there is one running already
    timer_pid=$(cat "$timer_pid_file" 2>/dev/null)
    if [[ -n "$timer_pid" ]]; then
        continue
    fi

    # Search for lines containing a command
    if [[ "$line" =~ $re_line ]]; then
        # Extract the username and the duration
        username="${BASH_REMATCH[3]}"
        duration="${BASH_REMATCH[4]}"
    fi

    # Remove messages from blacklisted players
    if [[ -v '$blacklisted_users_set[$username]' ]]; then
        continue
    fi

    # Keep messages only from whitelisted players
    if (( ${#whitelisted_users_set[@]} )) && [[ ! -v '$whitelisted_users_set[$username]' ]]; then
        continue
    fi

    # Start the timer
    "${script_dir}/get_timer.sh" "$duration" &
# Continuously read the last line of the log as it is updated
done < <(tail -fn 0 "$console_log")
