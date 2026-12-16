`timescale 1ns/1ps
// Автоматическая проверка Reaction Tester.
// 1) сброс и запуск программы;
// 2) три раунда: обычная реакция, худший результат, лучший результат;
// 3) проверка лучшего результата, регистров R4/R5 и семисегментного выхода;
// 4) проверка отмены попытки ранним нажатием;
// 5) запись VCD для GTKWave.
module tb_soc;
    reg clk = 0;              // тактовый сигнал тестбенча
    reg rst = 1;              // начальный сброс активен
    reg button = 0;           // начальное состояние кнопки
    wire halted;              // выход halted от SoC
    wire led;                 // выход LED от SoC
    wire [31:0] best;         // выход лучшего результата
    wire [55:0] segments;     // выход семисегментного индикатора

    soc_top dut (  // экземпляр тестируемой системы
        .clk      (clk),       // тактовый сигнал
        .rst      (rst),       // сброс
        .button   (button),    // кнопка
        .halted   (halted),    // остановка CPU
        .led      (led),       // LED
        .best     (best),      // лучший результат
        .segments (segments)   // семисегментный вывод
    );

    always #500 clk = ~clk;  // тактовый генератор 1 МГц (полупериод 500 нс)

    // Таблица 7-сегментного кода для цифры 0..9.
    function [6:0] digit;
        input [3:0] n;  // входная цифра
        begin
            case (n)  // выбираем маску сегментов
                0: digit = 7'h3f;  // цифра 0
                1: digit = 7'h06;  // цифра 1
                2: digit = 7'h5b;  // цифра 2
                3: digit = 7'h4f;  // цифра 3
                4: digit = 7'h66;  // цифра 4
                5: digit = 7'h6d;  // цифра 5
                6: digit = 7'h7d;  // цифра 6
                7: digit = 7'h07;  // цифра 7
                8: digit = 7'h7f;  // цифра 8
                9: digit = 7'h6f;  // цифра 9
                default: digit = 7'b0;  // для остальных значений гасим индикатор
            endcase
        end
    endfunction

    // Повторяет аппаратное формирование 56-битного выхода, включая
    // гашение незначащих старших нулей.
    function [55:0] make_segments;
        input [31:0] v;  // проверяемое значение best
        integer k;       // номер разряда 0..7
        reg [31:0] d;    // временная копия v для деления на 10
        begin
            make_segments = 56'b0;  // по умолчанию все сегменты погашены
            if (v != 32'hFFFFFFFF) begin  // если best определён
                d = v;  // копируем значение для выделения цифр
                for (k = 0; k < 8; k = k + 1) begin  // проходим 8 разрядов
                    if (k == 0 || d != 0)  // младший разряд и значащие цифры показываем
                        make_segments[k*7 +: 7] = digit(d % 10);  // код текущей цифры
                    else  // незначащий старший ноль
                        make_segments[k*7 +: 7] = 7'b0;  // гасим разряд
                    d = d / 10;  // переходим к следующей цифре
                end
            end
        end
    endfunction

    // Нажатие кнопки на hold тактов с последующей паузой 30 тактов.
    task press;
        input integer hold;  // длительность нажатия в тактах
        begin
            button = 1;                       // нажимаем кнопку
            repeat (hold) @(negedge clk);     // удерживаем hold тактов
            button = 0;                       // отпускаем кнопку
            repeat (30) @(negedge clk);       // даём синхронизатору обработать отпускание
        end
    endtask

    // Гарантированно отпустить кнопку и подождать 100 тактов.
    task release_button;
        begin
            button = 0;                       // устанавливаем button = 0
            repeat (100) @(negedge clk);      // ждём 100 тактов
        end
    endtask

    integer errors = 0;   // счётчик ошибок теста
    integer i;            // счётчик цикла в раунде 4
    reg [31:0] best1;     // best после раунда 1
    reg [31:0] best3;     // best после раунда 3
    reg early_ok;         // флаг: раннее нажатие отменило попытку

    initial begin
        $dumpfile("sim/tb_soc.vcd");  // задаём файл временных диаграмм
        // Дамп только ключевых узлов (без массивов RAM/ROM и без счётчика tick,
        // который меняется каждый такт). Раунд 1 и раунд 3 включаются отдельно.
        $dumpvars(0, tb_soc.clk, tb_soc.rst, tb_soc.button, tb_soc.led,
                     tb_soc.halted, tb_soc.best, tb_soc.segments);  // дампим внешние сигналы
        $dumpvars(0, tb_soc.dut.capture, tb_soc.dut.valid, tb_soc.dut.bcd_digits);  // дампим timer/capture/BCD
        $dumpvars(0, tb_soc.dut.u_cpu.pc, tb_soc.dut.u_cpu.opcode,
                     tb_soc.dut.u_cpu.mem_addr, tb_soc.dut.u_cpu.mem_we,
                     tb_soc.dut.u_cpu.mem_wdata, tb_soc.dut.u_cpu.mem_rdata,
                     tb_soc.dut.u_cpu.wait_busy, tb_soc.dut.u_cpu.z_flag,
                     tb_soc.dut.u_cpu.lt_flag);  // дампим ключевые сигналы CPU

        repeat (4) @(negedge clk);  // ждём 4 такта с активным сбросом
        rst = 0;                    // снимаем сброс
        repeat (20) @(negedge clk); // ждём 20 тактов после сброса

        // ---------- Раунд 1: эталонная реакция 12345 тактов ----------
        press(20);                           // нажимаем и отпускаем кнопку для старта
        wait (led);                          // ждём включения LED после случайной задержки
        repeat (12345) @(negedge clk);       // выдерживаем реакцию 12345 тактов
        button = 1;                          // нажимаем кнопку реакции
        wait (!led);                         // ждём, пока программа выключит LED
        repeat (200) @(negedge clk);         // даём программе обработать результат
        best1 = best;                        // запоминаем лучший результат
        $display("round1 best=%0d", best1);  // печатаем результат раунда 1
        if (best1 < 12340 || best1 > 12355) begin  // проверяем диапазон результата
            $display("FAIL: round1 best=%0d, ожидалось ~12346", best1);  // сообщение об ошибке
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        if (segments !== make_segments(best1)) begin  // проверяем семисегментный выход
            $display("FAIL: segments=%h, ожидалось %h", segments, make_segments(best1));  // вывод ошибки
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        if (dut.u_cpu.u_rf.regs[4] !== best1[15:0] ||
            dut.u_cpu.u_rf.regs[5] !== best1[31:16]) begin  // проверяем R4/R5
            $display("FAIL: R4/R5=%h/%h, best=%h", dut.u_cpu.u_rf.regs[4],
                     dut.u_cpu.u_rf.regs[5], best1);  // вывод ошибки
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        release_button;  // отпускаем кнопку после раунда
        $dumpoff;        // выключаем дамп между раундами

        // ---------- Раунд 2: худший результат не должен обновить best ----------
        press(20);                       // стартуем новый раунд
        wait (led);                      // ждём LED
        repeat (20000) @(negedge clk);   // даём худшее время реакции
        button = 1;                      // нажимаем кнопку реакции
        wait (!led);                     // ждём выключения LED
        repeat (200) @(negedge clk);     // ждём обработки результата
        $display("round2 best=%0d", best);  // печатаем best после раунда 2
        if (best !== best1) begin  // проверяем, что best не изменился
            $display("FAIL: худший результат изменил best: %0d -> %0d", best1, best);  // ошибка
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        release_button;  // отпускаем кнопку

        // ---------- Раунд 3: лучший результат должен обновиться ----------
        $dumpon;                         // включаем дамп для раунда 3
        press(20);                       // стартуем раунд
        wait (led);                      // ждём LED
        repeat (5000) @(negedge clk);    // даём лучшее время реакции
        button = 1;                      // нажимаем кнопку реакции
        wait (!led);                     // ждём выключения LED
        repeat (200) @(negedge clk);     // ждём обработки результата
        best3 = best;                    // запоминаем новый лучший результат
        $display("round3 best=%0d", best3);  // печатаем результат раунда 3
        if (best3 >= best1 || best3 < 4980 || best3 > 5040) begin  // проверяем улучшение и диапазон
            $display("FAIL: round3 best=%0d, ожидалось ~5001", best3);  // ошибка
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        if (segments !== make_segments(best3)) begin  // проверяем семисегментный выход
            $display("FAIL: segments=%h, ожидалось %h", segments, make_segments(best3));  // ошибка
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        if (dut.u_cpu.u_rf.regs[4] !== best3[15:0] ||
            dut.u_cpu.u_rf.regs[5] !== best3[31:16]) begin  // проверяем R4/R5
            $display("FAIL: R4/R5=%h/%h, best=%h", dut.u_cpu.u_rf.regs[4],
                     dut.u_cpu.u_rf.regs[5], best3);  // вывод ошибки
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        release_button;  // отпускаем кнопку
        $dumpoff;        // выключаем дамп после раунда 3

        // ---------- Раунд 4: раннее нажатие отменяет попытку ----------
        press(20);                            // стартуем раунд
        repeat (5000) @(negedge clk);         // ждём часть задержки
        button = 1; repeat (3000) @(negedge clk); button = 0;  // нажимаем слишком рано
        early_ok = 1;                         // предполагаем, что попытка отменена
        for (i = 0; i < 700000; i = i + 1) begin  // наблюдаем за LED длительное время
            @(negedge clk);                   // следующий такт
            if (led) early_ok = 0;            // если LED загорелся — попытка не отменена
        end
        if (!early_ok) begin  // проверяем, что LED не загорелся
            $display("FAIL: раннее нажатие не отменило попытку (LED загорелся)");  // ошибка
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        if (best !== best3) begin  // проверяем, что best не изменился
            $display("FAIL: раннее нажатие изменило best: %0d -> %0d", best3, best);  // ошибка
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end
        if (led) begin  // проверяем, что LED остался выключенным
            $display("FAIL: LED остался включённым");  // ошибка
            errors = errors + 1;  // увеличиваем счётчик ошибок
        end

        if (errors == 0) $display("PASS best1=%0d best3=%0d", best1, best3);  // итоговый PASS
        else $fatal(1, "FAIL errors=%0d", errors);  // аварийное завершение при ошибках
        $finish;  // штатное завершение симуляции
    end

    initial begin #10000000000; $fatal(1, "timeout"); end  // общий таймаут симуляции
endmodule
