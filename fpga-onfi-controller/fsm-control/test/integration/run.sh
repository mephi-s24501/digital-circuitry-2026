#!/usr/bin/env bash
set -euo pipefail

test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/../../.." && pwd)"
fsm_dir="$project_dir/fsm-control"
slave_ref="${SLAVE_REF:-origin/develop}"
master_ref="${MASTER_REF:-origin/avalonst-master/team}"
fifo_ref="${FIFO_REF:-origin/buffering/team}"
if (($# == 0)); then
  set -- common opcodes masks fsm-drain max-length
fi

build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
printf 'Master: %s (%s)\n' "$master_ref" "$(git -C "$project_dir" rev-parse --verify "$master_ref^{commit}")"
printf 'FIFO: %s (%s)\n' "$fifo_ref" "$(git -C "$project_dir" rev-parse --verify "$fifo_ref^{commit}")"
printf 'Slave: %s (%s)\n' "$slave_ref" "$(git -C "$project_dir" rev-parse --verify "$slave_ref^{commit}")"
git -C "$project_dir" show "$master_ref:fpga-onfi-controller/avalonst-master/avalon_stream_master.vhd" \
  >"$build_dir/avalon_stream_master.vhd"
git -C "$project_dir" show "$fifo_ref:fpga-onfi-controller/buffering/async_fifo.vhd" \
  >"$build_dir/async_fifo.vhd"
git -C "$project_dir" show "$slave_ref:fpga-onfi-controller/avalonst-slave/AvalonStreamInput_Pkg.vhd" \
  >"$build_dir/AvalonStreamInput_Pkg.vhd"
git -C "$project_dir" show "$slave_ref:fpga-onfi-controller/avalonst-slave/AvalonStreamInput.vhd" \
  >"$build_dir/AvalonStreamInput.vhd"

cd -- "$build_dir"
ghdl -a --std=08 -fsynopsys async_fifo.vhd AvalonStreamInput_Pkg.vhd AvalonStreamInput.vhd avalon_stream_master.vhd
while read -r source; do
  ghdl -a --std=08 -fsynopsys "$fsm_dir/$source"
done < <(awk '$2 == "-name" && $3 == "VHDL_FILE" {print $4}' "$fsm_dir/onfi_fsm_control.qsf")
ghdl -a --std=08 -fsynopsys "$fsm_dir/test/onfi_test_pages.vhd"
ghdl -a --std=08 -fsynopsys "$test_dir/tb_onfi_slave_fsm.vhd"
ghdl -e --std=08 -fsynopsys tb_onfi_slave_fsm

failed=0
for scenario in "$@"; do
  max_bytes=1024
  if [[ "$scenario" == fsm-drain ]]; then
    max_bytes=768
  fi
  if ! ghdl -r --std=08 -fsynopsys tb_onfi_slave_fsm -gSCENARIO_G="$scenario" \
    -gMAX_DATA_BYTES_G="$max_bytes" --assert-level=error --ieee-asserts=disable-at-0; then
    printf 'FAIL: %s\n' "$scenario" >&2
    failed=1
  fi
done
exit "$failed"
