BUILD     := build
SNAPSHOTS := snaps
STAMP     := $(BUILD)/.compiled

DISPLAY_HEX := i2c.hex i2c_pgup.hex i2c_pgdown1.hex i2c_pgdown2.hex

VCOM       ?= vcom
VSIM       ?= vsim
VCOM_FLAGS ?= -2008 -quiet
VSIM_FLAGS ?= -c -quiet

SOURCES := $(abspath                       \
  ../ip/Onfi_DQ_DDR.vhd                    \
  ../ip/Onfi_DQS_DDR.vhd                   \
  ../ip/Font_Memory.vhd                    \
  ../ip/Framebuffer_Memory.vhd             \
  ../ip/i2c_master_flow_mmode_behavior.vhd \
  ../Onfi_Pkg.vhd                          \
  ../Onfi_Receiver_Pkg.vhd                 \
  ../Command_Display_Pkg.vhd               \
  ../Onfi_Receiver.vhd                     \
  ../Framebuffer.vhd                       \
  ../Display_Driver.vhd                    \
  ./Tb_Utils_Pkg.vhd                       \
  ./Framebuffer_Tester.vhd                 \
  ./Tb_Framebuffer.vhd                     \
  ./Display_Driver_Tester.vhd              \
  ./Tb_Display_Driver.vhd                  \
  ./Onfi_Receiver_Tester.vhd               \
  ./Tb_Onfi_Receiver.vhd                   \
)

.PHONY: all onfi test framebuffer display render clean snapshot snapshot-update snapshot-display snapshot-framebuffer

all: onfi snapshot render
test: all

# check - Do a test on $(1), invoking $(2) on fail,
# with $(3) as the assert condition
define check
	if $(3); then                       \
		[ -t 1 ] && printf '\e[92m%s good\e[0m\n' "$(1)" || echo "$(1) good"; \
	else                                                                      \
		[ -t 1 ] && printf '\e[91m%s bad!\e[0m\n' "$(1)" || echo "$(1) bad!"; \
		$(2);                                                                 \
	fi
endef

# check_snap - Do a snapshot test on $(1), invoking $(2) on fail
define check_snap
	$(call check,$(1),$(2),cmp -s "$(BUILD)/$(1)" "$(SNAPSHOTS)/$(1)")
endef

define run_vsim
	cd $(BUILD) && $(VSIM) $(VSIM_FLAGS) -do "run -all; quit -f" $(1) | grep -v '^# //'
endef

$(STAMP): $(BUILD)/Font.mif $(SOURCES)
	rm -f $(STAMP)
	mkdir -p $(BUILD)
	cd $(BUILD) && rm -rf work && $(VCOM) $(VCOM_FLAGS) -work work $(SOURCES)
	touch $(STAMP)

display: $(addprefix $(BUILD)/,$(DISPLAY_HEX))
framebuffer: $(BUILD)/fb.hex
render: $(BUILD)/fb.jpg $(addprefix $(BUILD)/,$(DISPLAY_HEX:.hex=.jpg))
snapshot : snapshot-display snapshot-framebuffer

onfi: $(STAMP)
	rm -f $(BUILD)/transcript
	$(call run_vsim,work.Tb_Onfi_Receiver)
	@$(call check,onfi,exit 1,grep -q "Errors: 0" $(BUILD)/transcript)


$(BUILD)/fb.hex: $(STAMP)
	rm -f $@
	$(call run_vsim,work.Tb_Framebuffer)

$(addprefix $(BUILD)/,$(DISPLAY_HEX)): $(BUILD)/i2c.hex
$(BUILD)/i2c.hex: $(STAMP)
	rm -f $(addprefix $(BUILD)/,$(DISPLAY_HEX))
	$(call run_vsim,work.Tb_Display_Driver)

$(BUILD)/%.jpg: $(BUILD)/%.hex
	python3 render_fb.py $< -o $@
$(BUILD)/Font.mif: ../Font.mif
	mkdir -p $(BUILD)
	cp ../Font.mif $(BUILD)/Font.mif

snapshot-framebuffer : $(BUILD)/fb.hex $(SNAPSHOTS)/fb.hex
	@$(call check_snap,fb.hex,exit 1)
snapshot-display : $(addprefix $(BUILD)/,$(DISPLAY_HEX)) $(addprefix $(SNAPSHOTS)/,$(DISPLAY_HEX))
	@ok=1;                          \
	for f in $(DISPLAY_HEX); do     \
		$(call check_snap,$$f,ok=0) \
	done;                           \
	[ $$ok -eq 1 ]

clean:
	rm -rf $(BUILD)
