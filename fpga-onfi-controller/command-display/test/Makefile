BUILD     := build
SNAPSHOTS := snaps
STAMP     := $(BUILD)/.compiled

DISPLAY_HEX := i2c.hex i2c_pgup.hex i2c_pgdown1.hex i2c_pgdown2.hex
E2E_HEX     := $(addprefix e2e_,$(DISPLAY_HEX))

VCOM       ?= vcom
VSIM       ?= vsim
VCOM_FLAGS ?= -2008 -quiet
VSIM_FLAGS ?= -c -quiet

SOURCES := $(abspath                       \
  ../ip/Font_Memory.vhd                    \
  ../ip/Framebuffer_Memory.vhd             \
  ../ip/i2c_master_flow_mmode_behavior.vhd \
  ../ip/debounce.vhd                       \
  ../Onfi_Pkg.vhd                          \
  ../Command_Display_Pkg.vhd               \
  ../Framebuffer.vhd                       \
  ../Display_Driver.vhd                    \
  ../Command_Receiver.vhd                  \
  ../Command_Display.vhd                   \
  ./Tb_Utils_Pkg.vhd                       \
  ./SSD1306_Model.vhd                      \
  ./I2C_Monitor.vhd                        \
  ./Framebuffer_Tester.vhd                 \
  ./Tb_Framebuffer.vhd                     \
  ./Display_Driver_Tester.vhd              \
  ./Tb_Display_Driver.vhd                  \
  ./Command_Display_Tester.vhd             \
  ./Command_Receiver_Tester.vhd            \
  ./Tb_Command_Receiver.vhd                \
  ./Tb_Command_Display.vhd                 \
)

.PHONY: all test e2e receiver framebuffer display render clean
.PHONY: snapshot snapshot-display snapshot-framebuffer snapshot-e2e integration

all: e2e receiver snapshot render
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

receiver: $(STAMP)
	rm -f $(BUILD)/receiver.log
	$(call run_vsim,work.Tb_Command_Receiver) | tee receiver.log
	@grep -q 'Tb_Command_Receiver: PASS' $(BUILD)/receiver.log || { \
		echo "Tb_Command_Receiver: FAIL"; exit 1; \
	}

display: $(addprefix $(BUILD)/,$(DISPLAY_HEX))
framebuffer: $(BUILD)/fb.hex
render: $(BUILD)/fb.png $(addprefix $(BUILD)/,$(DISPLAY_HEX:.hex=.png) $(E2E_HEX:.hex=.png))
snapshot : snapshot-display snapshot-framebuffer snapshot-e2e
e2e: $(addprefix $(BUILD)/,$(E2E_HEX))

$(BUILD)/fb.hex: $(STAMP)
	rm -f $@
	$(call run_vsim,work.Tb_Framebuffer)

$(addprefix $(BUILD)/,$(DISPLAY_HEX)): $(BUILD)/i2c.hex
$(BUILD)/i2c.hex: $(STAMP)
	rm -f $(addprefix $(BUILD)/,$(DISPLAY_HEX))
	$(call run_vsim,work.Tb_Display_Driver)

$(addprefix $(BUILD)/,$(E2E_HEX)): $(BUILD)/e2e_i2c.hex
$(BUILD)/e2e_i2c.hex: $(STAMP)
	rm -f $(addprefix $(BUILD)/,$(E2E_HEX))
	$(call run_vsim,work.Tb_Command_Display)

$(BUILD)/%.png: $(BUILD)/%.hex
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
snapshot-e2e : $(addprefix $(BUILD)/,$(E2E_HEX)) $(addprefix $(SNAPSHOTS)/,$(E2E_HEX))
	@ok=1;                          \
	for f in $(E2E_HEX); do         \
		$(call check_snap,$$f,ok=0) \
	done;                           \
	[ $$ok -eq 1 ]

clean:
	rm -rf $(BUILD)

integration:
	$(MAKE) -C integration
