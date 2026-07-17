# -----------------------------------------------------------------------------
# Makefile for the cam_4x32 project
#
# Targets:
#   make sim     - compile RTL + testbench with Icarus Verilog and run it
#   make wave    - run sim then open the waveform in GTKWave (if installed)
#   make lint    - run Verilator in lint-only mode (if installed)
#   make clean   - remove simulation artifacts
#
# Requirements: Icarus Verilog (iverilog/vvp) >= 11, IEEE-1800-2012 support.
#   Install on Debian/Ubuntu: sudo apt-get install iverilog
# -----------------------------------------------------------------------------

TOP        := cam_4x32_tb
RTL        := rtl/cam_4x32.sv
TB         := tb/cam_4x32_tb.sv
SIM_DIR    := sim
VVP        := $(SIM_DIR)/$(TOP).vvp
VCD        := $(TOP).vcd

IVERILOG   := iverilog
VVP_BIN    := vvp
IVFLAGS    := -g2012 -Wall

.PHONY: all sim wave lint clean

all: sim

$(VVP): $(RTL) $(TB)
	mkdir -p $(SIM_DIR)
	$(IVERILOG) $(IVFLAGS) -o $(VVP) $(RTL) $(TB)

sim: $(VVP)
	cd $(SIM_DIR) && $(VVP_BIN) $(TOP).vvp

wave: sim
	@command -v gtkwave >/dev/null 2>&1 && gtkwave $(SIM_DIR)/$(VCD) || \
	 echo "gtkwave not installed; waveform is at $(SIM_DIR)/$(VCD)"

lint:
	@command -v verilator >/dev/null 2>&1 && \
	 verilator --lint-only -Wall --timing $(RTL) || \
	 echo "verilator not installed; skipping lint"

clean:
	rm -rf $(SIM_DIR)/*.vvp $(SIM_DIR)/*.vcd
