// CPU Core: одноцикловый процессор
// PC -> ROM -> Control Unit -> Register File -> ALU -> RAM / блок ветвлений
module cpu_core (
    // Тактовый вход процессора
    input  wire        clk,
    // Синхронный сброс (активный высокий уровень)
    input  wire        rst,
    // Выход признака остановки процессора
    output wire        halted,
    // интерфейс Instruction ROM
    // Адрес текущей инструкции в ROM (8 бит, 256 слов)
    output wire [7:0]  rom_addr,
    // 16-битная инструкция, прочитанная из ROM
    input  wire [15:0] rom_data,
    // интерфейс Data RAM
    // Адрес слова в RAM (6 бит, 64 слова)
    output wire [5:0]  ram_addr,
    // Данные для записи в RAM (16 бит)
    output wire [15:0] ram_wdata,
    // Разрешение записи в RAM
    output wire        ram_we,
    // Данные, прочитанные из RAM (16 бит)
    input  wire [15:0] ram_rdata
);
    // --- Program Counter ---
    // Текущий счётчик команд
    reg  [7:0] pc;
    // Следующее значение счётчика команд
    wire [7:0] pc_next;
    // Внутренний сигнал остановки процессора
    wire       halt_int;

    // Текущий PC подаётся на адресный вход ROM
    assign rom_addr = pc;
    // Наружу выводится признак остановки
    assign halted   = halt_int;

    // --- Извлечение полей инструкции ---
    // Текущая инструкция из ROM
    wire [15:0] instr     = rom_data;
    // Поле opcode: биты [15:12]
    wire [3:0]  opcode    = instr[15:12];
    // Поле регистра назначения Rd: биты [11:9]
    wire [2:0]  f_rd      = instr[11:9];
    // Поле первого регистра-источника Rs: биты [8:6]
    wire [2:0]  f_rs      = instr[8:6];
    // Поле второго регистра-источника Rt: биты [5:3]
    wire [2:0]  f_rt      = instr[5:3];
    // Младшие 9 бит инструкции как непосредственное значение
    wire [8:0]  imm9_raw  = instr[8:0];
    // Младшие 6 бит инструкции как смещение/непосредственное значение
    wire [5:0]  imm6_raw  = instr[5:0];
    // Младшие 8 бит инструкции как абсолютный адрес JUMP
    wire [7:0]  jmp_addr  = instr[7:0];
    // Младшие 6 бит инструкции как относительное смещение перехода
    wire [5:0]  br_off    = instr[5:0];

    // Знаковое расширение imm9 до 16 бит
    wire [15:0] imm9_sext = {{7{imm9_raw[8]}},  imm9_raw};
    // Знаковое расширение imm6 до 16 бит
    wire [15:0] imm6_sext = {{10{imm6_raw[5]}}, imm6_raw};
    // Знаковое расширение смещения перехода до 16 бит
    wire [15:0] off_sext  = {{10{br_off[5]}},   br_off};

    // --- Control Unit ---
    // Управляющие сигналы, формируемые блоком управления
    wire       reg_we, mem_re, mem_we, alu_b_imm;
    // Выбор источника данных для записи в регистровый файл
    wire [1:0] wd_sel;
    // Признаки переходов и остановки
    wire       is_branch_eq, is_branch_ne, is_jump, is_halt;
    // Код операции для ALU
    wire [3:0] alu_op;

    // Экземпляр блока управления
    control_unit u_ctrl (
        .opcode       (opcode),       // код операции текущей инструкции
        .reg_we       (reg_we),       // разрешение записи в RF
        .mem_re       (mem_re),       // разрешение чтения RAM
        .mem_we       (mem_we),       // разрешение записи в RAM
        .wd_sel       (wd_sel),       // выбор источника данных для RF
        .alu_b_imm    (alu_b_imm),    // выбор imm6 вторым операндом ALU
        .is_branch_eq (is_branch_eq), // признак перехода BEQ
        .is_branch_ne (is_branch_ne), // признак перехода BNE
        .is_jump      (is_jump),      // признак перехода JUMP
        .is_halt      (is_halt),      // признак остановки HALT
        .alu_op       (alu_op)        // код операции для ALU
    );

    // Остановка процессора определяется сигналом HALT
    assign halt_int = is_halt;

    // --- Register File ---
    // порт1: rs (R-тип) / база (LOAD, STORE)
    // порт2: rt (R-тип) / данные STORE
    // порт3: rs ветвления (поле [11:9])
    // Для STORE данные находятся в поле [11:9] (f_rd), иначе читается f_rt
    wire [2:0]  raddr2 = (opcode == 4'b1011) ? f_rd : f_rt; // STORE: данные в [11:9]
    // Значения, прочитанные из трёх портов RF
    wire [15:0] rs_val, rt_val, rs_br_val;
    // Данные, которые будут записаны в выбранный регистр
    wire [15:0] wd_data;

    // Экземпляр регистрового файла (8 x 16 бит)
    regfile u_rf (
        .clk    (clk),               // тактовый сигнал
        .rst    (rst),               // сброс регистров
        .we     (reg_we),            // разрешение записи
        .waddr  (f_rd),              // адрес регистра назначения
        .wdata  (wd_data),           // записываемое значение
        .raddr1 (f_rs),              // адрес первого порта чтения (Rs)
        .raddr2 (raddr2),            // адрес второго порта (Rt или поле STORE)
        .raddr3 (f_rd),              // адрес третьего порта (поле [11:9])
        .rdata1 (rs_val),            // значение первого порта (Rs)
        .rdata2 (rt_val),            // значение второго порта (Rt/данные STORE)
        .rdata3 (rs_br_val)          // значение третьего порта (для переходов)
    );

    // --- ALU ---
    // Второй операнд ALU: imm6 для LOAD/STORE, иначе Rt
    wire [15:0] alu_b = alu_b_imm ? imm6_sext : rt_val;
    // Результат работы ALU
    wire [15:0] alu_y;

    // Экземпляр ALU: первый операнд всегда Rs
    alu u_alu (
        .a  (rs_val),                // первый операнд — значение Rs
        .b  (alu_b),                 // второй операнд — Rt или imm6
        .op (alu_op),                // код операции
        .y  (alu_y)                  // результат операции
    );

    // --- Data RAM ---
    // Младшие 6 бит результата ALU задают адрес в RAM
    assign ram_addr  = alu_y[5:0];
    // Данные для записи в RAM берутся со второго порта RF (Rt или поле STORE)
    assign ram_wdata = rt_val;
    // Запись в RAM разрешена только вне сброса и остановки
    assign ram_we    = mem_we & ~rst & ~halt_int;

    // --- Мультиплексор записи в RF ---
    // Выбираем: imm9_sext для LI, ram_rdata для LOAD, иначе результат ALU
    assign wd_data = (wd_sel == 2'b01) ? imm9_sext :
                     (wd_sel == 2'b10) ? ram_rdata : alu_y;

    // --- Выбор следующего PC ---
    // Условие выполнения условного перехода (сравнение двух регистров)
    wire branch_taken = (is_branch_eq && (rs_br_val == rs_val)) ||
                        (is_branch_ne && (rs_br_val != rs_val));
    // rs_br_val = regs[f_rd] (поле [11:9]), rs_val = regs[f_rs] (поле [8:6])

    // Вычисляем следующее значение PC: при HALT стоим, при JUMP — адрес,
    // при выполненном условии — относительный переход, иначе pc + 1
    assign pc_next = halt_int   ? pc :
                     is_jump    ? jmp_addr :
                     branch_taken ? (pc + 8'd1 + off_sext[7:0]) :
                                    (pc + 8'd1);

    // Синхронное обновление PC по переднему фронту тактового сигнала
    always @(posedge clk) begin
        // При сбросе PC обнуляется
        if (rst)
            pc <= 8'h00;
        // Иначе загружается вычисленное следующее значение
        else
            pc <= pc_next;
    end
// Конец модуля процессорного ядра
endmodule
