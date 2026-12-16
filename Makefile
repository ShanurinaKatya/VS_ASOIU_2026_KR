# Список всех RTL-файлов процессора и SoC в порядке компиляции
RTL = rtl/alu.v rtl/regfile.v rtl/control_unit.v rtl/rom.v rtl/ram.v rtl/cpu_core.v rtl/soc_top.v
# Файл тестбенча верхнего уровня
TB  = tb/tb_soc.v

# Объявляем служебные цели, не являющиеся файлами
.PHONY: sim wave clean

# Цель симуляции: собрать модель при необходимости и запустить vvp
sim: sim/tb_soc.vvp
	# Запускаем симулятор vvp с собранной моделью
	vvp sim/tb_soc.vvp

# Правило компиляции RTL и тестбенча в исполняемую модель iverilog
sim/tb_soc.vvp: $(RTL) $(TB) sw/rom.mem
	# Создаём каталог sim, если его ещё нет
	mkdir -p sim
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
