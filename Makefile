SHELL := /bin/bash
.DEFAULT_GOAL := assemble

OUT_NAME  := board_top
TOP_LEVEL := $(OUT_NAME)
TEAMS_DIR := fpga-onfi-controller
OUT_DIR   := fpga-onfi-controller/build
ASSEMBLER := tools/qassembler/assemble.sh
ROOT_DIR  := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

.PHONY: assemble krosevoe clean

assemble:
	@cd "$(ROOT_DIR)" && \
	    OUT="$(OUT_DIR)" \
	    OUT_NAME="$(OUT_NAME)" \
	    TEAMS_DIR="$(TEAMS_DIR)" \
	    TOP_LEVEL="$(TOP_LEVEL)" \
	    bash "$(ASSEMBLER)"

krosevoe: assemble

clean:
	@if [[ -d "$(ROOT_DIR)$(OUT_DIR)" ]]; then \
	    find "$(ROOT_DIR)$(OUT_DIR)" -mindepth 1 -maxdepth 1 \
	        ! -name "$(OUT_NAME).qpf" \
	        ! -name "$(OUT_NAME).qsf" \
	        ! -name "$(OUT_NAME).qws" \
	        -exec rm -rf -- {} +; \
	fi
