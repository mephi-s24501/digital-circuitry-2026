#!/usr/bin/env bash
set -euo pipefail

bench_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
fsm_dir="$(cd -- "$bench_dir/../../.." && pwd)"
repo_dir="$(git -C "$fsm_dir" rev-parse --show-toplevel)"
: "${NAND_DIR:?Set NAND_DIR to the external NAND model directory}"
nand_dir="$(cd -- "$NAND_DIR" && pwd)"
for f in nand_model.v nand_die_model.v nand_defines.vh nand_parameters.vh; do
  test -f "$nand_dir/$f" || {
    printf 'Missing NAND file: %s\n' "$nand_dir/$f" >&2
    exit 1
  }
done
phy_ref="${PHY_REF:-origin/phy/team}"
slave_ref="${SLAVE_REF:-origin/avalonst-slave/team}"
master_ref="${MASTER_REF:-origin/avalonst-master/team}"
fifo_ref="${FIFO_REF:-origin/buffering/team}"
vsim_bin="${VSIM_BIN:-vsim}"
build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
for ref in "$phy_ref" "$slave_ref" "$master_ref" "$fifo_ref"; do
  printf '%s: %s\n' "$ref" "$(git -C "$repo_dir" rev-parse --verify "$ref^{commit}")"
done
git -C "$repo_dir" archive "$phy_ref" fpga-onfi-controller/phy | tar -xf - -C "$build_dir"
git -C "$repo_dir" show "$slave_ref:fpga-onfi-controller/avalonst-slave/AvalonStreamInput.vhd" >"$build_dir/slave.vhd"
git -C "$repo_dir" show "$fifo_ref:fpga-onfi-controller/buffering/async_fifo.vhd" >"$build_dir/fifo.vhd"
git -C "$repo_dir" show "$master_ref:fpga-onfi-controller/avalonst-master/avalon_stream_master.vhd" >"$build_dir/master.vhd"
export PHY_DIR="$build_dir/fpga-onfi-controller/phy" FSM_DIR="$fsm_dir" BENCH_DIR="$bench_dir"
export NAND_DIR="$nand_dir" FIFO_FILE="$build_dir/fifo.vhd" MASTER_FILE="$build_dir/master.vhd"
export SLAVE_FILE="$build_dir/slave.vhd"
cd -- "$build_dir"
"$vsim_bin" -c -do "do {$bench_dir/run.do}"
