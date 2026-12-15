#!/usr/bin/env bash
set -euo pipefail

if (($# == 0)) || [[ ! -f "$1" ]]; then
  printf 'Usage: %s /path/to/AvalonStreamInput.vhd [scenario ...]\n' "$0" >&2
  exit 2
fi

slave="$(realpath -- "$1")"
shift
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/../../.." && pwd)"
fsm_dir="$project_dir/fsm-control"
master_ref="${MASTER_REF:-2e07495fab8728c3091b31941981c206245eb714}"
if (($# == 0)); then
  set -- common opcodes masks fsm-drain
fi

build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
git -C "$project_dir" show "$master_ref:fpga-onfi-controller/avalonst-master/avalon_stream_master.vhd" \
  > "$build_dir/avalon_stream_master.vhd"

cd -- "$build_dir"
ghdl -a --std=08 -fsynopsys "$slave" avalon_stream_master.vhd "$project_dir/buffering/async_fifo.vhd"
while read -r source; do
  ghdl -a --std=08 -fsynopsys "$fsm_dir/$source"
done < <(awk '$2 == "-name" && $3 == "VHDL_FILE" {print $4}' "$fsm_dir/onfi_fsm_control.qsf")
ghdl -a --std=08 -fsynopsys "$test_dir/tb_onfi_slave_fsm.vhd"
ghdl -e --std=08 -fsynopsys tb_onfi_slave_fsm

failed=0
for scenario in "$@"; do
  if ! ghdl -r --std=08 -fsynopsys tb_onfi_slave_fsm -gSCENARIO_G="$scenario" \
    --assert-level=error --ieee-asserts=disable-at-0; then
    printf 'FAIL: %s\n' "$scenario" >&2
    failed=1
  fi
done
exit "$failed"
