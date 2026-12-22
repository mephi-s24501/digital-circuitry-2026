BUILD     := build
SNAPSHOTS := snaps
STAMP     := $(BUILD)/.compiled

DEMO_HEX := demo.hex demo_pgup.hex demo_pgdown1.hex demo_pgdown2.hex

VCOM       ?= vcom
VSIM       ?= vsim
VCOM_FLAGS ?= -2008 -quiet
VSIM_FLAGS ?= -c -quiet

SOURCES := $(abspath                          \
  ../../ip/i2c_master_flow_mmode_behavior.vhd \
  ../ip/Demo_Framebuffer_Memory.vhd           \
  ../ip/PLL.vhd                               \
  ../../Onfi_Pkg.vhd                          \
  ../../Command_Display_Pkg.vhd               \
  ../../Display_Driver.vhd                    \
  ../Command_Display_Demo.vhd                 \
  ../../test/Tb_Utils_Pkg.vhd                 \
  ../../test/SSD1306_Model.vhd                \
  ../../test/I2C_Monitor.vhd                  \
  ./Demo_Tester.vhd                           \
  ./Tb_Demo.vhd                               \
)

.PHONY: all test demo render snapshot snapshot-demo clean

all: demo snapshot render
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

$(STAMP): $(BUILD)/Demo_Framebuffer_Memory.mif $(SOURCES)
	rm -f $(STAMP)
	mkdir -p $(BUILD)
	cd $(BUILD) && rm -rf work && $(VCOM) $(VCOM_FLAGS) -work work $(SOURCES)
	touch $(STAMP)

# Tb_Demo writes all the shots in one run, so a stamp guards the set.
demo: $(BUILD)/.demo
$(BUILD)/.demo: $(STAMP)
	rm -f $@ $(addprefix $(BUILD)/,$(DEMO_HEX))
	$(call run_vsim,work.Tb_Demo)
	touch $@

render: $(addprefix $(BUILD)/,$(DEMO_HEX:.hex=.jpg))

$(BUILD)/%.jpg: $(BUILD)/%.hex
	python3 ../../test/render_fb.py $< -o $@

$(BUILD)/Demo_Framebuffer_Memory.mif: ../Demo_Framebuffer_Memory.mif
	mkdir -p $(BUILD)
	cp $< $@

snapshot : snapshot-demo
snapshot-demo : $(BUILD)/.demo $(addprefix $(SNAPSHOTS)/,$(DEMO_HEX))
	@ok=1;                          \
	for f in $(DEMO_HEX); do        \
		$(call check_snap,$$f,ok=0) \
	done;                           \
	[ $$ok -eq 1 ]

clean:
	rm -rf $(BUILD)
