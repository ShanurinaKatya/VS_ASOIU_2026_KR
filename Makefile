SHELL := /bin/bash
RTL = $(wildcard rtl/*.v)
COCOTB_MAKEFILES := $(shell cocotb-config --makefiles 2>/dev/null)
INTERACTIVE_SOURCES = $(abspath $(RTL)) $(abspath tb/tb_interactive.v)

.PHONY: asm sim interactive test-interactive compare wave synth clean

asm:
	python3 tools/asm.py sw/prog.asm

sim: asm
	mkdir -p sim
	iverilog -g2012 -s tb_soc -o sim/tb_soc.vvp $(RTL) tb/tb_soc.v
	vvp sim/tb_soc.vvp

interactive: asm
	@test -n "$(COCOTB_MAKEFILES)" || (echo "cocotb-config не найден: активируйте .venv"; exit 1)
	PYTHONPATH=$(CURDIR)/tb $(MAKE) -f $(COCOTB_MAKEFILES)/Makefile.sim SIM=icarus TOPLEVEL_LANG=verilog TOPLEVEL=tb_interactive MODULE=interactive VERILOG_SOURCES="$(INTERACTIVE_SOURCES)"

test-interactive: asm
	@test -n "$(COCOTB_MAKEFILES)" || (echo "cocotb-config не найден: активируйте .venv"; exit 1)
	SDL_VIDEODRIVER=dummy REACTION_AUTOTEST=1 PYTHONPATH=$(CURDIR)/tb timeout 180 $(MAKE) -f $(COCOTB_MAKEFILES)/Makefile.sim SIM=icarus TOPLEVEL_LANG=verilog TOPLEVEL=tb_interactive MODULE=interactive VERILOG_SOURCES="$(INTERACTIVE_SOURCES)"

compare: asm
	@diff -u sw/prog.hex sw/prog_hand.hex && echo "OK: sw/prog.hex == sw/prog_hand.hex"

wave: sim
	gtkwave sim/tb_soc.vcd sim/tb_soc.gtkw &

synth: asm
	mkdir -p synth
	set -o pipefail; yosys -p "read_verilog -sv $(RTL); synth -top soc_top; stat" | tee synth/yosys_stat.txt
	set -o pipefail; yosys -p "read_verilog -sv $(RTL); synth_xilinx -top soc_top; stat" | tee synth/xilinx_stat.txt

clean:
	rm -rf sim_build __pycache__ tb/__pycache__ results.xml
	rm -f sim/tb_soc.vvp sim/tb_soc.vcd synth/*.json
