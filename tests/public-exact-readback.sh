#!/usr/bin/env bash
# Read-only verification of fixed public HTTPS assets, comparing every byte.
# Caller supplies alternating public route and local expected file.
verify_public_assets() (
  set -euo pipefail
  if (( $# == 0 || $# % 2 != 0 )); then echo "FAIL: invalid asset manifest" >&2; exit 1; fi
  local origin='https://heartlandathleticsgroup.com'
  local scratch
  scratch="$(mktemp -d)"
  trap 'rm -rf "$scratch"' EXIT
  local -a routes=() expected=() pids=()
  local route file status i round all
  while (( $# )); do
    route="$1"; file="$2"; shift 2
    if [[ ! "$route" =~ ^[a-zA-Z0-9_./?=\&-]+$ || "$route" == /* || "$route" == *..* || ! -f "$file" ]]; then
      echo "FAIL: invalid route or missing expected source: $route" >&2; exit 1
    fi
    routes+=("$route"); expected+=("$file")
  done
  verify_one() {
    local index="$1" route="${routes[$1]}" file="${expected[$1]}" status
    local output="$scratch/body-$index"
    rm -f "$output"
    if ! status="$(curl --disable --fail --silent --show-error --proto '=https' --max-time 10 --output "$output" --write-out '%{http_code}' "$origin/$route")"; then
      echo "WAIT: /$route fetch failed"; return 1
    fi
    if [[ "$status" != 200 ]]; then echo "WAIT: /$route HTTP $status"; return 1; fi
    if ! cmp -s "$output" "$file"; then echo "WAIT: /$route exact bytes differ"; return 1; fi
    echo "Verified publicly accessible: /$route"
  }
  # Each round checks ALL assets, including those that previously matched.
  # At most 12 rounds, 10 seconds per parallel fetch, 5 seconds between rounds.
  # Never accept stale bytes or skip a failed comparison.
  for round in {1..12}; do
    echo "Publication verification round $round/12"
    pids=(); all=true
    for i in "${!routes[@]}"; do verify_one "$i" & pids+=("$!"); done
    for i in "${!pids[@]}"; do
      if ! wait "${pids[$i]}"; then all=false; fi
    done
    if [[ "$all" == true ]]; then echo "PASS: all public assets match exact expected bytes"; exit 0; fi
    if (( round < 12 )); then sleep 5; fi
  done
  echo "FAIL: publication verification exhausted; one or more exact-source comparisons failed" >&2
  exit 1
)
