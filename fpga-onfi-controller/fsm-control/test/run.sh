#!/usr/bin/env bash
set -euo pipefail

test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
fsm_dir="$(cd -- "$test_dir/.." && pwd)"
build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
cd -- "$build_dir"

while read -r source; do
  ghdl -a --std=08 -fsynopsys "$fsm_dir/$source"
done < <(awk '$2 == "-name" && $3 == "VHDL_FILE" {print $4}' "$fsm_dir/onfi_fsm_control.qsf")
ghdl -a --std=08 -fsynopsys "$test_dir/onfi_test_pages.vhd"
for bench in tb_onfi_parameter_page tb_onfi_fsm_control tb_onfi_fsm_large_geometry; do
  ghdl -a --std=08 -fsynopsys "$test_dir/$bench.vhd"
  ghdl -e --std=08 -fsynopsys "$bench"
done

ghdl -r --std=08 -fsynopsys tb_onfi_parameter_page --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_control --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_control -gMAX_DATA_BYTES_G=1023 --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_control -gMAX_DATA_BYTES_G=768 --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry -gFULL_RANGE_G=true --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry -gREAD_PARAMETER_PAGE_G=false --assert-level=error --ieee-asserts=disable-at-0

ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry -gCOL_CYCLES_TEST_G=3 -gROW_CYCLES_TEST_G=4 --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry -gCOL_CYCLES_TEST_G=4 -gROW_CYCLES_TEST_G=4 --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry -gCOL_CYCLES_TEST_G=3 -gROW_CYCLES_TEST_G=4 -gREAD_PARAMETER_PAGE_G=false --assert-level=error --ieee-asserts=disable-at-0
ghdl -r --std=08 -fsynopsys tb_onfi_fsm_large_geometry -gCOL_CYCLES_TEST_G=4 -gROW_CYCLES_TEST_G=4 -gREAD_PARAMETER_PAGE_G=false --assert-level=error --ieee-asserts=disable-at-0
