#!/usr/bin/env bash
# Scans each target with the PQC Scan API and fails if one is below PQ_FAIL_UNDER.
# Exit codes: 0 all passed, 1 a check couldn't run, 2 a site is below the level.
set -uo pipefail

server=${PQ_SERVER:-https://pqscan.fastcast.dev}
server=${server%/}
min=$(printf %s "${PQ_FAIL_UNDER:-Q2}" | tr a-z A-Z)
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
results='[]'
failed=0
broken=0

# Values from the server end up in log commands, so keep them to one line.
clean() { tr -d '\r\n' | cut -c1-300 | sed 's/::/: :/g'; }

if [[ ! $min =~ ^Q[0-4]$ ]]; then
  echo "::error::fail-under must be Q0, Q1, Q2, Q3 or Q4"
  exit 1
fi
read -r -d '' -a targets <<<"${PQ_TARGETS:-}" || true
if ((${#targets[@]} == 0)); then
  echo "::error::No targets given"
  exit 1
fi

# Prints the HTTP status, with the body in $body.
call() { curl -sS --max-time 30 --retry 2 -o "$body" -w '%{http_code}' -A pqscan-action "$@"; }
body=$(mktemp)
auth=$(mktemp)
trap 'rm -f "$body" "$auth"' EXIT

scan() { # target: sets $level, $score, $headline, or $error
  local target=$1 code id token state
  level='' score='' headline='' error=''
  for attempt in 1 2 3; do
    code=$(call -X POST -H 'content-type: application/json' -d "$(jq -nc --arg t "$target" '{target: $t}')" "$server/api/v1/scan") || code=000
    case $code in
      202) break ;;
      429 | 503) ((attempt < 3)) && echo "The service is busy. Trying again in ${PQ_WAIT:-60}s." && sleep "${PQ_WAIT:-60}" ;;
      *) break ;;
    esac
  done
  if [[ $code != 202 ]]; then
    error=$(jq -r '.error // empty' "$body" 2>/dev/null | clean)
    error=${error:-"the server answered HTTP $code"}
    return
  fi
  id=$(jq -r .id "$body")
  token=$(jq -r .token "$body")
  [[ $id =~ ^[0-9a-f-]{36}$ && $token =~ ^[0-9a-f]{64}$ ]] || { error='unexpected answer from the server'; return; }
  printf 'header = "Authorization: Bearer %s"\n' "$token" >"$auth" # keeps it out of the process list
  for _ in $(seq 150); do
    call -K "$auth" "$server/api/v1/scan/$id" >/dev/null || true
    state=$(jq -r '.status // empty' "$body" 2>/dev/null)
    case $state in
      done)
        if [[ $(jq -r .result.scan.tls "$body") != true ]]; then
          error=$(jq -r '.result.report.headline' "$body" | clean)
          return
        fi
        level=$(jq -r .result.report.level "$body")
        score=$(jq -r .result.report.score "$body")
        headline=$(jq -r .result.report.headline "$body" | clean)
        return ;;
      error) error=$(jq -r '.error // "the scan failed"' "$body" | clean); return ;;
    esac
    sleep 2
  done
  error='the scan took too long'
}

{ echo "### Post-quantum TLS check"; echo; echo "| Site | Level | Score | Result |"; echo "|---|---|---|---|"; } >>"$summary"
for t in "${targets[@]}"; do
  scan "$t"
  name=$(printf %s "$t" | clean | tr -d '|`')
  if [[ ! $level =~ ^Q[0-4]$ ]]; then
    broken=1
    echo "::error::$name couldn't be checked: ${error:-unexpected answer from the server}"
    echo "| $name | | | Not checked: ${error//|/} |" >>"$summary"
    results=$(jq -c --arg t "$t" '. + [{target: $t, level: null, score: null, ok: false}]' <<<"$results")
    continue
  fi
  ok=true
  if [[ $level < $min ]]; then
    ok=false
    failed=1
    echo "::error::$name is $level, below $min. $headline"
    echo "| $name | $level | $score | Below $min |" >>"$summary"
  else
    echo "$name is $level (score $score/100). $headline"
    echo "| $name | $level | $score | Passed |" >>"$summary"
  fi
  results=$(jq -c --arg t "$t" --arg l "$level" --argjson s "$score" --argjson ok "$ok" '. + [{target: $t, level: $l, score: $s, ok: $ok}]' <<<"$results")
done
echo "results=$results" >>"${GITHUB_OUTPUT:-/dev/null}"
((failed)) && exit 2
exit $broken
