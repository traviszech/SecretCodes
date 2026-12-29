#!/usr/bin/env bash
# Regression: an ADB subprocess must not consume the package-list loop's stdin.
set -eu
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
script=${1:-"$(cd -- "$(dirname -- "$0")/.." && pwd)/secretCodes.sh"}
cat > "$root/adb" <<'MOCK'
#!/usr/bin/env bash
if [ "$1" = devices ]; then
    printf 'List of devices attached\n127.0.0.1:12345\tdevice\n'
    exit 0
fi
[ "$1" = -s ] || exit 1
shift 2
case "$*" in
    'shell getprop '*) printf 'mock\n' ;;
    'shell pm list packages -s -f')
        if [ "${MOCK_EMPTY:-0}" != 1 ]; then
            printf 'package:/a.apk=com.example.first\npackage:/b.apk=com.example.second\npackage:/c.apk=com.example.third\n'
        fi ;;
    'shell pm dump com.example.first')
        # Reproduce ADB shell forwarding stdin to the connected device.
        cat >/dev/null
        printf '  Action: "android.intent.action.VIEW"\n  Scheme: "https"\n  Authority: "111": -1\n' ;;
    'shell pm dump com.example.second')
        cat >/dev/null
        printf '  Action: "android.telephony.action.SECRET_CODE"\n  Scheme: "android_secret_code"\n  Authority: "0123": -1\n' ;;
    'shell pm dump com.example.third')
        cat >/dev/null
        printf '  Action: "android.telephony.action.SECRET_CODE"\n  Scheme: "android_secret_code"\n  Authority: "0456": -1\n' ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$root/adb"
export PATH="$root:$PATH"
output=$(bash "$script" -wireless --csv --output-dir "$root/export")
csv=$(find "$root/export" -name 'Secret_Codes_*.csv' -type f)
grep -q '"com.example.second","0123","android_secret_code"' "$csv"
grep -q '"com.example.third","0456","android_secret_code"' "$csv"
! grep -q '"111"' "$csv"
test "$(wc -l < "$csv")" -eq 3
printf '%s\n' "$output" | grep -q '3 system packages scanned; 2 package/code records exported'
# Prevent falsely successful empty exports when the package listing is missing.
if MOCK_EMPTY=1 bash "$script" -wireless --csv --output-dir "$root/empty" >/dev/null 2>&1; then
    echo 'Expected empty package list to fail.' >&2
    exit 1
fi
test -z "$(find "$root/empty" -type f -name 'Secret_Codes_*.csv')"
echo 'PASS: ADB stdin isolation, complete package scan, scheme filtering, and empty package-list handling.'
