RTL = rtl/alu.v rtl/regfile.v rtl/control_unit.v rtl/rom.v rtl/ram.v rtl/cpu_core.v rtl/soc_top.v
TB  = tb/tb_soc.v

ASM     = python3 tools/asm.py sw/prog.asm
ROM     = sw/prog.hex
RAM     = sw/ram.hex
LISTING = sw/listing.txt
HAND    = sw/prog_hand.hex

.PHONY: asm compare sim wave clean

asm: $(ROM) $(RAM) $(LISTING)

$(ROM) $(RAM) $(LISTING): sw/prog.asm tools/asm.py
	$(ASM)

compare: asm
	@diff -u $(ROM) $(HAND) && echo "OK: $(ROM) и $(HAND) идентичны"

sim: asm sim/tb_soc.vvp
	vvp sim/tb_soc.vvp

sim/tb_soc.vvp: $(RTL) $(TB) $(ROM) $(RAM)
	iverilog -g2005 -o $@ $(RTL) $(TB)

wave: sim
	gtkwave -a sim/tb_soc.gtkw sim/tb_soc.vcd &

clean:
	rm -f sim/tb_soc.vvp sim/tb_soc.vcd
	rm -rf tools/__pycache__
