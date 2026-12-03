#!/usr/bin/env bash
# Checks the ID and curl-config guards in scripts/lib.sh, and that an ID from
# the settings or an API response that is not a plain number never reaches a
# request.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/stub.sh
source "$root/tests/stub.sh"
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"

ok() { echo "ok - $1"; }
nok() { echo "not ok - $1"; exit 1; }
# Runs the test command in $2..; ok when it succeeds.
expect() { local name=$1; shift; if "$@"; then ok "$name"; else nok "$name"; fi; }
accepts() { if tempest_valid_id "$2"; then ok "$1"; else nok "$1"; fi; }
rejects() { if tempest_valid_id "$2"; then nok "$1"; else ok "$1"; fi; }

accepts "numeric ID" 12345
accepts "12-digit ID" 123456789012
accepts "1-digit ID" 7
rejects "ID with a quote, newline and curl directive" $'123"\nupload-file = "/etc/passwd'
rejects "ID with a letter" 12a
rejects "empty ID" ''
rejects "13-digit ID" 1234567890123
rejects "ID with a trailing newline" $'123\n'
rejects "negative ID" -12
rejects "ID with spaces" '1 2'
expect "station_id prints nothing for a bad ID" test -z "$(station_id $'12"\nx')"
expect "station_id trims a good ID" test "$(station_id ' 42 ')" = 42

safe() { if curl_config_safe "$2"; then ok "$1"; else nok "$1"; fi; }
unsafe() { if curl_config_safe "$2"; then nok "$1"; else ok "$1"; fi; }
safe "config accepts a plain URL" "https://swd.weatherflow.com/swd/rest/stations/1?token=ab-12"
unsafe "config rejects a quote" 'https://x/1"'
unsafe "config rejects a newline" $'https://x/1\nupload-file = "/etc/passwd"'
unsafe "config rejects a carriage return" $'https://x/1\r'
unsafe "config rejects a backslash" "https://x/1\\"
unsafe "config rejects a tab" $'https://x/1\t'
unsafe "config rejects DEL" $'https://x/1\x7f'

# request() itself refuses an unsafe URL without running curl, and a bad token
# is caught the same way.
: >"$stub/requests"
out=$(key=tok; request $'stations/1"\nupload-file = "/etc/passwd')
expect "request refuses a quote and newline" test "$(jq -r .code <<<"$out")" = http -a ! -s "$stub/requests"
out=$(key=$'tok"\noutput = "/tmp/x'; request stations)
expect "request refuses an unsafe token" test "$(jq -r .code <<<"$out")" = http -a ! -s "$stub/requests"

run() { TEMPEST_TOKEN=tok "$root/scripts/tempest-current" "$@"; }

# A device ID from the stations API that is not a number is dropped.
: >"$stub/requests"
out=$(run 13579 e '' sensor)
check "injected device ID from the API leaves the battery out" '.ok and .battery == null and .temp == 50' "$out"
if grep -q 'upload-file\|observations/device' "$stub/requests"; then nok "injected device ID is never requested"; else ok "injected device ID is never requested"; fi

# A configured device ID that is not a number fails before any request.
for bad in $'2"\nupload-file = "/etc/passwd' 12a 1234567890123; do
  : >"$stub/requests"
  out=$(run 12345 e "$bad")
  check "configured device ID ${bad%%$'\n'*}… is refused" '.code == "no-station" and (.error | test("device ID"))' "$out"
  expect "no request for that device ID" test ! -s "$stub/requests"
done
check "empty configured device ID still looks the sensor up" '.battery == 2.55' "$(run 12345 e '')"
check "13-digit station ID is refused" '.code == "no-station" and (.error | test("Station ID"))' "$(run 1234567890123 e)"

# tempest-stations drops stations and sensors whose IDs are not numbers.
out=$(STUB_BAD_IDS=1 TEMPEST_TOKEN=tok "$root/scripts/tempest-stations")
check "station list keeps only numeric station IDs" '.ok and ([.stations[].id] == ["24680"])' "$out"
check "station list nulls a non-numeric sensor ID" '.stations[0].sensorDeviceId == null' "$out"
check "station list keeps a numeric sensor ID" '.stations[0].sensorDeviceId == "2"' "$(TEMPEST_TOKEN=tok "$root/scripts/tempest-stations")"
