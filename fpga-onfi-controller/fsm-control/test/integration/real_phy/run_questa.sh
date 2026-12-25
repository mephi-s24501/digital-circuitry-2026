#!/usr/bin/env bash
set -euo pipefail

bench_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
fsm_dir="$(cd -- "$bench_dir/../../.." && pwd)"
repo_dir="$(git -C "$fsm_dir" rev-parse --show-toplevel)"
phy_ref="${PHY_REF:-origin/phy/team}"
slave_ref="${SLAVE_REF:-origin/develop}"
master_ref="${MASTER_REF:-origin/avalonst-master/team}"
fifo_ref="${FIFO_REF:-origin/buffering/team}"
vsim_bin="${VSIM_BIN:-vsim}"
build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
for ref in "$phy_ref" "$slave_ref" "$master_ref" "$fifo_ref"; do
  printf '%s: %s\n' "$ref" "$(git -C "$repo_dir" rev-parse --verify "$ref^{commit}")"
done
git -C "$repo_dir" archive "$phy_ref" fpga-onfi-controller/phy | tar -xf - -C "$build_dir"
git -C "$repo_dir" show "$slave_ref:fpga-onfi-controller/avalonst-slave/AvalonStreamInput_Pkg.vhd" >"$build_dir/slave_pkg.vhd"
git -C "$repo_dir" show "$slave_ref:fpga-onfi-controller/avalonst-slave/AvalonStreamInput.vhd" >"$build_dir/slave.vhd"
git -C "$repo_dir" show "$fifo_ref:fpga-onfi-controller/buffering/async_fifo.vhd" >"$build_dir/fifo.vhd"
git -C "$repo_dir" show "$master_ref:fpga-onfi-controller/avalonst-master/avalon_stream_master.vhd" >"$build_dir/master.vhd"
sim_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    printf '%s\n' "$1"
  fi
}

PHY_DIR="$(sim_path "$build_dir/fpga-onfi-controller/phy")"
FSM_DIR="$(sim_path "$fsm_dir")"
BENCH_DIR="$(sim_path "$bench_dir")"
FIFO_FILE="$(sim_path "$build_dir/fifo.vhd")"
MASTER_FILE="$(sim_path "$build_dir/master.vhd")"
SLAVE_PKG_FILE="$(sim_path "$build_dir/slave_pkg.vhd")"
SLAVE_FILE="$(sim_path "$build_dir/slave.vhd")"
export PHY_DIR FSM_DIR BENCH_DIR FIFO_FILE MASTER_FILE SLAVE_PKG_FILE SLAVE_FILE
cd -- "$build_dir"
"$vsim_bin" -c -l run.log -do "do {$BENCH_DIR/run.do}"
if ! grep -Fq 'PASS: real PHY pin integration' run.log; then
  printf 'Real PHY test ended without PASS\n' >&2
  exit 1
fi
