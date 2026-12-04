#!/usr/bin/env bash
# Checks that requests carrying the token ignore curl's default config, and
# that station data (with its precise location) never reaches jq's argv.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
real_curl=$(command -v curl)
real_jq=$(command -v jq)
# shellcheck source=tests/stub.sh
source "$root/tests/stub.sh"

ok() { echo "ok - $1"; }
nok() { echo "not ok - $1"; exit 1; }

# A jq on $PATH that logs its arguments, one call per line, then runs the
# real jq.
cat >"$stub/jq" <<WRAP
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$stub/jq-args"
exec "$real_jq" "\$@"
WRAP
chmod +x "$stub/jq"

run() { TEMPEST_TOKEN=tok "$root/scripts/tempest-current" "$@"; }

# The markers are values only the stubbed responses hold: the neighborhood,
# longitude, time zone and a sensor pressure reading.
# Every reading path: corrected (11111), sensor fallback with the device's
# obs (66666) and the estimate built from the station record (44444).
for args in "11111 e" "12345 e" "66666 m" "44444 e" "33333 e"; do
  : >"$stub/args"
  : >"$stub/jq-args"
  # shellcheck disable=SC2086
  out=$(run $args)
  check "station ${args% *} reads" '.ok' "$out"
  if grep -qv '^-q ' "$stub/args"; then nok "station ${args% *}: curl gets -q first"; else ok "station ${args% *}: curl gets -q first"; fi
  if grep -q 'Cedar Hollow\|-110\.2\|America/Chicago\|988\.6' "$stub/jq-args"; then
    nok "station ${args% *}: no station data in jq's argv"
  else
    ok "station ${args% *}: no station data in jq's argv"
  fi
done

# curl really does skip ~/.curlrc with -q as the first argument: a curlrc
# that turns on tracing leaves no trace file behind.
home=$(mktemp -d)
printf 'hello\n' >"$home/page"
printf 'trace-ascii = "%s/trace"\n' "$home" >"$home/.curlrc"
CURL_HOME=$home HOME=$home "$real_curl" -s "file://$home/page" >/dev/null
[[ -e $home/trace ]] || { rm -rf "$home"; nok "the test curlrc is read without -q"; }
rm -f "$home/trace"
CURL_HOME=$home HOME=$home "$real_curl" -q -s "file://$home/page" >/dev/null
if [[ -e $home/trace ]]; then rm -rf "$home"; nok "curl -q ignores ~/.curlrc"; fi
rm -rf "$home"
ok "curl -q ignores ~/.curlrc"
