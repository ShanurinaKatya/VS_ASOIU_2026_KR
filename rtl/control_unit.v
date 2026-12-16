`timescale 1ns / 1ps
// Control Unit: декодер 5-битного opcode -> управляющие сигналы.
// Ветвления абсолютные: целевой адрес берётся из imm18.
module control_unit (
    // Входной код операции из поля opcode инструкции
    input  wire [4:0] opcode,
    // Разрешение записи результата в регистровый файл
    output reg        reg_we,      // запись в регистровый файл
    // Разрешение чтения памяти для LOAD
    output reg        mem_re,      // чтение памяти (LOAD)
    // Разрешение записи в память для STORE / LED MMIO
    output reg        mem_we,      // запись в память (STORE / LED MMIO)
    // Выбор источника данных для записи в регистровый файл
    output reg  [1:0] wd_sel,      // 00 = ALU, 01 = imm18[15:0], 10 = память
    // Выбор второго операнда ALU: регистр Rt или imm16
    output reg        alu_b_imm,   // 1: второй операнд ALU = imm18[15:0]
    // Разрешение обновления флагов Z и LT
    output reg        set_flags,   // CMP/CMPI обновляют Z/LT
    // Флаги выбранной операции перехода
    output reg        is_bz,
    output reg        is_bne,
    output reg        is_blt,
    output reg        is_bge,
    output reg        is_jump,
    // Признак инструкции ожидания WAIT
    output reg        is_wait,
    // Признак инструкции остановки HALT
    output reg        is_halt,
    // Код операции для ALU
    output reg  [4:0] alu_op
);
    // Коды всех инструкций ISA (совпадают с opcode в инструкции)
    localparam OP_NOP   = 5'd0;   // пустая операция
    localparam OP_LI    = 5'd1;   // загрузка непосредственного значения
    localparam OP_CMPI  = 5'd2;   // сравнение с непосредственным значением
    localparam OP_ADD   = 5'd3;   // сложение
    localparam OP_SHL   = 5'd4;   // сдвиг влево
    localparam OP_SHR   = 5'd5;   // сдвиг вправо
    localparam OP_CMP   = 5'd6;   // сравнение регистров
    localparam OP_SUB   = 5'd7;   // вычитание
    localparam OP_AND   = 5'd8;   // побитовое И
    localparam OP_OR    = 5'd9;   // побитовое ИЛИ
    localparam OP_XOR   = 5'd10;  // побитовое исключающее ИЛИ
    localparam OP_NOT   = 5'd11;  // побитовое НЕ
    localparam OP_LOAD  = 5'd12;  // чтение из памяти
    localparam OP_STORE = 5'd13;  // запись в память
    localparam OP_BZ    = 5'd14;  // переход при Z=1
    localparam OP_BNE   = 5'd15;  // переход при Z=0
    localparam OP_BLT   = 5'd16;  // переход при LT=1
    localparam OP_BGE   = 5'd17;  // переход при LT=0
    localparam OP_JUMP  = 5'd18;  // безусловный переход
    localparam OP_WAIT  = 5'd19;  // ожидание заданного числа тактов
    localparam OP_HALT  = 5'd20;  // остановка процессора

    // Комбинационный декодер: формирует все управляющие сигналы по opcode
    always @* begin
        // Значения по умолчанию: все операции выключены
        reg_we     = 1'b0;          // запись в RF запрещена
        mem_re     = 1'b0;          // чтение памяти запрещено
        mem_we     = 1'b0;          // запись в память запрещена
        wd_sel     = 2'b00;         // по умолчанию результат берётся из ALU
        alu_b_imm  = 1'b0;          // второй операнд ALU — регистр
        set_flags  = 1'b0;          // флаги не обновляются
        is_bz      = 1'b0;          // признак BZ сброшен
        is_bne     = 1'b0;          // признак BNE сброшен
        is_blt     = 1'b0;          // признак BLT сброшен
        is_bge     = 1'b0;          // признак BGE сброшен
        is_jump    = 1'b0;          // признак JUMP сброшен
        is_wait    = 1'b0;          // признак WAIT сброшен
        is_halt    = 1'b0;          // признак HALT сброшен
        alu_op     = opcode;        // по умолчанию код ALU равен opcode

        // Декодирование конкретной инструкции
        case (opcode)
            OP_LI: begin
                reg_we = 1'b1;      // результат записывается в Rd
                wd_sel = 2'b01;     // источник результата — imm18[15:0]
            end
            OP_CMPI: begin
                set_flags = 1'b1;   // обновляем Z/LT по результату сравнения
                alu_b_imm = 1'b1;   // второй операнд ALU — imm16
                alu_op    = OP_CMP; // ALU выполняет вычитание для сравнения
            end
            OP_ADD, OP_SHL, OP_SHR, OP_SUB, OP_AND, OP_OR, OP_XOR, OP_NOT: begin
                reg_we = 1'b1;      // результат операции записывается в Rd
                wd_sel = 2'b00;     // источник результата — выход ALU
            end
            OP_CMP: begin
                set_flags = 1'b1;   // обновляем Z/LT
                alu_op    = OP_CMP; // ALU вычисляет разность для сравнения
            end
            OP_LOAD: begin
                reg_we = 1'b1;      // загруженное слово записывается в Rd
                mem_re = 1'b1;      // разрешаем чтение памяти
                wd_sel = 2'b10;     // источник результата — данные памяти
            end
            OP_STORE: begin
                mem_we = 1'b1;      // разрешаем запись в память/MMIO
            end
            OP_BZ:   is_bz   = 1'b1; // условный переход при Z=1
            OP_BNE:  is_bne  = 1'b1; // условный переход при Z=0
            OP_BLT:  is_blt  = 1'b1; // условный переход при LT=1
            OP_BGE:  is_bge  = 1'b1; // условный переход при LT=0
            OP_JUMP: is_jump = 1'b1; // безусловный переход
            OP_WAIT: is_wait = 1'b1; // ожидание заданного числа тактов
            OP_HALT: is_halt = 1'b1; // остановка процессора
            default: ; // NOP: все управляющие сигналы остаются нулевыми
        endcase
    end
endmodule
