BUILD ?= build
STAMP := $(BUILD)/.compiled

REPO_ROOT := $(abspath ../../../..)
PROJ_DIR  := $(abspath ../..)
INT_DIR   := $(abspath .)

PHY_REF    ?= origin/phy/team
PHY_DIR    ?=
NAND_MODEL ?=

VCOM       ?= vcom
VSIM       ?= vsim
RENDER_FB  ?= python3 $(PROJ_DIR)/test/render_fb.py
VCOM_FLAGS ?= -2008 -quiet
VSIM_FLAGS ?= -c -quiet -t 1ps -voptargs="+acc" -L altera -L lpm -L sgate -L altera_mf -L altera_lnsim -L cyclone10lp -L nand_sim

ifeq ($(strip $(PHY_DIR)),)
  PHY_REV := $(shell git -C '$(REPO_ROOT)' rev-parse --verify '$(PHY_REF)^{commit}' 2>/dev/null)
  PHY_SRC := $(abspath $(BUILD)/phy-$(if $(PHY_REV),$(PHY_REV),missing))
  PHY_DEP := $(PHY_SRC)/.stamp
else
  PHY_SRC := $(abspath $(PHY_DIR))
  PHY_DEP :=
endif

-include env.mk
ifneq ($(strip $(NAND_MODEL)),)
  NAND_MODEL := $(abspath $(NAND_MODEL))
  NAND_DEPS := $(NAND_MODEL)/nand_model.v $(NAND_MODEL)/nand_die_model.v \
    $(NAND_MODEL)/nand_defines.vh $(NAND_MODEL)/nand_parameters.vh
endif

SOURCES := $(PROJ_DIR)/Command_Display_Pkg.vhd      \
  $(PROJ_DIR)/ip/Framebuffer_Memory.vhd             \
  $(PROJ_DIR)/ip/Font_Memory.vhd                    \
  $(PROJ_DIR)/ip/debounce.vhd                       \
  $(PROJ_DIR)/ip/i2c_master_flow_mmode_behavior.vhd \
  $(PROJ_DIR)/Framebuffer.vhd                       \
  $(PROJ_DIR)/Display_Driver.vhd                    \
  $(PROJ_DIR)/Command_Receiver.vhd                  \
  $(PROJ_DIR)/Command_Display.vhd                   \
  $(PROJ_DIR)/test/Tb_Utils_Pkg.vhd                 \
  $(PROJ_DIR)/test/SSD1306_Model.vhd                \
  $(PROJ_DIR)/test/I2C_Monitor.vhd                  \
  $(INT_DIR)/Command_Display_Phy_Tester.vhd         \
  $(INT_DIR)/Tb_Command_Display_Phy.vhd

PHY_COMPILE_DO := $(PHY_SRC)/src/sim/phy_top_tb_compile.do

.PHONY: all run render clean require-nand

all: run render

require-nand:
	@test -n "$(strip $(NAND_MODEL))" || { \
		echo "ERROR: set NAND_MODEL to the directory with nand_model.v and nand_die_model.v" >&2; \
		exit 1; \
	}

$(PHY_DEP):
	@test -n "$(PHY_REV)" || { \
		echo "ERROR: cannot resolve PHY_REF=$(PHY_REF); run git fetch origin" >&2; \
		exit 1; \
	}
	@printf 'PHY: %s (%s)\n' '$(PHY_REF)' '$(PHY_REV)'
	mkdir -p '$(PHY_SRC)'
	git -C '$(REPO_ROOT)' archive '$(PHY_REF)' fpga-onfi-controller/phy \
		| tar --strip-components=2 -x -C '$(PHY_SRC)'
	touch $@

$(BUILD)/Font.mif: $(PROJ_DIR)/Font.mif
	mkdir -p '$(BUILD)'
	cp '$<' '$@'

# Compile PHY, NAND model and their libraries with PHY's own script.
$(STAMP): $(PHY_DEP) $(PHY_COMPILE_DO) $(BUILD)/Font.mif $(NAND_DEPS) \
          $(PROJ_DIR)/../Onfi_Pkg.vhd $(SOURCES)
	rm -f $@
	mkdir -p '$(BUILD)'
	cp '$(PROJ_DIR)/../Onfi_Pkg.vhd' '$(PHY_SRC)/src/Onfi_Pkg.vhd'
	cd '$(BUILD)' && rm -rf work nand_sim modelsim.ini
	cd '$(BUILD)' && $(VSIM) -c -quiet \
		-do "set phy {$(PHY_SRC)}; set nand {$(NAND_MODEL)}; do {$(PHY_COMPILE_DO)}; quit -f" \
		2>&1 | grep -v '^# //' | tee phy-compile.log
	@grep -q '\*\* Error' '$(BUILD)/phy-compile.log' && exit 1 || true
	cd '$(BUILD)' && $(VCOM) $(VCOM_FLAGS) -work work $(SOURCES)
	touch $@

run : $(BUILD)/run.log

$(BUILD)/run.log $(BUILD)/cmd_0.hex $(HEX_TO_RENDER) $(BUILD)/fb.mem: require-nand $(STAMP)
	rm -f $@
	cd '$(BUILD)' && $(VSIM) $(VSIM_FLAGS) -onfinish stop \
		-do "run -all; mem save -o fb.mem -f hex -noaddress -startaddress 0 -endaddress 199 -wordsperline 1 /tb_command_display_phy/u_display/u_framebuffer/u_framebuffer_memory/altsyncram_component/MEMORY/m_mem_data_a; quit -f" \
		work.Tb_Command_Display_Phy 2>&1 | grep -v '^# //' | tee run.log
	@grep -q 'ONFI PHY END-TO-END TEST PASSED' $(BUILD)/run.log

$(BUILD)/fb.hex : $(BUILD)/fb.mem
	grep -v '^//' $< > $@


HEX_TO_RENDER = $(filter-out $(BUILD)/cmd_0.hex,$(wildcard $(BUILD)/cmd_*.hex))

$(HEX_TO_RENDER) : $(BUILD)/cmd_0.hex
$(BUILD)/cmd_0.hex : run

render: $(BUILD)/fb.png $(BUILD)/cmd_0.png $(HEX_TO_RENDER:.hex=.png)

$(BUILD)/%.png: $(BUILD)/%.hex
	$(RENDER_FB) $< -o $@

clean:
	rm -rf '$(BUILD)'
