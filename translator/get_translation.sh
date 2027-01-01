#!/usr/bin/bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


translation_server="http://127.0.0.1:5001/translate"
detection_server="http://127.0.0.1:5001/detect"

declare -A supported_languages=(
    ["da"]=1
    ["de"]=1
    ["es"]=1
    ["fi"]=1
    ["fr"]=1
    ["hu"]=1
    ["it"]=1
    ["ja"]=1
    ["ko"]=1
    ["nb"]=1
    ["nl"]=1
    ["pl"]=1
    ["pt"]=1
    ["ro"]=1
    ["ru"]=1
    ["sv"]=1
    ["tr"]=1
    ["uk"]=1
    ["zh-Hans"]=1
    ["zh-Hant"]=1
)

declare -A language_codes=(
    ["af"]="Afrikaans"
    ["ar"]="Arabic"
    ["az"]="Azerbaijani"
    ["bg"]="Bulgarian"
    ["bn"]="Bengali"
    ["ca"]="Catalan"
    ["cs"]="Czech"
    ["cy"]="Welsh"
    ["da"]="Danish"
    ["de"]="German"
    ["el"]="Greek"
    ["en"]="English"
    ["eo"]="Esperanto"
    ["es"]="Spanish"
    ["et"]="Estonian"
    ["eu"]="Basque"
    ["fa"]="Persian"
    ["fi"]="Finnish"
    ["fr"]="French"
    ["ga"]="Irish"
    ["gl"]="Galician"
    ["gu"]="Gujarati"
    ["he"]="Hebrew"
    ["hi"]="Hindi"
    ["hr"]="Croatian"
    ["hu"]="Hungarian"
    ["id"]="Indonesian"
    ["it"]="Italian"
    ["ja"]="Japanese"
    ["kab"]="Kabyle"
    ["kk"]="Kazakh"
    ["kn"]="Kannada"
    ["ko"]="Korean"
    ["ky"]="Kyrgyz"
    ["lt"]="Lithuanian"
    ["lv"]="Latvian"
    ["mk"]="Macedonian"
    ["ml"]="Malayalam"
    ["mr"]="Marathi"
    ["ms"]="Malay"
    ["nb"]="Norwegian"
    ["ne"]="Nepali"
    ["nl"]="Dutch"
    ["no"]="Norwegian"
    ["oc"]="Occitan"
    ["pa"]="Punjabi"
    ["pb"]="Portuguese (Brazil)"
    ["pl"]="Polish"
    ["pt"]="Portuguese"
    ["ro"]="Romanian"
    ["ru"]="Russian"
    ["sk"]="Slovak"
    ["sl"]="Slovenian"
    ["so"]="Somali"
    ["sq"]="Albanian"
    ["sr"]="Serbian"
    ["sv"]="Swedish"
    ["sw"]="Swahili"
    ["ta"]="Tamil"
    ["te"]="Telugu"
    ["th"]="Thai"
    ["tl"]="Tagalog"
    ["tr"]="Turkish"
    ["uk"]="Ukrainian"
    ["ur"]="Urdu"
    ["vi"]="Vietnamese"
    ["zh"]="Chinese"
    ["zh-Hans"]="Chinese (Simplified)"
    ["zh-Hant"]="Chinese (Traditional)"
    ["zh-cn"]="Chinese (Simplified)"
    ["zh-tw"]="Chinese (Traditional)"
)


translate() {
    text="$1"
    [[ -z "$text" ]] && return

    # Language detection
    data="$(
cat <<EOF
{
    "text": "$text",
}
EOF
)"

    IFS=$'\t' read language < <(
        curl -X POST "$detection_server" -H "Content-Type: application/json" --data "$data" \
            --silent --show-error |
        jq -r '[.language] | @tsv'
    )

    if [[ "$language" == "en" ]] || [[ ! -v 'supported_languages[$language]' ]]; then
        return
    fi

    if [[ -v 'language_codes[$language]' ]]; then
        language="${language_codes[$language]}"
    fi

    # Translation
    data="$(
cat <<EOF
{
    "from": "auto",
    "to": "en",
    "text": "$text",
    "html": "false"
}
EOF
)"

    IFS=$'\t' read translation < <(
        curl -X POST "$translation_server" -H "Content-Type: application/json" --data "$data" \
            --silent --show-error |
        jq -r '[.result] | @tsv'
    )

    printf "%s\n%s\n%s\n%s\n" "$text" "[$language]" "$translation" "====================" >&2

    "${script_dir}/get_piper_voice.sh" "$translation"
}


# Determine mode
if [[ -n "$1" ]]; then
    # Command-line mode
    translate "$*"
elif ! tty -s; then
    # Streaming mode
    while IFS= read -r line; do
        translate "$line" &
    done
else
    echo "Usage:"
    echo "  $0 \"Your text here\"     # Translate a single line"
    echo "  echo 'text' | $0          # Translate from a pipe"
    exit 1
fi
