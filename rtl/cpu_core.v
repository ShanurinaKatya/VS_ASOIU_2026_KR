`timescale 1ns / 1ps
// CPU Core: одноцикловый 16-битный процессор с 32-битными инструкциями.
// PC -> ROM -> Control Unit -> Register File -> ALU -> RAM / MMIO.
// WAIT останавливает PC на imm18 тактов; HALT останавливает процессор навсегда.
module cpu_core (
    // Тактовый вход процессора
    input  wire        clk,
    // Асинхронный сброс (активный высокий уровень)
    input  wire        rst,
    // Выход признака остановки процессора
    output wire        halted,
    // интерфейс Instruction ROM
    // Адрес текущей инструкции в ROM
    output wire [8:0]  rom_addr,
    // 32-битная инструкция, прочитанная из ROM
    input  wire [31:0] rom_data,
    // интерфейс памяти / MMIO
    // Адрес байта/слова памяти (младшие 8 бит Rs)
    output wire [7:0]  mem_addr,
    // Данные для записи в память/MMIO
    output wire [15:0] mem_wdata,
    // Разрешение записи в память/MMIO
    output wire        mem_we,
    // Разрешение чтения из памяти/MMIO
    output wire        mem_re,
    // Данные, прочитанные из памяти/MMIO
    input  wire [15:0] mem_rdata
);
    // --- Program Counter и состояние ожидания ---
    reg  [8:0]  pc;         // счётчик команд (9 бит для 512 слов ROM)
    reg         halted_r;   // флаг остановки после HALT
    reg         wait_busy;  // флаг выполнения инструкции WAIT
    reg  [17:0] wait_cnt;   // оставшееся число тактов ожидания
    reg         z_flag;     // флаг нуля результата CMP/CMPI
    reg         lt_flag;    // флаг знака (a < b) для CMP/CMPI

    // Текущий PC подаётся на адресный вход ROM
    assign rom_addr = pc;
    // Наружу выводится защёлкнутый признак остановки
    assign halted   = halted_r;

    // --- Поля инструкции: [31:27] op | [26:24] rd | [23:21] rs | [20:18] rt | [17:0] imm ---
    // Извлекаем 5-битный код операции из старших битов инструкции
    wire [4:0]  opcode = rom_data[31:27];
    // Извлекаем номер регистра назначения Rd
    wire [2:0]  f_rd   = rom_data[26:24];
    // Извлекаем номер первого регистра-источника Rs
    wire [2:0]  f_rs   = rom_data[23:21];
    // Извлекаем номер второго регистра-источника Rt
    wire [2:0]  f_rt   = rom_data[20:18];
    // Извлекаем 18-битное непосредственное значение/адрес
    wire [17:0] imm18  = rom_data[17:0];

    // Младшие 16 бит imm18 используются как непосредственное значение
    wire [15:0] imm16  = imm18[15:0];
    // Младшие 9 бит imm18 используются как адрес перехода в ROM
    wire [8:0]  target = imm18[8:0];

    // --- Control Unit ---
    // Управляющие сигналы, формируемые декодером инструкции
    wire       reg_we, mem_we_c, alu_b_imm, set_flags;
    // Признаки инструкций переходов, ожидания и остановки
    wire       is_bz, is_bne, is_blt, is_bge, is_jump, is_wait, is_halt;
    // Выбор источника записи в RF (2 бита)
    wire [1:0] wd_sel;
    // Код операции для ALU (5 бит)
    wire [4:0] alu_op;
    // Внутренний сигнал разрешения чтения памяти
    wire       mem_re_c;

    // Экземпляр блока управления: декодирует opcode в управляющие сигналы
    control_unit u_ctrl (
        .opcode      (opcode),      // код операции текущей инструкции
        .reg_we      (reg_we),      // разрешение записи в регистровый файл
        .mem_re      (mem_re_c),    // разрешение чтения памяти
        .mem_we      (mem_we_c),    // разрешение записи в память
        .wd_sel      (wd_sel),      // выбор источника данных для RF
        .alu_b_imm   (alu_b_imm),   // выбор непосредственного операнда ALU
        .set_flags   (set_flags),   // разрешение обновления флагов
        .is_bz       (is_bz),       // признак инструкции BZ
        .is_bne      (is_bne),      // признак инструкции BNE
        .is_blt      (is_blt),      // признак инструкции BLT
        .is_bge      (is_bge),      // признак инструкции BGE
        .is_jump     (is_jump),     // признак инструкции JUMP
        .is_wait     (is_wait),     // признак инструкции WAIT
        .is_halt     (is_halt),     // признак инструкции HALT
        .alu_op      (alu_op)       // код операции для ALU
    );

    // --- Register File ---
    // порт1: rs (R-тип) / адрес (LOAD, STORE)
    // порт2: rt (R-тип)
    // порт3: rd (источник CMPI)
    // Значения, прочитанные из трёх портов регистрового файла
    wire [15:0] rs_val, rt_val, rd_val;
    // Данные, которые будут записаны в выбранный регистр
    wire [15:0] wd_data;

    // Запись в RF разрешена только вне сброса, остановки и ожидания WAIT
    wire rf_we = reg_we & ~rst & ~halted_r & ~wait_busy;

    // Экземпляр регистрового файла: 8 регистров по 16 бит
    regfile u_rf (
        .clk    (clk),              // тактовый сигнал записи
        .rst    (rst),              // асинхронный сброс регистров
        .we     (rf_we),            // разрешение записи
        .waddr  (f_rd),             // адрес регистра назначения
        .wdata  (wd_data),          // записываемое значение
        .raddr1 (f_rs),             // адрес первого порта чтения
        .raddr2 (f_rt),             // адрес второго порта чтения
        .raddr3 (f_rd),             // адрес третьего порта чтения
        .rdata1 (rs_val),           // значение Rs
        .rdata2 (rt_val),           // значение Rt
        .rdata3 (rd_val)            // значение Rd
    );

    // --- ALU ---
    // Первый операнд ALU: для CMPI это Rd, для остальных — Rs
    wire [15:0] alu_a = alu_b_imm ? rd_val : rs_val; // CMPI: Rd, imm
    // Второй операнд ALU: imm16 для CMPI, иначе Rt
    wire [15:0] alu_b = alu_b_imm ? imm16 : rt_val;
    // Результат работы ALU
    wire [15:0] alu_y;

    // Экземпляр ALU: выполняет операцию, заданную кодом alu_op
    alu u_alu (
        .a  (alu_a),                // первый операнд
        .b  (alu_b),                // второй операнд
        .op (alu_op),               // код операции
        .y  (alu_y)                 // результат
    );

    // --- Память / MMIO ---
    // Младшие 8 бит Rs задают адрес памяти или MMIO
    assign mem_addr  = rs_val[7:0];
    // Для STORE значение Rd является записываемым данным
    assign mem_wdata = rd_val;
    // Запись в память разрешена только вне сброса/остановки/ожидания
    assign mem_we    = mem_we_c & ~rst & ~halted_r & ~wait_busy;
    // Чтение памяти разрешено только вне сброса/остановки/ожидания
    assign mem_re    = mem_re_c & ~rst & ~halted_r & ~wait_busy;

    // --- Мультиплексор записи в RF ---
    // Выбираем: imm16 для LI, mem_rdata для LOAD, иначе результат ALU
    assign wd_data = (wd_sel == 2'b01) ? imm16 :
                     (wd_sel == 2'b10) ? mem_rdata : alu_y;

    // --- Сравнение и ветвления ---
    // Признак равенства операндов ALU
    wire cmp_eq = (alu_a == alu_b);
    // Признак знакового сравнения a < b
    wire cmp_lt = ($signed(alu_a) < $signed(alu_b));
    // Условие выполнения условного перехода
    wire branch_taken = (is_bz  &&  z_flag) ||
                        (is_bne && !z_flag) ||
                        (is_blt &&  lt_flag) ||
                        (is_bge && !lt_flag);

    // --- Следующее состояние ---
    // Синхронное обновление PC, флагов и счётчика ожидания
    always @(posedge clk or posedge rst) begin
        // Асинхронный сброс всех регистров состояния
        if (rst) begin
            pc        <= 9'd0;      // PC начинает с адреса 0
            halted_r  <= 1'b0;      // процессор не остановлен
            wait_busy <= 1'b0;      // ожидание не активно
            wait_cnt  <= 18'd0;     // счётчик ожидания обнулён
            z_flag    <= 1'b0;      // флаг Z сброшен
            lt_flag   <= 1'b0;      // флаг LT сброшен
        end else if (halted_r) begin
            // остановлен навсегда: состояние не меняется
        end else if (wait_busy) begin
            // В режиме WAIT уменьшаем счётчик на каждом такте
            if (wait_cnt == 18'd1)
                wait_busy <= 1'b0;  // последний такт ожидания завершён
            else
                wait_cnt <= wait_cnt - 18'd1; // продолжаем обратный отсчёт
        end else begin
            // Обновляем флаги только для CMP/CMPI
            if (set_flags) begin
                z_flag  <= cmp_eq;  // Z=1, если операнды равны
                lt_flag <= cmp_lt;  // LT=1, если a < b (знаково)
            end

            // Формируем следующее значение PC в зависимости от инструкции
            if (is_halt) begin
                halted_r <= 1'b1;   // перевод процессора в остановленное состояние
            end else if (is_wait) begin
                pc <= pc + 9'd1;    // переходим к следующей инструкции
                if (imm18 != 18'd0) begin
                    wait_busy <= 1'b1; // включаем режим ожидания
                    wait_cnt  <= imm18; // загружаем число тактов ожидания
                end
            end else if (is_jump || branch_taken) begin
                pc <= target;       // переход на абсолютный адрес из imm18
            end else begin
                pc <= pc + 9'd1;    // обычное последовательное выполнение
            end
        end
    end
endmodule
