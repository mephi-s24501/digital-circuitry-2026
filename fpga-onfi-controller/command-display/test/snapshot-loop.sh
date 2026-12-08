#!/usr/bin/env bash

broken=false

report() {
  local any=false
  local output=
  while IFS= read -r line; do
    output="$output  $line"
    any=true
  done

  if $any; then
    date +"%H:%M:%S:"
    "$broken" || notify-send 'snapshot test: broken!' 'see snapshot-loop.sh output'
    broken=true
    echo "$output"
    echo
  fi
}

shopt -s lastpipe

while true; do
  if ! out=$(make snapshot 2>/dev/null); then
    grep -E '^[^[:space:]]+ bad!$' <(echo "$out") | report
  else
    broken=false
  fi

  sleep 2
done
