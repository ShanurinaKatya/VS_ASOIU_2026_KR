# Список всех RTL-файлов процессора и SoC в порядке компиляции
RTL = rtl/alu.v rtl/regfile.v rtl/control_unit.v rtl/rom.v rtl/ram.v rtl/cpu_core.v rtl/soc_top.v
# Файл тестбенча верхнего уровня
TB  = tb/tb_soc.v

# Команда запуска ассемблера для основной программы
ASM     = python3 tools/asm.py sw/prog.asm
# Имя выходного ROM-файла
ROM     = sw/prog.hex
# Имя выходного файла начального содержимого RAM
RAM     = sw/ram.hex
# Имя выходного листинга ассемблера
LISTING = sw/listing.txt
# Эталонный ROM-образ, собранный вручную/из исходной версии
HAND    = sw/prog_hand.hex

# Объявляем служебные цели, не являющиеся файлами
.PHONY: asm compare sim wave clean

# Цель сборки программы: получить ROM, RAM и листинг
asm: $(ROM) $(RAM) $(LISTING)

# Правило пересборки выходных файлов при изменении исходника или ассемблера
$(ROM) $(RAM) $(LISTING): sw/prog.asm tools/asm.py
	$(ASM)

# Цель сравнения сборки исходной версии программы с эталонным ROM
compare:
	# Собираем sw/prog_original.asm во временные файлы
	python3 tools/asm.py sw/prog_original.asm -o /tmp/morse_original.hex --ram /tmp/morse_original_ram.hex --listing /tmp/morse_original_listing.txt
	# Сравниваем полученный ROM с эталонным sw/prog_hand.hex
	@diff -u /tmp/morse_original.hex $(HAND) && echo "OK: $(ROM) и $(HAND) идентичны"

# Цель симуляции: сначала собрать программу и скомпилировать модель
sim: asm sim/tb_soc.vvp
	# Запускаем симулятор vvp с собранной моделью
	vvp sim/tb_soc.vvp

# Правило компиляции тестбенча и RTL в исполняемую модель iverilog
sim/tb_soc.vvp: $(RTL) $(TB) $(ROM) $(RAM)
	# Компилируем RTL и тестбенч в файл sim/tb_soc.vvp
	iverilog -g2005 -o $@ $(RTL) $(TB)

# Цель просмотра временной диаграммы в GTKWave
wave: sim
	# Запускаем GTKWave с сохранённой конфигурацией и VCD в фоне
	gtkwave -a sim/tb_soc.gtkw sim/tb_soc.vcd &

# Цель очистки сгенерированных файлов симуляции
clean:
	# Удаляем скомпилированную модель и VCD
	rm -f sim/tb_soc.vvp sim/tb_soc.vcd
	# Удаляем кэш Python, созданный ассемблером
	rm -rf tools/__pycache__
