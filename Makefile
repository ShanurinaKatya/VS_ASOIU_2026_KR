# Имя оболочки для корректной работы pipefail в целях synth
SHELL := /bin/bash
# Список всех Verilog-файлов RTL
RTL = $(wildcard rtl/*.v)
# Путь к Makefile-файлам cocotb (получаем через cocotb-config)
COCOTB_MAKEFILES := $(shell cocotb-config --makefiles 2>/dev/null)
# Абсолютные пути исходников для cocotb (RTL + обёртка тестбенча)
INTERACTIVE_SOURCES = $(abspath $(RTL)) $(abspath tb/tb_interactive.v)

# Объявляем цели, которые не являются файлами
.PHONY: asm sim interactive test-interactive compare wave synth clean

# Сборка прошивки ассемблером
asm:
	python3 tools/asm.py sw/prog.asm  # запускаем ассемблер на sw/prog.asm

# Автоматическая симуляция tb_soc в Icarus Verilog
sim: asm
	mkdir -p sim  # создаём каталог для результатов симуляции
	iverilog -g2012 -s tb_soc -o sim/tb_soc.vvp $(RTL) tb/tb_soc.v  # компилируем Verilog-модель
	vvp sim/tb_soc.vvp  # запускаем симуляцию и печатаем результат

# Запуск интерактивного режима pygame + cocotb
interactive: asm
	@test -n "$(COCOTB_MAKEFILES)" || (echo "cocotb-config не найден: активируйте .venv"; exit 1)  # проверяем наличие cocotb
	PYTHONPATH=$(CURDIR)/tb $(MAKE) -f $(COCOTB_MAKEFILES)/Makefile.sim SIM=icarus TOPLEVEL_LANG=verilog TOPLEVEL=tb_interactive MODULE=interactive VERILOG_SOURCES="$(INTERACTIVE_SOURCES)"  # запускаем cocotb-мост

# Автоматический прогон интерактивного сценария без окна
test-interactive: asm
	@test -n "$(COCOTB_MAKEFILES)" || (echo "cocotb-config не найден: активируйте .venv"; exit 1)  # проверяем наличие cocotb
	SDL_VIDEODRIVER=dummy REACTION_AUTOTEST=1 PYTHONPATH=$(CURDIR)/tb timeout 180 $(MAKE) -f $(COCOTB_MAKEFILES)/Makefile.sim SIM=icarus TOPLEVEL_LANG=verilog TOPLEVEL=tb_interactive MODULE=interactive VERILOG_SOURCES="$(INTERACTIVE_SOURCES)"  # запускаем автотест с dummy-видеодрайвером

# Сравнение машинного кода ассемблера с ручным кодом
compare: asm
	@diff -u sw/prog.hex sw/prog_hand.hex && echo "OK: sw/prog.hex == sw/prog_hand.hex"  # сверяем hex-файлы и печатаем OK

# Открыть временные диаграммы в GTKWave
wave: sim
	gtkwave sim/tb_soc.vcd sim/tb_soc.gtkw &  # запускаем GTKWave с VCD и сохранённым видом

# Синтез в Yosys (общий и Xilinx-поток) с сохранением статистики
synth: asm
	mkdir -p synth  # создаём каталог для отчётов синтеза
	set -o pipefail; yosys -p "read_verilog -sv $(RTL); synth -top soc_top; stat" | tee synth/yosys_stat.txt  # общий синтез и отчёт по ячейкам
	set -o pipefail; yosys -p "read_verilog -sv $(RTL); synth_xilinx -top soc_top; stat" | tee synth/xilinx_stat.txt  # синтез под Xilinx и отчёт по ресурсам

# Удаление промежуточных файлов сборки и симуляции
clean:
	rm -rf sim_build __pycache__ tb/__pycache__ results.xml  # удаляем кэш и результаты cocotb
	rm -f sim/tb_soc.vvp sim/tb_soc.vcd synth/*.json  # удаляем скомпилированный vvp, VCD и временные json синтеза
