#!/usr/bin/env bash

set -euo pipefail

config="config/vsg.yaml"

run_vsg() {
  local cfg="$1"
  local file="$2"
  local log="$3"
  local status=0

  vsg \
    --all_phases \
    --jobs=1 \
    --output_format vsg \
    --configuration "$cfg" \
    --filename "$file" >"$log" 2>&1 || status=$?

  # Distinguish style violations from execution failures.
  if ((status > 1)) || ! grep -q '^Total Violations:' "$log"; then
    cat "$log" >&2
    printf 'VSG execution failed: %s (exit %s)\n' "$file" "$status" >&2
    exit 2
  fi

  return "$status"
}

count_errors() {
  awk '
    $1 == "Error" && $2 == ":" && $3 ~ /^[0-9]+$/ {
      count = $3
      matches++
    }
    END {
      if (matches != 1) exit 1
      print count
    }
  ' "$1"
}

if (($# == 0)); then
  exit 0
fi

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

config4="$tmp_dir/vsg4.yaml"
log2="$tmp_dir/indent2.log"
log4="$tmp_dir/indent4.log"

# Generate the four-space variant of the base configuration.
if [[ $(grep -c '^    indent_size: 2$' "$config") != 1 ]]; then
  printf 'Expected exactly one indent_size: 2 in %s\n' "$config" >&2
  exit 2
fi

sed 's/^    indent_size: 2$/    indent_size: 4/' \
  "$config" >"$config4"

print_report() {
  local indent="$1"
  local log="$2"

  printf 'Indentation: %s spaces\n' "$indent"
  cat "$log"
  printf '\n'
}

result=0

for file in "$@"; do
  if run_vsg "$config" "$file" "$log2"; then
    print_report 2 "$log2"
    continue
  fi

  if run_vsg "$config4" "$file" "$log4"; then
    print_report 4 "$log4"
    continue
  fi

  # Both configurations failed. Report the closer match.
  if ! errors2=$(count_errors "$log2") || ! errors4=$(count_errors "$log4"); then
    printf 'Cannot parse VSG error counts: %s\n' "$file" >&2
    cat "$log2" "$log4" >&2
    exit 2
  fi

  if ((errors2 <= errors4)); then
    print_report 2 "$log2"
  else
    print_report 4 "$log4"
  fi

  result=1
done

exit "$result"
