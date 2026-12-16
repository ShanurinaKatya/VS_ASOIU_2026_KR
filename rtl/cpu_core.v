`timescale 1ns / 1ps
// CPU Core: одноцикловый 16-битный процессор с 32-битными инструкциями.
// PC -> ROM -> Control Unit -> Register File -> ALU -> RAM / MMIO.
// WAIT останавливает PC на imm18 тактов; HALT останавливает процессор навсегда.
module cpu_core (
    input  wire        clk,           // тактовый сигнал процессора
    input  wire        rst,           // асинхронный сброс (активный высокий уровень)
    input wire [15:0] captured_tick,  // захваченное значение таймера для HIGH_RES_TICK
    output wire        halted,        // признак остановки процессора (HALT)
    // интерфейс Instruction ROM
    output wire [8:0]  rom_addr,      // адрес чтения инструкции из ROM
    input  wire [31:0] rom_data,      // 32-битная инструкция из ROM
    // интерфейс памяти / MMIO
    output wire [7:0]  mem_addr,      // адрес обращения к памяти/MMIO
    output wire [15:0] mem_wdata,     // данные для записи в память/MMIO
    output wire        mem_we,        // разрешение записи в память/MMIO
    output wire        mem_re,        // разрешение чтения памяти/MMIO
    input  wire [15:0] mem_rdata      // прочитанные данные из памяти/MMIO
);
    // --- Program Counter и состояние ожидания ---
    reg  [8:0]  pc;         // счётчик команд (адрес в ROM, 9 бит)
    reg         halted_r;   // внутренний регистр флага остановки процессора
    reg         wait_busy;  // флаг активного ожидания WAIT
    reg  [17:0] wait_cnt;   // оставшееся число тактов ожидания
    reg         z_flag;     // флаг нуля (результат сравнения равен нулю)
    reg         lt_flag;    // флаг «меньше» (знаковое сравнение)

    assign rom_addr = pc;       // адрес ROM всегда равен текущему PC
    assign halted   = halted_r; // выдаём наружу флаг остановки

    // --- Поля инструкции: [31:27] op | [26:24] rd | [23:21] rs | [20:18] rt | [17:0] imm ---
    wire [4:0]  opcode = rom_data[31:27];  // код операции из старших 5 бит
    wire [2:0]  f_rd   = rom_data[26:24];  // номер регистра назначения rd
    wire [2:0]  f_rs   = rom_data[23:21];  // номер первого исходного регистра rs
    wire [2:0]  f_rt   = rom_data[20:18];  // номер второго исходного регистра rt
    wire [17:0] imm18  = rom_data[17:0];   // 18-битное непосредственное значение/адрес

    wire [15:0] imm16  = imm18[15:0];  // младшие 16 бит непосредственного значения
    wire [8:0]  target = imm18[8:0];   // 9-битный абсолютный адрес перехода

    // --- Control Unit ---
    wire       reg_we, mem_we_c, alu_b_imm, set_flags;  // управляющие сигналы записи и ALU
    wire       is_bz, is_bne, is_blt, is_bge, is_jump, is_wait, is_halt;  // признаки инструкций
    wire [1:0] wd_sel;  // выбор источника данных для записи в регистровый файл
    wire [4:0] alu_op;  // код операции для ALU
    wire       mem_re_c; // внутренний сигнал чтения памяти от control_unit

    control_unit u_ctrl (  // экземпляр устройства управления
        .opcode      (opcode),      // подаём код операции из инструкции
        .reg_we      (reg_we),      // получаем разрешение записи в RF
        .mem_re      (mem_re_c),    // получаем разрешение чтения памяти
        .mem_we      (mem_we_c),    // получаем разрешение записи в память
        .wd_sel      (wd_sel),      // получаем выбор источника записи RF
        .alu_b_imm   (alu_b_imm),   // получаем выбор второго операнда ALU
        .set_flags   (set_flags),   // получаем разрешение обновления флагов
        .is_bz       (is_bz),       // признак BZ
        .is_bne      (is_bne),      // признак BNE
        .is_blt      (is_blt),      // признак BLT
        .is_bge      (is_bge),      // признак BGE
        .is_jump     (is_jump),     // признак JUMP
        .is_wait     (is_wait),     // признак WAIT
        .is_halt     (is_halt),     // признак HALT
        .alu_op      (alu_op)       // код операции ALU
    );

    // --- Register File ---
    // порт1: rs (R-тип) / адрес (LOAD, STORE)
    // порт2: rt (R-тип)
    // порт3: rd (источник CMPI)
    wire [15:0] rs_val, rt_val, rd_val;  // значения, прочитанные из регистров
    wire [15:0] wd_data;                 // данные, записываемые в регистровый файл

    // Разрешаем запись в RF для обычных инструкций и для HIGH_RES_TICK (opcode 21),
    // но блокируем её при сбросе, остановке и во время WAIT.
    wire rf_we = (reg_we | (opcode == 5'd21)) & ~rst & ~halted_r & ~wait_busy;

    regfile u_rf (  // экземпляр регистрового файла
        .clk    (clk),      // тактовый сигнал
        .rst    (rst),      // асинхронный сброс
        .we     (rf_we),    // разрешение записи в регистр
        .waddr  (f_rd),     // регистр назначения Rd
        .wdata  (wd_data),  // записываемые данные
        .raddr1 (f_rs),     // адрес первого порта чтения (rs)
        .raddr2 (f_rt),     // адрес второго порта чтения (rt)
        .raddr3 (f_rd),     // адрес третьего порта чтения (rd)
        .rdata1 (rs_val),   // значение rs
        .rdata2 (rt_val),   // значение rt
        .rdata3 (rd_val)    // значение rd
    );

    // --- ALU ---
    wire [15:0] alu_a = alu_b_imm ? rd_val : rs_val;  // CMPI: Rd, imm; иначе первый операнд rs
    wire [15:0] alu_b = alu_b_imm ? imm16 : rt_val;   // CMPI: imm16; иначе второй операнд rt
    wire [15:0] alu_y;  // результат ALU

    alu u_alu (  // экземпляр арифметико-логического устройства
        .a  (alu_a),   // первый операнд
        .b  (alu_b),   // второй операнд
        .op (alu_op),  // код операции
        .y  (alu_y)    // результат
    );

    // --- Память / MMIO ---
    assign mem_addr  = rs_val[7:0];  // младшие 8 бит Rs — адрес памяти/MMIO
    assign mem_wdata = rd_val;       // Rd — данные для записи в память/MMIO
    assign mem_we    = mem_we_c & ~rst & ~halted_r & ~wait_busy;  // запись только в активном состоянии
    assign mem_re    = mem_re_c & ~rst & ~halted_r & ~wait_busy;  // чтение только в активном состоянии

    // --- Мультиплексор записи в RF ---
    // HIGH_RES_TICK (opcode 21) пишет captured_tick; для остальных — imm16, память или ALU.
    assign wd_data = (opcode == 5'd21) ? captured_tick : (wd_sel == 2'b01) ? imm16 :
                     (wd_sel == 2'b10) ? mem_rdata : alu_y;

    // --- Сравнение и ветвления ---
    wire cmp_eq = (alu_a == alu_b);                    // равенство операндов
    wire cmp_lt = ($signed(alu_a) < $signed(alu_b));   // знаковое «меньше»
    wire branch_taken = (is_bz  &&  z_flag) ||         // условие BZ: Z == 1
                        (is_bne && !z_flag) ||         // условие BNE: Z == 0
                        (is_blt &&  lt_flag) ||        // условие BLT: LT == 1
                        (is_bge && !lt_flag);          // условие BGE: LT == 0

    // --- Следующее состояние ---
    always @(posedge clk or posedge rst) begin  // синхронное обновление состояния, асинхронный сброс
        if (rst) begin  // при сбросе обнуляем всё состояние
            pc        <= 9'd0;    // PC начинаем с адреса 0
            halted_r  <= 1'b0;    // процессор не остановлен
            wait_busy <= 1'b0;    // ожидание WAIT не активно
            wait_cnt  <= 18'd0;   // счётчик ожидания обнулён
            z_flag    <= 1'b0;    // флаг Z сброшен
            lt_flag   <= 1'b0;    // флаг LT сброшен
        end else if (halted_r) begin  // если процессор остановлен
            // остановлен навсегда: состояние не меняется
        end else if (wait_busy) begin  // если выполняется WAIT
            if (wait_cnt == 18'd1)  // на последнем такте ожидания
                wait_busy <= 1'b0;  // снимаем флаг ожидания
            else  // если осталось больше одного такта
                wait_cnt <= wait_cnt - 18'd1;  // уменьшаем счётчик ожидания
        end else begin  // обычное выполнение инструкции
            if (set_flags) begin  // если инструкция обновляет флаги
                z_flag  <= cmp_eq;   // сохраняем флаг равенства
                lt_flag <= cmp_lt;   // сохраняем флаг «меньше»
            end

            if (is_halt) begin  // HALT: остановить процессор
                halted_r <= 1'b1;  // устанавливаем флаг остановки
            end else if (is_wait) begin  // WAIT: пропустить imm18 тактов
                pc <= pc + 9'd1;  // переходим к следующей инструкции сразу
                if (imm18 != 18'd0) begin  // если задержка ненулевая
                    wait_busy <= 1'b1;     // включаем режим ожидания
                    wait_cnt  <= imm18;    // загружаем число тактов ожидания
                end
            end else if (is_jump || branch_taken) begin  // JUMP или выполненное условие ветвления
                pc <= target;  // загружаем абсолютный адрес перехода
            end else begin  // обычная последовательная инструкция
                pc <= pc + 9'd1;  // переходим к следующей команде
            end
        end
    end
endmodule
