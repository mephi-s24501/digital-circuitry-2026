#!/usr/bin/env bash
set -euo pipefail

bench_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
: "${NAND_DIR:?Set NAND_DIR to the external NAND model directory}"
nand_dir="$(cd -- "$NAND_DIR" && pwd)"
for f in nand_model.v nand_die_model.v nand_defines.vh nand_parameters.vh; do
  test -f "$nand_dir/$f" || {
    printf 'Missing NAND file: %s\n' "$nand_dir/$f" >&2
    exit 1
  }
done
vsim_bin="${VSIM_BIN:-vsim}"
build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
export NAND_DIR="$nand_dir"
export REAL_PHY_DIR="$bench_dir"
cd -- "$build_dir"
"$vsim_bin" -c -do "do {$bench_dir/run.do}"
