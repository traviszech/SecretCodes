#!/bin/bash

# -----------------------------------------------------------
# Android Secret Dialer Code Extraction Tool
# Supports: --csv | --json | --quiet | --output-dir DIR | -wireless [HOST:PORT]
# -----------------------------------------------------------

# ---------------- Defaults ----------------
EXPORT_MODE="text"   # text | csv | json
QUIET=0
WIRELESS=0
WIRELESS_ENDPOINT=""
OUTPUT_DIR="."

# ---------------- Colors ----------------
RED='\033[1;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[1;36m'
WHITE='\033[1;37m'
RESET='\033[0m'

# ---------------- Banner (Help) ----------------
banner() {
    color_code=$GREEN

    echo -e "${color_code}"
    cat << "EOF"
 ⠀⠀⠀⠀⢀⣀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣀⡀⠀⠀⠀⠀
 ⠀⠀⠀⠀⠀⠙⢷⣤⣤⣴⣶⣶⣦⣤⣤⡾⠋⠀⠀⠀⠀⠀
 ⠀⠀⠀⠀⠀⣴⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣦⠀⠀⠀⠀⠀
 ⠀⠀⠀⠀⣼⣿⣿⣉⣹⣿⣿⣿⣿⣏⣉⣿⣿⣧⠀⠀⠀⠀
 ⠀⠀⠀⢸⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⡇⠀⠀⠀
 ⣠⣄⠀⢠⣤⣤⣤⣤⣤⣤⣤⣤⣤⣤⣤⣤⣤⣤⡄⠀⣠⣄
 ⣿⣿⡇⢸⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⡇⢸⣿⣿
 ⣿⣿⡇⢸ Secret Codes ⡇⢸⣿⣿
 ⣿⣿⡇⢸⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⡇⢸⣿⣿
 ⣿⣿⡇⢸⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⡇⢸⣿⣿
 ⠻⠟⠁⢸⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⡇⠈⠻⠟
 ⠀⠀⠀⠀⠉⠉⣿⣿⣿⡏⠉⠉⢹⣿⣿⣿⠉⠉⠀⠀⠀⠀
 ⠀⠀⠀⠀⠀⠀⣿⣿⣿⡇⠀⠀⢸⣿⣿⣿⠀⠀⠀⠀⠀⠀
 ⠀⠀⠀⠀⠀⠀⣿⣿⣿⡇⠀⠀⢸⣿⣿⣿⠀⠀⠀⠀⠀⠀
 ⠀⠀⠀⠀⠀⠀⠈⠉⠉⠀⠀⠀⠀⠉⠉⠁⠀
EOF
    echo -e "${RESET}"
}

# ---------------- Help Menu ----------------
show_help() {
    banner
    echo -e "${WHITE}
Usage:
  $(basename "$0") [OPTIONS]

Options:
  --csv        Export results to CSV format
  --json       Export results to JSON format
  --quiet      Suppress normal console output
  --output-dir DIR  Save the export in DIR (default: current directory)
  -wireless, --wireless [HOST:PORT]
               Use an authorized wireless ADB device.
               Optionally connect to a specific host and debugging port.
  --help       Show this help menu and exit

Examples:
  $(basename "$0") --csv
  $(basename "$0") --json --quiet
  $(basename "$0") --csv --output-dir ~/storage/downloads
  $(basename "$0") -wireless
  $(basename "$0") -wireless 192.168.1.50:37123 --csv${RESET}"
}

# ---------------- Parse Args ----------------
while [ "$#" -gt 0 ]; do
    case "$1" in
        --csv)      EXPORT_MODE="csv" ;;
        --json)     EXPORT_MODE="json" ;;
        --quiet)    QUIET=1 ;;
        --output-dir)
            if [ "$#" -lt 2 ] || [ -z "$2" ] || [[ "$2" == -* ]]; then
                echo "--output-dir requires a directory path." >&2
                exit 1
            fi
            OUTPUT_DIR="$2"
            shift
            ;;
        -wireless|--wireless)
            WIRELESS=1
            if [ "$#" -gt 1 ] && [[ "$2" != -* ]]; then
                WIRELESS_ENDPOINT="$2"
                shift
            fi
            ;;
        --help)
            show_help
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
    shift
done

# ---------------- Error handling ----------------
fail() {
    printf '%s\n' "$*" >&2
    exit 1
}
set -o pipefail
temp_file=""
cleanup() {
    [ -z "$temp_file" ] || rm -f -- "$temp_file"
}
trap cleanup EXIT
trap 'fail "Interrupted by user."' INT TERM

# ---------------- Pre-flight Checks ----------------
command -v adb >/dev/null 2>&1 || {
    echo -e "${RED}ADB not found in PATH${RESET}"
    exit 1
}

# Pairing must be completed separately on Android 11+ before connecting.
if [ -n "$WIRELESS_ENDPOINT" ]; then
    if ! [[ "$WIRELESS_ENDPOINT" =~ ^([[:alnum:]][[:alnum:]_.-]*|\[[[:alnum:]:.%_-]+\]):[0-9]{1,5}$ ]]; then
        echo -e "${RED}Invalid wireless endpoint. Use HOST:PORT (or [IPv6]:PORT).${RESET}" >&2
        exit 1
    fi
    port=${WIRELESS_ENDPOINT##*:}
    if (( 10#$port < 1 || 10#$port > 65535 )); then
        fail "Invalid wireless port; use 1–65535."
    fi
    if ! connect_result=$(adb connect "$WIRELESS_ENDPOINT" 2>&1); then
        echo -e "${RED}Wireless ADB connection failed: $connect_result${RESET}" >&2
        exit 1
    fi
fi

# Select authorized, online devices. Wireless transports use a host:port
# serial or an Android wireless-debugging mDNS service name.
if ! device_list=$(adb devices); then
    echo -e "${RED}Unable to list ADB devices.${RESET}" >&2
    exit 1
fi

devices=()
while read -r serial state _; do
    state=${state%$'\r'}
    [ "$state" = "device" ] || continue
    if [ "$WIRELESS" -eq 1 ]; then
        if [ -n "$WIRELESS_ENDPOINT" ]; then
            [ "$serial" = "$WIRELESS_ENDPOINT" ] || continue
        elif ! [[ "$serial" =~ :[0-9]+$ || "$serial" == *._adb-tls-connect._tcp || "$serial" == *._adb-tls-connect._tcp. ]]; then
            continue
        fi
    fi
    devices+=("$serial")
done <<< "$device_list"

if [ "$WIRELESS" -eq 1 ] && [ "${#devices[@]}" -ne 1 ]; then
    echo -e "${RED}Expected exactly one authorized wireless ADB device, found: ${#devices[@]}${RESET}" >&2
    if [ -n "$WIRELESS_ENDPOINT" ]; then
        echo "$connect_result" >&2
    fi
    echo "Enable Wireless debugging, pair if required, and connect using -wireless HOST:PORT." >&2
    adb devices -l >&2
    exit 1
elif [ "${#devices[@]}" -ne 1 ]; then
    echo -e "${RED}Expected exactly one connected device, found: ${#devices[@]}${RESET}" >&2
    exit 1
fi

ADB_SERIAL="${devices[0]}"

# Pin every device command to the selected target, even with USB attached.
adb_target() {
    # ADB shell can read from stdin; do not let it consume the package loop.
    adb -s "$ADB_SERIAL" "$@" < /dev/null
}

# ---------------- Timestamp & Output ----------------
mkdir -p -- "$OUTPUT_DIR" || fail "Unable to create output directory: $OUTPUT_DIR"
output_dir=$(cd -- "$OUTPUT_DIR" && pwd -P) || fail "Unable to resolve output directory: $OUTPUT_DIR"
timestamp=$(date +'%Y-%m-%d_%H-%M-%S') || fail "Unable to generate export timestamp."
case "$EXPORT_MODE" in
    csv)  ext=csv ;;
    json) ext=json ;;
    *)    ext=txt ;;
esac
output_file="$output_dir/Secret_Codes_$timestamp.$ext"
if [ -e "$output_file" ] || [ -L "$output_file" ]; then
    output_file="$output_dir/Secret_Codes_${timestamp}_$$.$ext"
fi
temp_file=$(mktemp "$output_dir/.Secret_Codes_$timestamp.XXXXXX") || fail "Cannot write to output directory: $output_dir"

# ---------------- Device Info ----------------
man=$(adb_target shell getprop ro.product.manufacturer) || fail "Manufacturer query failed."
model=$(adb_target shell getprop ro.product.model) || fail "Model query failed."
os_ver=$(adb_target shell getprop ro.build.version.release) || fail "Android version query failed."
man=${man%$'\r'}
model=${model%$'\r'}
os_ver=${os_ver%$'\r'}

# ---------------- Banner ----------------
show_banner() {
    [ "$QUIET" -eq 1 ] && return
    echo -e "${WHITE}============================================================${RESET}"
    echo -e "${CYAN}      ANDROID SECRET DIALER CODE EXTRACTION TOOL${RESET}"
    echo -e "${WHITE}============================================================${RESET}"
    echo -e "${WHITE} Manufacturer: ${CYAN}${man}${RESET}"
    echo -e "${WHITE} Model:        ${CYAN}${model}${RESET}"
    echo -e "${WHITE} OS Version:   ${CYAN}${os_ver}${RESET}"
    echo -e "${WHITE} ADB Device:   ${CYAN}${ADB_SERIAL}${RESET}"
    echo -e "${WHITE} Output File:  ${CYAN}${output_file}${RESET}"
    echo -e "${WHITE} Mode:         ${CYAN}${EXPORT_MODE}${RESET}"
    echo -e "${WHITE}============================================================${RESET}"
    echo
}

# ---------------- Serialize export ----------------
csv_quote() {
    local value=$1
    value=${value//\"/\"\"}
    printf '"%s"' "$value"
}

# Escape JSON strings (including ASCII control characters) without requiring Python.
json_quote() {
    local value=$1 ch escaped i
    local LC_ALL=C
    printf '"'
    for ((i=0; i<${#value}; i++)); do
        ch=${value:i:1}
        case "$ch" in
            '"') printf '\\"' ;;
            '\') printf '\\\\' ;;
            [[:cntrl:]])
                printf -v escaped '\\u%04x' "'$ch"
                printf '%s' "$escaped"
                ;;
            *) printf '%s' "$ch" ;;
        esac
    done
    printf '"'
}

init_output() {
    case "$EXPORT_MODE" in
        csv) printf '%s\n' 'manufacturer,model,os_version,package,secret_code,scheme' ;;
        json)
            printf '{\n  "manufacturer": %s,\n  "model": %s,\n  "os_version": %s,\n  "generated_at": %s,\n  "results": [\n' \
                "$(json_quote "$man")" "$(json_quote "$model")" \
                "$(json_quote "$os_ver")" "$(json_quote "$timestamp")"
            ;;
        *) : ;;
    esac
}

# ---------------- Scheme-scoped parser ----------------
# AOSP prints action/category/scheme/authority fields in each IntentFilter
# block at the same indentation. Clear state at every new block, action,
# unknown line, indentation change or scheme list following authorities.
# Only literal authorities for the secret-code scheme are emitted.
extract_codes() {
    awk '
    function reset() { secret=0; seen_authority=0; depth=-1 }
    BEGIN { reset() }
    {
        sub(/\r$/, "")
        match($0, /^[ \t]*/)
        indent=RLENGTH
        line=substr($0, indent+1)
        if (indent != depth) { reset(); depth=indent }
        if (line ~ /^Action: "/) { reset(); depth=indent; next }
        if (line ~ /^Scheme: "/) {
            if (seen_authority) { reset(); depth=indent }
            if (line ~ /^Scheme: "android_secret_code"[ \t]*$/) secret=1
            next
        }
        if (line ~ /^Authority: "/) {
            seen_authority=1
            if (secret && line ~ /^Authority: "[A-Za-z0-9][A-Za-z0-9._-]*":[ \t]*-1[ \t]*$/) {
                split(line, parts, "\"")
                print parts[2]
            }
            next
        }
        if (line ~ /^(Category|Ssp|Path|Type|StaticType|MimeGroup): /) next
        reset()
    }' | LC_ALL=C sort -u
}

# ---------------- Secret Code Dump ----------------
record_count=0
package_count=0
failed_packages=0

write_record() {
    local pkg=$1 code=$2
    case "$EXPORT_MODE" in
        csv)
            printf '%s,%s,%s,%s,%s,%s\n' \
                "$(csv_quote "$man")" "$(csv_quote "$model")" "$(csv_quote "$os_ver")" \
                "$(csv_quote "$pkg")" "$(csv_quote "$code")" '"android_secret_code"'
            ;;
        json)
            if [ "$record_count" -gt 0 ]; then printf ',\n' || return 1; fi
            printf '    {"package": %s, "secret_code": %s, "scheme": "android_secret_code"}' \
                "$(json_quote "$pkg")" "$(json_quote "$code")"
            ;;
        text) printf '  %s\n' "$code" ;;
    esac
}

android_secret_code_dump() {
    local package_list pkg line dump codes code state
    package_list=$(adb_target shell pm list packages -s -f) || fail "System package listing failed."
    # Some ADB versions return CRLF. Validate names before supplying them to adb.
    while IFS= read -r line; do
        line=${line%$'\r'}
        [[ "$line" == package:*"="* ]] || continue
        pkg=${line##*=}
        [[ "$pkg" =~ ^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$ ]] || continue
        package_count=$((package_count+1))
        if [ "$QUIET" -ne 1 ]; then printf '%s\n' "$pkg"; fi
        if ! dump=$(adb_target shell pm dump "$pkg" 2>/dev/null); then
            state=$(adb_target get-state 2>/dev/null) || fail "ADB device disconnected while scanning."
            [ "${state%$'\r'}" = device ] || fail "ADB device disconnected while scanning."
            printf 'Warning: unable to dump %s; skipping.\n' "$pkg" >&2
            failed_packages=$((failed_packages+1))
            continue
        fi
        codes=$(printf '%s\n' "$dump" | extract_codes) || fail "Could not parse package dump: $pkg"
        [ -n "$codes" ] || continue
        if [ "$EXPORT_MODE" = text ]; then
            printf '%s\n' "$pkg" >> "$temp_file" || fail "Export write failed."
        fi
        while IFS= read -r code; do
            [ -n "$code" ] || continue
            write_record "$pkg" "$code" >> "$temp_file" || fail "Export write failed."
            record_count=$((record_count+1))
            if [ "$EXPORT_MODE" = text ] && [ "$QUIET" -ne 1 ]; then
                printf '  %s\n' "$code"
            fi
        done <<< "$codes"
        if [ "$EXPORT_MODE" = text ]; then
            printf '\n' >> "$temp_file" || fail "Export write failed."
        fi
    done <<< "$package_list"
    [ "$package_count" -gt 0 ] || fail "No valid system packages returned by ADB; export aborted."
}

# ---------------- Run ----------------
show_banner
init_output > "$temp_file" || fail "Unable to initialize export."
if [ "$QUIET" -ne 1 ]; then printf 'Extracting scheme-matched Android secret-code candidates...\n'; fi
android_secret_code_dump
if [ "$EXPORT_MODE" = json ]; then
    printf '\n  ]\n}\n' >> "$temp_file" || fail "Unable to finalize JSON export."
fi
# Move only completed exports into place, and never overwrite an existing file.
mv -n -- "$temp_file" "$output_file" || fail "Unable to finalize output: $output_file"
[ ! -e "$temp_file" ] && [ -f "$output_file" ] || fail "Export already exists or could not be verified: $output_file"
temp_file=""
if [ "$QUIET" -ne 1 ]; then
    printf '\n%s system packages scanned; %s package/code records exported to: %s\n' "$package_count" "$record_count" "$output_file"
fi
if [ "$failed_packages" -gt 0 ]; then
    printf 'Partial export: %s package dump(s) failed. Output: %s\n' "$failed_packages" "$output_file" >&2
    exit 2
fi
exit 0
