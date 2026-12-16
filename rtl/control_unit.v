`timescale 1ns / 1ps
// Control Unit: декодер 5-битного opcode -> управляющие сигналы.
// Ветвления абсолютные: целевой адрес берётся из imm18.
module control_unit (
    input  wire [4:0] opcode,    // 5-битный код операции из инструкции
    output reg        reg_we,    // запись в регистровый файл
    output reg        mem_re,    // чтение памяти (LOAD)
    output reg        mem_we,    // запись в память (STORE / LED MMIO)
    output reg  [1:0] wd_sel,    // 00 = ALU, 01 = imm18[15:0], 10 = память
    output reg        alu_b_imm, // 1: второй операнд ALU = imm18[15:0]
    output reg        set_flags, // CMP/CMPI обновляют Z/LT
    output reg        is_bz,     // признак инструкции BZ
    output reg        is_bne,    // признак инструкции BNE
    output reg        is_blt,    // признак инструкции BLT
    output reg        is_bge,    // признак инструкции BGE
    output reg        is_jump,   // признак инструкции JUMP
    output reg        is_wait,   // признак инструкции WAIT
    output reg        is_halt,   // признак инструкции HALT
    output reg  [4:0] alu_op     // код операции для ALU
);
    localparam OP_NOP   = 5'd0;   // код NOP
    localparam OP_LI    = 5'd1;   // код LI
    localparam OP_CMPI  = 5'd2;   // код CMPI
    localparam OP_ADD   = 5'd3;   // код ADD
    localparam OP_SHL   = 5'd4;   // код SHL
    localparam OP_SHR   = 5'd5;   // код SHR
    localparam OP_CMP   = 5'd6;   // код CMP
    localparam OP_SUB   = 5'd7;   // код SUB
    localparam OP_AND   = 5'd8;   // код AND
    localparam OP_OR    = 5'd9;   // код OR
    localparam OP_XOR   = 5'd10;  // код XOR
    localparam OP_NOT   = 5'd11;  // код NOT
    localparam OP_LOAD  = 5'd12;  // код LOAD
    localparam OP_STORE = 5'd13;  // код STORE
    localparam OP_BZ    = 5'd14;  // код BZ
    localparam OP_BNE   = 5'd15;  // код BNE
    localparam OP_BLT   = 5'd16;  // код BLT
    localparam OP_BGE   = 5'd17;  // код BGE
    localparam OP_JUMP  = 5'd18;  // код JUMP
    localparam OP_WAIT  = 5'd19;  // код WAIT
    localparam OP_HALT  = 5'd20;  // код HALT

    always @* begin  // комбинационное формирование управляющих сигналов
        reg_we     = 1'b0;       // по умолчанию запись в RF запрещена
        mem_re     = 1'b0;       // по умолчанию чтение памяти запрещено
        mem_we     = 1'b0;       // по умолчанию запись в память запрещена
        wd_sel     = 2'b00;      // по умолчанию источник записи RF — ALU
        alu_b_imm  = 1'b0;       // по умолчанию второй операнд ALU — регистр
        set_flags  = 1'b0;       // по умолчанию флаги не обновляются
        is_bz      = 1'b0;       // по умолчанию это не BZ
        is_bne     = 1'b0;       // по умолчанию это не BNE
        is_blt     = 1'b0;       // по умолчанию это не BLT
        is_bge     = 1'b0;       // по умолчанию это не BGE
        is_jump    = 1'b0;       // по умолчанию это не JUMP
        is_wait    = 1'b0;       // по умолчанию это не WAIT
        is_halt    = 1'b0;       // по умолчанию это не HALT
        alu_op     = opcode;     // по умолчанию код операции ALU совпадает с opcode

        case (opcode)  // декодируем конкретную инструкцию
            OP_LI: begin  // LI Rd, imm18: загрузка непосредственного значения
                reg_we = 1'b1;   // разрешаем запись результата в регистр
                wd_sel = 2'b01;  // выбираем источником записи imm16
            end
            OP_CMPI: begin  // CMPI Rd, imm18: сравнение регистра с константой
                set_flags = 1'b1;  // обновляем флаги Z/LT
                alu_b_imm = 1'b1;  // вторым операндом ALU будет imm16
                alu_op    = OP_CMP; // выполняем операцию сравнения
            end
            OP_ADD, OP_SHL, OP_SHR, OP_SUB, OP_AND, OP_OR, OP_XOR, OP_NOT: begin  // R-тип операции
                reg_we = 1'b1;   // результат операции записываем в Rd
                wd_sel = 2'b00;  // источником записи выбираем ALU
            end
            OP_CMP: begin  // CMP: сравнение двух регистров
                set_flags = 1'b1;  // обновляем флаги Z/LT
                alu_op    = OP_CMP; // выполняем операцию сравнения
            end
            OP_LOAD: begin  // LOAD Rd, [Rs]: чтение из памяти/MMIO
                reg_we = 1'b1;   // записываем прочитанное значение в Rd
                mem_re = 1'b1;   // разрешаем чтение памяти
                wd_sel = 2'b10;  // источником записи выбираем данные памяти
            end
            OP_STORE: begin  // STORE Rd, [Rs]: запись в память/MMIO
                mem_we = 1'b1;   // разрешаем запись в память
            end
            OP_BZ:   is_bz   = 1'b1;  // помечаем условный переход BZ
            OP_BNE:  is_bne  = 1'b1;  // помечаем условный переход BNE
            OP_BLT:  is_blt  = 1'b1;  // помечаем условный переход BLT
            OP_BGE:  is_bge  = 1'b1;  // помечаем условный переход BGE
            OP_JUMP: is_jump = 1'b1;  // помечаем безусловный переход JUMP
            OP_WAIT: is_wait = 1'b1;  // помечаем инструкцию ожидания WAIT
            OP_HALT: is_halt = 1'b1;  // помечаем инструкцию остановки HALT
            default: ;                // для NOP и резервных кодов ничего не делаем
        endcase
    end
endmodule
