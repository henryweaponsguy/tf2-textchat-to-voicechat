#!/usr/bin/env python3

import json
import re
import signal
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path
from threading import Thread

script_dir = Path(__file__).resolve().parent


def exit_cleanup(signum, frame):
    for process in [announcer_process, radio_process]:
        if process and process.poll() is None:
            process.terminate()

    for file in Path(tempfile.gettempdir()).glob("piper_voice-*.wav"):
        try:
            file.unlink()
        except FileNotFoundError:
            pass

    sys.exit(0)


# Exit cleanly on CTRL+C and system shutdown
signal.signal(signal.SIGINT, exit_cleanup)
signal.signal(signal.SIGTERM, exit_cleanup)


# Default config
recently_played_length = 15
required_vote_count = 9
announcements_level = 2
loudness_normalization = 1
console_log = script_dir / "console.log"
blacklisted_users = set()
whitelisted_users = set()
blacklisted_words = set()

default_config_file = r"""
# The length of the recently played list (-1 to make it infinite).
# Files in the recently played list cannot be queued again
recently_played_length=15

# Required votes to skip the currently playing file
required_vote_count=9

# The level of announcements:
# 2 - all announcements, 1 - disables voting announcements, 0 - no announcements
announcements_level=2

# Loudness normalization within track
# 1 - enabled, 0 - disabled
loudness_normalization=1

# Add '-condebug' to TF2's launch parameters.
# Alternatively, add "con_logfile <logfile location>" to TF2's autoexec.cfg,
# e.g. "con_logfile console.log". This will create a console.log file in the tf/ directory
console_log=console.log

# User blacklist:
# Example:
# blacklisted_users=John
# blacklisted_users=pablo.gonzales.2007
# blacklisted_users=Engineer Gaming
blacklisted_users=

# Alternatively, a whitelist:
whitelisted_users=

# Word blacklist (supports regex):
# Example:
# blacklisted_words=dQw4w9WgXcQ
# blacklisted_words=dwDns8x3Jb4
# blacklisted_words=Rick Astley
# blacklisted_words=Around the World
blacklisted_words=
"""


def load_config():
    global recently_played_length
    global required_vote_count
    global announcements_level
    global loudness_normalization
    global console_log
    global text_message_file
    global blacklisted_users
    global whitelisted_users
    global blacklisted_words
    global re_blacklisted_words

    for line in config_file.read_text(encoding="utf-8").splitlines():
        line = line.strip()

        if not line or line.startswith("#") or "=" not in line:
            continue

        key, value = line.split("=", 1)

        key = key.strip()

        # Only update existing variables
        if key not in globals():
            continue

        value = value.strip()

        if not value:
            continue

        # Check whether the global variable is a set
        if isinstance(globals()[key], set):
            globals()[key].add(value)
            continue

        path = Path(value)
        if path.is_absolute() and path.exists():
            value = path
        elif (script_dir / path).exists():
            value = script_dir / path
        elif value.lstrip("-").isdigit():
            value = int(value)
        elif value.lower() in ("true", "false"):
            value = value.lower() == "true"

        globals()[key] = value

    # Update the word blacklist
    re_blacklisted_words = re.compile(
        "|".join(blacklisted_words) if blacklisted_words else r"$^", re.IGNORECASE
    )


config_file = script_dir / "radio.cfg"
queue_dir = script_dir / "queue"
queue_file = queue_dir / "queue.txt"
download_queue_file = queue_dir / "download_queue.txt"
recently_played_file = queue_dir / "recently_played.txt"

queue_dir.mkdir(parents=True, exist_ok=True)

for file in (config_file, queue_dir, download_queue_file, recently_played_file):
    file.touch()

if config_file.exists() and config_file.stat().st_size == 0:
    with open(config_file, "w") as file:
        file.write(default_config_file.lstrip("\n"))

piper_server = "http://127.0.0.1:5000/synthesize"
announcer_process = None
radio_process = None
voting_open = False
vote_list = set()

re_line = re.compile(r"^(\*DEAD\*|\*SPEC\*)?(\(TEAM\))? ?(.+) :   *(.+)")
re_command = re.compile(r"^(?i:(!queue|!skip)) *(.+)?")
re_url = re.compile(
    r"(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)([A-Za-z0-9_-]+)"
)
re_video_id = re.compile(r"\(([A-Za-z0-9_-]+)\)$")
re_blacklisted_words = r"$^"

replacements = [
    (re.compile(r"\([A-Za-z0-9_-]+\)$"), ""),
    (
        re.compile(
            r"[\[\(]( *([0-9]{4}|[48]k|hd|hq|music|official|remastered|audio|video|lyrics|lyric)){1,7}[\]\)] *",
            re.IGNORECASE,
        ),
        "",
    ),
    (re.compile(r"[-_]"), ","),
    (re.compile(r"[^A-Za-z0-9\s'-_,\.]"), ""),
]

if config_file.exists() and config_file.stat().st_size > 0:
    load_config()


def speak_text(text):
    global announcer_process

    if not text:
        return

    with tempfile.NamedTemporaryFile(
        prefix="piper_voice-", suffix=".wav", delete=False
    ) as file:
        audio_file = file.name

    try:
        data = {"text": text, "voice": "en_US-joe-medium", "length_scale": 1}

        post_request = urllib.request.Request(
            piper_server,
            data=json.dumps(data).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )

        with urllib.request.urlopen(post_request) as response, open(
            audio_file, "wb"
        ) as file:
            file.write(response.read())

        # Stop the previous announcement
        if announcer_process and announcer_process.poll() is None:
            announcer_process.terminate()

        announcer_process = subprocess.Popen(
            [
                "paplay",
                "--device=virtual_speaker",
                "--client-name=piper",
                audio_file,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        announcer_process.wait()
        announcer_process = None
    finally:
        Path(audio_file).unlink(missing_ok=True)


def normalize_audio_dynamic(audio_file, codec, sample_rate, channels):
    # Normalization parameters
    bypass = "0"
    target = "-27"
    input_gain = "0"
    phase_l = "0"
    phase_r = "0"
    mono = "0"
    dc_blocker = "0"
    stereo_correct = "0"
    gate_bypass = "1"
    gate_threshold = "-90"
    gate_attack = "1"
    gate_hold = "50"
    gate_release = "430.5"
    eq_bypass = "0"
    eq_highpass_freq = "5"
    eq_tilt_gain = "0"
    eq_side_gain = "1"
    eq_side_freq = "600"
    eq_side_bandwidth = "1"
    leveler_bypass = "0"
    leveler_speed = "20"
    leveler_brake_threshold = "-20"
    leveler_max_plus = "20"
    leveler_max_minus = "20"
    kneecomp_bypass = "0"
    kneecomp_strength = "20"
    kneecomp_threshold = "-4"
    kneecomp_attack = "20"
    kneecomp_release = "340"
    kneecomp_knee = "6"
    kneecomp_link = "60"
    kneecomp_fffb = "50"
    kneecomp_makeup = "0"
    kneecomp_drywet = "50"
    mscomp_bypass = "0"
    low_strength = "10"
    low_threshold = "-3"
    low_attack = "15"
    low_release = "150"
    low_knee = "12"
    low_link = "70"
    low_crossover = "60"
    high_strength = "30"
    high_threshold = "-12"
    high_attack = "8"
    high_release = "30"
    high_knee = "12"
    high_link = "30"
    high_crossover = "8000"
    makeup = "1"
    limiter_bypass = "1"
    limiter_strength = "80"
    limiter_threshold = "6"
    limiter_attack = "3"
    limiter_release = "40"
    limiter_knee = "3"
    limiter_fffb = "50"
    limiter_makeup = "0"
    brickwall_bypass = "0"
    brickwall_ceiling = "-1"
    brickwall_release = "75"

    temp_file = audio_file.parent / f"{audio_file.name}-tmp{audio_file.suffix}"

    # Normalize the file
    subprocess.run(
        [
            "ffmpeg",
            "-hide_banner",
            "-loglevel",
            "error",
            "-i",
            str(audio_file),
            "-filter:a",
            f"ladspa=file=/usr/lib/ladspa/master_me-ladspa.so:plugin=master_me:controls={bypass}|{target}|{input_gain}|{phase_l}|{phase_r}|{mono}|{dc_blocker}|{stereo_correct}|{gate_bypass}|{gate_threshold}|{gate_attack}|{gate_hold}|{gate_release}|{eq_bypass}|{eq_highpass_freq}|{eq_tilt_gain}|{eq_side_gain}|{eq_side_freq}|{eq_side_bandwidth}|{leveler_bypass}|{leveler_speed}|{leveler_brake_threshold}|{leveler_max_plus}|{leveler_max_minus}|{kneecomp_bypass}|{kneecomp_strength}|{kneecomp_threshold}|{kneecomp_attack}|{kneecomp_release}|{kneecomp_knee}|{kneecomp_link}|{kneecomp_fffb}|{kneecomp_makeup}|{kneecomp_drywet}|{mscomp_bypass}|{low_strength}|{low_threshold}|{low_attack}|{low_release}|{low_knee}|{low_link}|{low_crossover}|{high_strength}|{high_threshold}|{high_attack}|{high_release}|{high_knee}|{high_link}|{high_crossover}|{makeup}|{limiter_bypass}|{limiter_strength}|{limiter_threshold}|{limiter_attack}|{limiter_release}|{limiter_knee}|{limiter_fffb}|{limiter_makeup}|{brickwall_bypass}|{brickwall_ceiling}|{brickwall_release}",
            "-acodec",
            codec,
            "-ar",
            str(sample_rate),
            "-ac",
            str(channels),
            "-y",
            str(temp_file),
        ]
    )

    temp_file.replace(audio_file)


def normalize_audio_lufs(audio_file, codec, sample_rate, channels, duration):
    # Normalization parameters
    lufs = -23
    tolerance = -1.0
    loudness_range = 9
    target_peak = -9
    peak_tolerance = 0.3

    temp_file = audio_file.parent / f"{audio_file.name}-tmp{audio_file.suffix}"

    # LUFS normalization cannot be calculated for very short files, use peak normalization instead
    if duration < 0.4:
        # Analyze the file
        analysis_output = subprocess.run(
            [
                "ffmpeg",
                "-hide_banner",
                "-loglevel",
                "info",
                "-i",
                str(audio_file),
                "-filter:a",
                "volumedetect",
                "-f",
                "null",
                "-",
            ],
            capture_output=True,
            text=True,
        ).stderr

        current_peak = float(
            re.search(r"max_volume: +(.+) +dB", analysis_output).group(1)
        )
        gain = target_peak - current_peak

        # Normalize the file
        subprocess.run(
            [
                "ffmpeg",
                "-hide_banner",
                "-loglevel",
                "error",
                "-i",
                str(audio_file),
                "-filter:a",
                f"volume={gain}dB",
                "-acodec",
                codec,
                "-ar",
                str(sample_rate),
                "-ac",
                str(channels),
                "-y",
                str(temp_file),
            ]
        )

        temp_file.replace(audio_file)
    else:
        # Analyze the file
        analysis_output = subprocess.run(
            [
                "ffmpeg",
                "-hide_banner",
                "-loglevel",
                "info",
                "-i",
                str(audio_file),
                "-filter:a",
                (
                    "loudnorm="
                    f"I={lufs}:"
                    f"TP={tolerance}:"
                    f"LRA={loudness_range}:"
                    "print_format=json"
                ),
                "-f",
                "null",
                "-",
            ],
            capture_output=True,
            text=True,
        ).stderr

        file_parameters = json.loads(
            re.search(r"\{[\s\S]*\}", analysis_output).group(0)
        )
        input_i = file_parameters["input_i"]
        input_tp = file_parameters["input_tp"]
        input_lra = file_parameters["input_lra"]
        input_thresh = file_parameters["input_thresh"]

        # Skip silent files
        if input_i != "-inf":
            # Normalize the file
            subprocess.run(
                [
                    "ffmpeg",
                    "-hide_banner",
                    "-loglevel",
                    "error",
                    "-i",
                    str(audio_file),
                    "-filter:a",
                    (
                        "loudnorm="
                        f"I={lufs}:"
                        f"TP={tolerance}:"
                        f"LRA={loudness_range}:"
                        "linear=true:"
                        f"measured_I={input_i}:"
                        f"measured_LRA={input_lra}:"
                        f"measured_tp={input_tp}:"
                        f"measured_thresh={input_thresh}"
                    ),
                    "-acodec",
                    codec,
                    "-ar",
                    str(sample_rate),
                    "-ac",
                    str(channels),
                    "-y",
                    str(temp_file),
                ]
            )

            temp_file.replace(audio_file)


def download_file(video_id, username):
    print(f"{'Downloading:':<25}{video_id}")
    print(f"{'Queued by:':<25}{username}")

    audio_format = "opus"

    # Check if the file has been downloaded already
    matched_files = list(queue_dir.glob(f"* ({video_id}).{audio_format}"))
    if matched_files:
        audio_file = matched_files[0]
        print(f"{'Already downloaded:':<25}{audio_file.stem}")
    else:
        try:
            # Get the video's filename, title and channel
            yt_dlp_output = subprocess.run(
                [
                    "yt-dlp",
                    "--js-runtimes",
                    "deno",
                    "--add-headers",
                    "User-Agent:Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36",
                    "--limit-rate",
                    "500K",
                    "--skip-download",
                    "--no-warnings",
                    "-o",
                    "%(title)s",
                    "--print-json",
                    "--",
                    video_id,
                ],
                capture_output=True,
                text=True,
            )

            video_info = json.loads(yt_dlp_output.stdout)
        except json.JSONDecodeError:
            print(f"\033[31m{'yt-dlp error:':<25}{yt_dlp_output.stderr}\033[0m")
            return

        title = video_info["filename"]
        channel = video_info["channel"]
        audio_file = queue_dir / f"{title} ({video_id}).{audio_format}"

        print(f"{'Title:':<25}{title}")
        print(f"{'Channel:':<25}{channel}")
        print()

        # Remove videos with blacklisted titles
        if re_blacklisted_words.search(title):
            print(f"\033[35m{'Blacklisted title:':<25}{title}\033[0m")
            return

        # Download the file
        subprocess.run(
            [
                "yt-dlp",
                "--js-runtimes",
                "deno",
                "--add-headers",
                "User-Agent:Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36",
                "--limit-rate",
                "500K",
                "--extract-audio",
                "--audio-format",
                audio_format,
                "--match-filter",
                "duration < 1200",
                "--match-filter",
                "live_status != is_live & live_status != is_upcoming",
                "--output",
                f"{queue_dir}/%(title)s ({video_id}).%(ext)s",
                "--no-playlist",
                "--quiet",
                "--",
                video_id,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        # Check if the file has been downloaded successfully
        if not audio_file.exists():
            print(f"{'Video unavailable:':<25}{title}")
            return

        # Get codec, sample rate, channel count and duration
        ffprobe_output = subprocess.run(
            [
                "ffprobe",
                "-hide_banner",
                "-v",
                "error",
                "-select_streams",
                "a:0",
                "-show_entries",
                "stream=codec_name,sample_rate,channels",
                "-show_entries",
                "format=duration",
                "-of",
                "json",
                str(audio_file),
            ],
            capture_output=True,
            text=True,
        ).stdout

        file_info = json.loads(ffprobe_output)
        codec = file_info["streams"][0].get("codec_name")
        sample_rate = file_info["streams"][0].get("sample_rate")
        channels = file_info["streams"][0].get("channels")
        duration = float(file_info["format"].get("duration"))

        if codec == "opus":
            codec = "libopus"
        if codec == "vorbis":
            codec = "libvorbis"

        if loudness_normalization == 1:
            normalize_audio_dynamic(audio_file, codec, sample_rate, channels)
        else:
            normalize_audio_lufs(audio_file, codec, sample_rate, channels, duration)

        print(f"{'Downloaded:':<25}{audio_file.stem}")

    return audio_file


def download_queue():
    # Get the next file from the download queue file
    with open(download_queue_file, "r+") as file:
        line = next((line.strip() for line in file if line.strip()), None)

        if not line:
            return

        # Remove the current file from the download queue file
        rest = file.read()
        file.seek(0)
        file.write(rest)
        file.truncate()

    video_id, username = line.split("\t", 1)
    audio_file = download_file(video_id, username)

    # Check if the file is queued already
    queued_files = queue_file.read_text().splitlines()
    recently_played_files = recently_played_file.read_text().splitlines()

    # Check if the file has been downloaded
    if not audio_file:
        print(f"\033[35m{'Failed to download:':<25}{video_id}\033[0m")
    elif str(audio_file.name) in queued_files:
        print(f"\033[35m{'Already in the queue:':<25}{audio_file.stem}\033[0m")
    # Check if the file has been recently played
    elif str(audio_file.name) in recently_played_files:
        print(f"\033[35m{'File recently played:':<25}{audio_file.stem}\033[0m")
    else:
        # Queue the file
        with open(queue_file, "a") as file:
            file.write(f"{audio_file.name}\n")
        print(f"\033[35m{'Queued:':<25}{audio_file.stem}\033[0m")

        # Add the file to the recently played files list
        recently_played_files.append(str(audio_file.name))

        if recently_played_length == 0:
            recently_played_files = []
        elif recently_played_length > 0:
            recently_played_files = recently_played_files[-recently_played_length:]

        recently_played_file.write_text(
            "\n".join(str(path) for path in recently_played_files) + "\n"
        )


def play_queue():
    global radio_process
    global voting_open

    # Get the next file from the queue file
    with open(queue_file, "r+") as file:
        audio_file = next((line.strip() for line in file if line.strip()), None)

        if not audio_file:
            return

        # Remove the current file from the queue file
        rest = file.read()
        file.seek(0)
        file.write(rest)
        file.truncate()

    audio_file = Path(audio_file)
    # Convert relative paths to absolute ones
    if not audio_file.is_absolute():
        audio_file = queue_dir / audio_file

    if audio_file.is_file():
        if config_file.is_file() and config_file.stat().st_size > 0:
            load_config()

        print(f"\033[33m{'Now playing:':<25}{audio_file.stem}\033[0m")

        if announcements_level >= 1:
            clean_title = audio_file.stem
            for pattern, replacement in replacements:
                clean_title = pattern.sub(replacement, clean_title)

            speak_text(f"Now playing: {clean_title}.")

        # Clear votes
        vote_list.clear()

        # Play the file
        voting_open = True

        radio_process = subprocess.Popen(
            [
                "paplay",
                "--device=virtual_speaker",
                "--client-name=radio",
                str(audio_file),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        radio_process.wait()

        voting_open = False

        radio_process = None
    else:
        print(f"\033[36m{'File not found:':<25}{audio_file}\033[0m")


def skip_current():
    global radio_process

    if radio_process and radio_process.poll() is None:
        radio_process.terminate()
        radio_process = None


def start_download_queue():
    last_mtime = download_queue_file.stat().st_mtime

    while True:
        while download_queue_file.is_file() and download_queue_file.stat().st_size > 0:
            download_queue()

        while True:
            time.sleep(0.1)
            new_mtime = download_queue_file.stat().st_mtime
            if new_mtime != last_mtime:
                last_mtime = new_mtime
                break


def start_queue():
    last_mtime = queue_file.stat().st_mtime

    while True:
        while queue_file.is_file() and queue_file.stat().st_size > 0:
            play_queue()

        print(f"\033[36m{'Queue:':<25}{'No more files in the queue'}\033[0m")

        while True:
            time.sleep(0.1)
            new_mtime = queue_file.stat().st_mtime
            if new_mtime != last_mtime:
                last_mtime = new_mtime
                break


# Start the downloader in the background
Thread(
    target=start_download_queue,
    daemon=True,
).start()

# Start the audio player in the background
Thread(
    target=start_queue,
    daemon=True,
).start()


with open(console_log, "r", encoding="utf-8", errors="ignore") as log:
    # Jump to the end of the file
    log.seek(0, 2)

    # Continuously read the last line of the log as it is updated
    while True:
        line = log.readline()
        if not line:
            time.sleep(0.1)
            continue

        # Remove the trailing newline
        line = line.rstrip("\n")

        # Search for lines containing a message
        matched_line = re_line.match(line)
        if not matched_line:
            continue

        # Extract the username and the message
        username = matched_line.group(3)
        message = matched_line.group(4)

        # Remove messages from blacklisted players
        if username in blacklisted_users:
            continue

        # Keep messages only from whitelisted players
        if whitelisted_users and username not in whitelisted_users:
            continue

        # Remove messages with blacklisted words
        if re_blacklisted_words.search(message):
            continue

        # Search for messages containing a command
        matched_command = re_command.match(message)
        if not matched_command:
            continue

        # Extract the command and its argument
        command_name = matched_command.group(1).lower()
        command_text = matched_command.group(2)

        if command_name == "!queue" and command_text:
            # Check if the video ID is valid
            matched_video_url = re_url.match(command_text)
            if not matched_video_url:
                continue

            video_id = matched_video_url.group(4)

            with open(download_queue_file, "a") as file:
                file.write(f"{video_id}\t{username}\n")
        # Vote to skip the currently playing file
        elif command_name == "!skip" and voting_open:
            # Check if the user has not voted yet
            if username not in vote_list:
                vote_list.add(username)

                remaining_vote_count = required_vote_count - len(vote_list)

                print(
                    f"\033[34m{'Voted to skip:':<25}"
                    f"{f'{required_vote_count - remaining_vote_count}/{required_vote_count}':<10}"
                    f"{username}\033[0m"
                )

                if remaining_vote_count > 1:
                    if announcements_level == 2:
                        Thread(
                            target=speak_text,
                            args=(f"{remaining_vote_count} votes remaining.",),
                            daemon=True,
                        ).start()
                elif remaining_vote_count == 1:
                    if announcements_level == 2:
                        Thread(
                            target=speak_text,
                            args=("1 vote remaining.",),
                            daemon=True,
                        ).start()
                # Skip the currently playing file if the required number of skip votes has been reached
                else:
                    print(f"\033[36m{'Queue:':<25}{'Skipping the file'}\033[0m")

                    if announcements_level == 2:
                        Thread(
                            target=speak_text,
                            args=("Skipping the file.",),
                            daemon=True,
                        ).start()

                    skip_current()
