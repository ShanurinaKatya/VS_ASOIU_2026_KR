// Control Unit: декодер opcode -> управляющие сигналы
module control_unit (
    // 4-битный код операции текущей инструкции
    input  wire [3:0] opcode,
    // Разрешение записи результата в регистровый файл
    output reg        reg_we,     // запись в регистровый файл
    // Разрешение чтения RAM для инструкции LOAD
    output reg        mem_re,     // чтение RAM (для LOAD)
    // Разрешение записи в RAM для инструкции STORE
    output reg        mem_we,     // запись в RAM (для STORE)
    // Выбор источника данных для записи в RF: 00=ALU, 01=imm9, 10=RAM
    output reg [1:0]  wd_sel,     // мультиплексор данных на вход RF: 00=ALU, 01=imm9, 10=RAM
    // Выбор второго операнда ALU: imm6 вместо Rt
    output reg        alu_b_imm,  // 1: второй операнд ALU = imm6 (адресная арифметика)
    // Признак условного перехода при равенстве (BEQ)
    output reg        is_branch_eq,
    // Признак условного перехода при неравенстве (BNE)
    output reg        is_branch_ne,
    // Признак безусловного перехода (JUMP)
    output reg        is_jump,
    // Признак остановки процессора (HALT)
    output reg        is_halt,
    // Код операции, передаваемый в ALU
    output reg  [3:0] alu_op
);
    // Коды операций ISA (совпадают с полем opcode инструкции)
    localparam OP_NOP  = 4'b0000;  // пустая операция
    localparam OP_ADD  = 4'b0001;  // сложение
    localparam OP_SUB  = 4'b0010;  // вычитание
    localparam OP_AND  = 4'b0011;  // побитовое И
    localparam OP_OR   = 4'b0100;  // побитовое ИЛИ
    localparam OP_XOR  = 4'b0101;  // побитовое исключающее ИЛИ
    localparam OP_NOT  = 4'b0110;  // побитовое НЕ
    localparam OP_SHL  = 4'b0111;  // сдвиг влево
    localparam OP_SHR  = 4'b1000;  // сдвиг вправо
    localparam OP_LI   = 4'b1001;  // загрузка непосредственного значения imm9
    localparam OP_LOAD = 4'b1010;  // чтение из RAM
    localparam OP_STORE= 4'b1011;  // запись в RAM
    localparam OP_BEQ  = 4'b1100;  // переход при равенстве
    localparam OP_BNE  = 4'b1101;  // переход при неравенстве
    localparam OP_JUMP = 4'b1110;  // безусловный переход
    localparam OP_HALT = 4'b1111;  // остановка процессора

    // Комбинационный декодер: формирует управляющие сигналы по opcode
    always @* begin
        // Значения по умолчанию: все операции выключены
        reg_we       = 1'b0;       // запись в RF запрещена
        mem_re       = 1'b0;       // чтение RAM запрещено
        mem_we       = 1'b0;       // запись в RAM запрещена
        wd_sel       = 2'b00;      // по умолчанию результат берётся из ALU
        alu_b_imm    = 1'b0;       // второй операнд ALU — регистр Rt
        is_branch_eq = 1'b0;       // признак BEQ сброшен
        is_branch_ne = 1'b0;       // признак BNE сброшен
        is_jump      = 1'b0;       // признак JUMP сброшен
        is_halt      = 1'b0;       // признак HALT сброшен
        alu_op       = opcode;     // по умолчанию код ALU равен opcode

        // Декодирование конкретной операции
        case (opcode)
            // Арифметико-логические операции записывают результат ALU в Rd
            OP_ADD, OP_SUB, OP_AND, OP_OR, OP_XOR, OP_NOT, OP_SHL, OP_SHR: begin
                reg_we = 1'b1;     // разрешаем запись в регистровый файл
                wd_sel = 2'b00;    // источник данных — выход ALU
            end
            // LI: загрузка знаково-расширенного imm9 в Rd
            OP_LI: begin
                reg_we = 1'b1;     // разрешаем запись в RF
                wd_sel = 2'b01;    // источник данных — imm9_sext
            end
            // LOAD: адрес = Rs + imm6, затем чтение RAM в Rd
            OP_LOAD: begin
                reg_we    = 1'b1;  // результат чтения записывается в Rd
                mem_re    = 1'b1;  // разрешаем чтение RAM
                wd_sel    = 2'b10; // источник данных — ram_rdata
                alu_b_imm = 1'b1;  // второй операнд ALU — imm6
                alu_op    = OP_ADD;// ALU вычисляет адрес как сумму
            end
            // STORE: адрес = Rs + imm6, данные берутся из регистра
            OP_STORE: begin
                mem_we    = 1'b1;  // разрешаем запись в RAM
                alu_b_imm = 1'b1;  // второй операнд ALU — imm6
                alu_op    = OP_ADD;// ALU вычисляет адрес как сумму
            end
            // Условные и безусловный переходы, а также остановка
            OP_BEQ:  is_branch_eq = 1'b1; // переход, если операнды равны
            OP_BNE:  is_branch_ne = 1'b1; // переход, если операнды не равны
            OP_JUMP: is_jump      = 1'b1; // безусловный переход по jmp_addr
            OP_HALT: is_halt      = 1'b1; // остановка процессора
            // NOP: все управляющие сигналы остаются нулевыми
            default: ; // NOP
        // Конец выбора операции
        endcase
    // Конец комбинационного блока
    end
// Конец модуля блока управления
endmodule
