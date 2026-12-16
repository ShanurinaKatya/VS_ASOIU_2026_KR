`timescale 1ns/1ps
// soc_top: верхний уровень SoC — CPU, ROM, RAM, таймер, кнопка, LED и 7-сегментный вывод.
module soc_top (
    input  wire        clk,       // тактовый сигнал 1 МГц (1 такт = 1 мкс)
    input  wire        rst,       // асинхронный сброс
    input  wire        button,    // вход кнопки (активный высокий уровень)
    output wire        halted,    // признак остановки CPU
    output reg         led,       // управление LED
    output reg  [31:0] best,      // лучший результат в микросекундах
    output wire [55:0] segments   // 8 семисегментных разрядов по 7 бит
);
    wire [8:0]  rom_addr;         // адрес инструкции для ROM
    wire [31:0] rom_data;         // инструкция, прочитанная из ROM
    wire [7:0]  mem_addr;         // адрес памяти/MMIO от CPU
    wire [15:0] mem_wdata;        // данные записи от CPU
    wire [15:0] ram_rdata;        // данные, прочитанные из RAM
    wire        mem_we;           // разрешение записи в память/MMIO
    wire        mem_re;           // разрешение чтения памяти (не используется RAM напрямую)

    reg b1, b2, prev;             // цепочка синхронизации кнопки и предыдущее значение
    reg valid;                    // флаг: результат реакции уже захвачен
    reg [31:0] tick;              // счётчик микросекунд с момента включения LED
    reg [31:0] capture;           // захваченное время реакции
    reg [15:0] lfsr;              // 16-битный генератор псевдослучайных чисел

    wire edge_up = b2 & ~prev;    // фронт нарастания синхронизированной кнопки

    // Мультиплексор чтения MMIO/RAM:
    // 0xF1 — {valid, button}, 0xF2 — lfsr, 0xF3 — старшие 16 бит capture,
    // адреса < 0xF0 — RAM, остальные — 0.
    wire [15:0] mem_rdata = mem_addr == 8'hF1 ? {14'b0, valid, b2} :
                            mem_addr == 8'hF2 ? lfsr :
                            mem_addr == 8'hF3 ? capture[31:16] :
                            mem_addr <  8'hF0 ? ram_rdata : 16'b0;

    reg [31:0] bcd_digits;        // 8 BCD-цифр результата (по 4 бита на цифру)
    reg [31:0] best_seen;         // предыдущее значение best, для которого запущено преобразование
    reg [63:0] conv_shift;        // 64-битный сдвиговый регистр double-dabble: [63:32] BCD, [31:0] binary
    reg [5:0]  conv_cnt;          // счётчик 32 тактов преобразования
    reg        conv_busy;         // флаг активного BCD-преобразования

    // Один такт double-dabble: к каждой BCD-цифре применить +3 при >=5, затем сдвинуть влево.
    wire [63:0] conv_next = {add3(conv_shift[63:32]), conv_shift[31:0]} << 1;

    rom u_rom (  // экземпляр Instruction ROM
        .addr (rom_addr),  // адрес команды от CPU
        .data (rom_data)   // 32-битная инструкция в CPU
    );

    ram u_ram (  // экземпляр Data RAM
        .clk   (clk),                              // тактовый сигнал
        .we    (mem_we && (mem_addr < 8'hF0)),     // запись только в RAM, не в MMIO
        .addr  (mem_addr),                         // адрес от CPU
        .wdata (mem_wdata),                        // данные от CPU
        .rdata (ram_rdata)                         // прочитанные данные
    );

    cpu_core u_cpu (  // экземпляр процессорного ядра
        .clk           (clk),             // тактовый сигнал
        .rst           (rst),             // сброс
        .captured_tick (capture[15:0]),   // младшие 16 бит захваченного таймера для HIGH_RES_TICK
        .halted        (halted),          // выход halted
        .rom_addr      (rom_addr),        // адрес ROM
        .rom_data      (rom_data),        // данные ROM
        .mem_addr      (mem_addr),        // адрес памяти/MMIO
        .mem_wdata     (mem_wdata),       // данные записи
        .mem_we        (mem_we),          // разрешение записи
        .mem_re        (mem_re),          // разрешение чтения
        .mem_rdata     (mem_rdata)        // прочитанные данные
    );

    // double-dabble: для каждой из 8 BCD-цифр прибавляем 3, если цифра >= 5.
    function [31:0] add3;
        input [31:0] b;  // входное 32-битное значение из 8 nibble-цифр
        integer k;       // номер обрабатываемой цифры
        begin
            for (k = 0; k < 8; k = k + 1)  // проходим все 8 цифр
                add3[k*4 +: 4] = (b[k*4 +: 4] >= 4'd5) ?   // если цифра >= 5
                                 b[k*4 +: 4] + 4'd3 :      // прибавляем 3
                                 b[k*4 +: 4];              // иначе оставляем как есть
        end
    endfunction

    // Таблица 7-сегментного кода для одной шестнадцатеричной цифры.
    function [6:0] digit;
        input [3:0] n;  // цифра 0..9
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
                default: digit = 7'b0;  // для 0xA..0xF гасим индикатор
            endcase
        end
    endfunction

    // Последовательное BCD-преобразование best за 32 такта.
    always @(posedge clk or posedge rst) begin
        if (rst) begin  // при сбросе
            best_seen <= 32'hFFFFFFFF;  // считаем, что предыдущего best нет
            conv_busy <= 1'b0;          // преобразование не активно
            conv_cnt  <= 6'd0;          // счётчик тактов обнулён
            conv_shift <= 64'd0;        // сдвиговый регистр обнулён
            bcd_digits <= 32'd0;        // BCD-результат обнулён
        end else begin
            if (best != best_seen && best != 32'hFFFFFFFF) begin  // best изменился на допустимое значение
                best_seen  <= best;          // запоминаем новое значение
                conv_shift <= {32'b0, best}; // загружаем binary-часть в младшие 32 бита
                conv_cnt   <= 6'd0;          // начинаем преобразование с нуля
                conv_busy  <= 1'b1;          // запускаем преобразование
            end else if (conv_busy) begin  // выполняем очередной шаг double-dabble
                conv_shift <= conv_next;  // сохраняем сдвинутое значение
                if (conv_cnt == 6'd31) begin  // на последнем (32-м) такте
                    conv_busy   <= 1'b0;          // завершаем преобразование
                    bcd_digits  <= conv_next[63:32];  // фиксируем старшие 32 бита как BCD
                end
                conv_cnt <= conv_cnt + 6'd1;  // увеличиваем счётчик тактов
            end
        end
    end

    // Синхронизация кнопки, таймер, захват реакции, LFSR и MMIO-регистры.
    always @(posedge clk or posedge rst) begin
        if (rst) begin  // при сбросе инициализируем все регистры
            b1 <= 1'b0;          // первый каскад синхронизатора кнопки
            b2 <= 1'b0;          // второй каскад синхронизатора кнопки
            prev <= 1'b0;        // предыдущее значение для детектора фронта
            valid <= 1'b0;       // результат ещё не захвачен
            tick <= 32'd0;       // счётчик времени обнулён
            capture <= 32'd0;    // захваченное время обнулено
            led <= 1'b0;         // LED выключен
            best <= 32'hFFFFFFFF; // лучший результат ещё не определён
            lfsr <= 16'hACE1;    // начальное состояние LFSR (не ноль)
        end else begin
            b1 <= button;        // первый каскад синхронизации кнопки
            b2 <= b1;            // второй каскад синхронизации кнопки
            prev <= b2;          // сохраняем предыдущее состояние для детектора фронта
            lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};  // шаг LFSR (полином)
            if (led && !valid) tick <= tick + 32'd1;  // считаем микросекунды, пока LED горит и нет захвата
            if (led && edge_up && !valid) begin  // фронт кнопки во время ожидания реакции
                capture <= tick;  // запоминаем текущее время реакции
                valid   <= 1'b1;  // устанавливаем флаг захвата
            end
            if (mem_we)  // если CPU пишет в память/MMIO
                case (mem_addr)  // выбираем регистр по адресу
                    8'hF0: begin  // управление LED
                        led <= mem_wdata[0];  // LED = младший бит записанного значения
                        if (mem_wdata[0]) begin  // если LED включается
                            tick  <= 32'd0;  // сбрасываем таймер
                            valid <= 1'b0;   // сбрасываем флаг захвата
                        end
                    end
                    8'hF4: best[15:0]  <= mem_wdata;  // запись младшей половины best
                    8'hF5: best[31:16] <= mem_wdata;  // запись старшей половины best
                    default: ;  // остальные адреса не относятся к MMIO-регистрам
                endcase
        end
    end

    // Формирование 8 семисегментных разрядов из BCD-цифр.
    genvar i;  // индекс разряда
    generate
        for (i = 0; i < 8; i = i + 1) begin : display_digit
            // Если best ещё не определён — все сегменты погашены;
            // иначе показываем цифру, кроме незначащих старших нулей.
            assign segments[i*7 +: 7] = (best == 32'hFFFFFFFF) ? 7'b0 :
                ((i == 0 || (bcd_digits >> (4*i)) != 0) ?
                 digit(bcd_digits[4*i +: 4]) : 7'b0);
        end
    endgenerate
endmodule
