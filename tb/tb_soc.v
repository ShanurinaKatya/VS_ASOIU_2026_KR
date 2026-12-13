// Тестбенч Morse Code Generator.
// 1) загружает sw/prog.hex (ROM) и sw/ram.hex (RAM);
// 2) снимает асинхронный сброс и ждёт HALT;
// 3) собирает все переключения LED и сверяет последовательность
//    ON/OFF-интервалов с эталоном для строки "SOS";
// 4) проверяет загруженную строку и таблицу Морзе в RAM;
// 5) пишет VCD для GTKWave.
`timescale 1ns / 1ps
module tb_soc;
    // Базовые длительности (в тактах) из задания варианта.
    localparam integer DOT_WAIT    = 97;
    localparam integer DASH_WAIT   = 296;
    localparam integer INTRA_WAIT  = 89;
    localparam integer LETTER_WAIT = 159;
    localparam integer WORD_WAIT   = 400;

    // Фактические длительности с учётом тактов выборки/ветвлений.
    localparam integer ON_DOT     = DOT_WAIT + 3;      // 7
    localparam integer ON_DASH    = DASH_WAIT + 4;     // 16
    localparam integer OFF_INTRA  = INTRA_WAIT + 11;   // 15
    localparam integer OFF_LETTER = LETTER_WAIT + 126;  // 51

    localparam integer CLK_PERIOD    = 10;
    localparam integer TIMEOUT       = 20000;
    localparam integer MAX_INTERVALS = 64;
    localparam integer EXP_COUNT     = 17;             // 9 ON + 8 OFF

    reg clk = 1'b0;
    reg rst = 1'b1;
    wire halted;
    wire led;

    soc_top #(
        .ROM_FILE("sw/prog.hex"),
        .RAM_FILE("sw/ram.hex")
    ) dut (
        .clk    (clk),
        .rst    (rst),
        .halted (halted),
        .led    (led)
    );

    always #(CLK_PERIOD / 2) clk = ~clk;

    // --- Сбор интервалов LED ---
    integer cap_level  [0:MAX_INTERVALS-1];
    integer cap_cycles [0:MAX_INTERVALS-1];
    integer cap_count;
    integer last_time;
    integer dur;
    reg     started;
    reg     prev_led;
    reg     cap_overflow;

    always @(led) begin
        if (!rst) begin
            if (!started) begin
                if (led) begin
                    started   = 1'b1;
                    last_time = $time;
                    prev_led  = 1'b1;
                end
            end else begin
                dur = ($time - last_time) / CLK_PERIOD;
                if (cap_count < MAX_INTERVALS) begin
                    cap_level[cap_count]  = prev_led;
                    cap_cycles[cap_count] = dur;
                    cap_count = cap_count + 1;
                end else begin
                    cap_overflow = 1'b1;
                end
                last_time = $time;
                prev_led  = led;
            end
        end
    end

    // --- Эталон: "SOS" ---
    // . = 0, - = 1; ON-интервалы чередуются с OFF-интервалами.
    integer exp_level  [0:EXP_COUNT-1];
    integer exp_cycles [0:EXP_COUNT-1];

    // --- Эталон таблицы Морзе (36 слов A..Z, 0..9) ---
    reg [15:0] exp_morse [0:35];
    reg [15:0] exp_msg   [0:3];

    integer i;
    integer errors;

    initial begin
        // Эталонные интервалы: S(...) O(---) S(...)
        exp_level[0]  = 1; exp_cycles[0]  = ON_DOT;    // S: точка
        exp_level[1]  = 0; exp_cycles[1]  = OFF_INTRA;
        exp_level[2]  = 1; exp_cycles[2]  = ON_DOT;    // S: точка
        exp_level[3]  = 0; exp_cycles[3]  = OFF_INTRA;
        exp_level[4]  = 1; exp_cycles[4]  = ON_DOT;    // S: точка
        exp_level[5]  = 0; exp_cycles[5]  = OFF_LETTER;
        exp_level[6]  = 1; exp_cycles[6]  = ON_DASH;   // O: тире
        exp_level[7]  = 0; exp_cycles[7]  = OFF_INTRA;
        exp_level[8]  = 1; exp_cycles[8]  = ON_DASH;   // O: тире
        exp_level[9]  = 0; exp_cycles[9]  = OFF_INTRA;
        exp_level[10] = 1; exp_cycles[10] = ON_DASH;   // O: тире
        exp_level[11] = 0; exp_cycles[11] = OFF_LETTER;
        exp_level[12] = 1; exp_cycles[12] = ON_DOT;    // S: точка
        exp_level[13] = 0; exp_cycles[13] = OFF_INTRA;
        exp_level[14] = 1; exp_cycles[14] = ON_DOT;    // S: точка
        exp_level[15] = 0; exp_cycles[15] = OFF_INTRA;
        exp_level[16] = 1; exp_cycles[16] = ON_DOT;    // S: точка

        exp_msg[0] = 16'h0053;  // 'S'
        exp_msg[1] = 16'h004F;  // 'O'
        exp_msg[2] = 16'h0053;  // 'S'
        exp_msg[3] = 16'h0000;  // терминатор

        exp_morse[0]  = 16'h0022; exp_morse[1]  = 16'h0014; // A B
        exp_morse[2]  = 16'h0054; exp_morse[3]  = 16'h0013; // C D
        exp_morse[4]  = 16'h0001; exp_morse[5]  = 16'h0044; // E F
        exp_morse[6]  = 16'h0033; exp_morse[7]  = 16'h0004; // G H
        exp_morse[8]  = 16'h0002; exp_morse[9]  = 16'h00E4; // I J
        exp_morse[10] = 16'h0053; exp_morse[11] = 16'h0024; // K L
        exp_morse[12] = 16'h0032; exp_morse[13] = 16'h0012; // M N
        exp_morse[14] = 16'h0073; exp_morse[15] = 16'h0064; // O P
        exp_morse[16] = 16'h00B4; exp_morse[17] = 16'h0023; // Q R
        exp_morse[18] = 16'h0003; exp_morse[19] = 16'h0011; // S T
        exp_morse[20] = 16'h0043; exp_morse[21] = 16'h0084; // U V
        exp_morse[22] = 16'h0063; exp_morse[23] = 16'h0094; // W X
        exp_morse[24] = 16'h00D4; exp_morse[25] = 16'h0034; // Y Z
        exp_morse[26] = 16'h01F5; exp_morse[27] = 16'h01E5; // 0 1
        exp_morse[28] = 16'h01C5; exp_morse[29] = 16'h0185; // 2 3
        exp_morse[30] = 16'h0105; exp_morse[31] = 16'h0005; // 4 5
        exp_morse[32] = 16'h0015; exp_morse[33] = 16'h0035; // 6 7
        exp_morse[34] = 16'h0075; exp_morse[35] = 16'h00F5; // 8 9

        cap_count    = 0;
        started      = 1'b0;
        prev_led     = 1'b0;
        last_time    = 0;
        cap_overflow = 1'b0;
    end

    // Проводы для отображения в GTKWave (массивы VCD не показывает).
    wire [15:0] ram_msg0  = dut.u_ram.mem[16'h0000];
    wire [15:0] ram_msg1  = dut.u_ram.mem[16'h0001];
    wire [15:0] ram_msg2  = dut.u_ram.mem[16'h0002];
    wire [15:0] ram_msg3  = dut.u_ram.mem[16'h0003];
    wire [15:0] ram_morse_O = dut.u_ram.mem[16'h008E]; // 'O' = 0x73
    wire [15:0] ram_morse_S = dut.u_ram.mem[16'h0092]; // 'S' = 0x03

    initial begin
        $dumpfile("sim/tb_soc.vcd");
        $dumpvars(0, tb_soc);

        repeat (4) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        // Ожидание HALT с защитой от зависания.
        for (i = 0; i < TIMEOUT && !halted; i = i + 1)
            @(posedge clk);

        @(negedge clk); // дать завершиться всем переходам LED

        if (!halted) begin
            $display("=====================================================");
            $display(" FAIL: нет HALT за %0d тактов", TIMEOUT);
            $display("=====================================================");
            $finish;
        end

        errors = 0;

        // --- Проверка .data в RAM ---
        for (i = 0; i < 4; i = i + 1) begin
            if (dut.u_ram.mem[i] !== exp_msg[i]) begin
                $display(" FAIL: RAM[%0d]=%h, ожидалось %h",
                         i, dut.u_ram.mem[i], exp_msg[i]);
                errors = errors + 1;
            end
        end
        for (i = 0; i < 36; i = i + 1) begin
            if (dut.u_ram.mem[16'h0080 + i] !== exp_morse[i]) begin
                $display(" FAIL: таблица Морзе [%0d]=%h, ожидалось %h",
                         i, dut.u_ram.mem[16'h0080 + i], exp_morse[i]);
                errors = errors + 1;
            end
        end

        // --- Проверка LED-паттерна ---
        $display("=====================================================");
        $display(" Morse Code Generator: строка \"SOS\"");
        $display(" база: точка=%0d, тире=%0d, gap=%0d, буква=%0d, слово=%0d тактов",
                 DOT_WAIT, DASH_WAIT, INTRA_WAIT, LETTER_WAIT, WORD_WAIT);
        $display(" i  LED  измерено  ожидалось");
        $display(" -- ---  --------  ---------");

        if (cap_overflow) begin
            $display(" FAIL: переполнен буфер интервалов");
            errors = errors + 1;
        end

        if (cap_count != EXP_COUNT) begin
            $display(" FAIL: интервалов %0d, ожидалось %0d",
                     cap_count, EXP_COUNT);
            errors = errors + 1;
        end

        for (i = 0; i < EXP_COUNT && i < cap_count; i = i + 1) begin
            $display(" %2d   %s    %6d      %6d",
                     i,
                     cap_level[i] ? "ON " : "OFF",
                     cap_cycles[i], exp_cycles[i]);
            if (cap_level[i] !== exp_level[i] || cap_cycles[i] !== exp_cycles[i])
                errors = errors + 1;
        end

        if (led !== 1'b0) begin
            $display(" FAIL: после HALT LED=%b, ожидался 0", led);
            errors = errors + 1;
        end

        $display("-----------------------------------------------------");
        if (errors == 0)
            $display(" PASS: LED-паттерн \"SOS\" и таблица Морзе корректны");
        else
            $display(" FAIL: ошибок = %0d", errors);
        $display("=====================================================");
        $finish;
    end

    // Трассировка инструкций для отчёта / отладки.
    always @(posedge clk) begin
        if (!rst && !halted)
            $display("t=%0t PC=%0d instr=%h op=%0d led=%b wait=%b cnt=%0d",
                     $time, dut.u_cpu.pc, dut.u_cpu.rom_data,
                     dut.u_cpu.opcode, led, dut.u_cpu.wait_busy,
                     dut.u_cpu.wait_cnt);
    end
endmodule
