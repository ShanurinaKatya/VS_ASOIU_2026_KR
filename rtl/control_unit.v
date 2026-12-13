`timescale 1ns / 1ps
// Control Unit: декодер 5-битного opcode -> управляющие сигналы.
// Ветвления абсолютные: целевой адрес берётся из imm18.
module control_unit (
    input  wire [4:0] opcode,
    output reg        reg_we,      // запись в регистровый файл
    output reg        mem_re,      // чтение памяти (LOAD)
    output reg        mem_we,      // запись в память (STORE / LED MMIO)
    output reg  [1:0] wd_sel,      // 00 = ALU, 01 = imm18[15:0], 10 = память
    output reg        alu_b_imm,   // 1: второй операнд ALU = imm18[15:0]
    output reg        set_flags,   // CMP/CMPI обновляют Z/LT
    output reg        is_bz,
    output reg        is_bne,
    output reg        is_blt,
    output reg        is_bge,
    output reg        is_jump,
    output reg        is_wait,
    output reg        is_halt,
    output reg  [4:0] alu_op
);
    localparam OP_NOP   = 5'd0;
    localparam OP_LI    = 5'd1;
    localparam OP_CMPI  = 5'd2;
    localparam OP_ADD   = 5'd3;
    localparam OP_SHL   = 5'd4;
    localparam OP_SHR   = 5'd5;
    localparam OP_CMP   = 5'd6;
    localparam OP_SUB   = 5'd7;
    localparam OP_AND   = 5'd8;
    localparam OP_OR    = 5'd9;
    localparam OP_XOR   = 5'd10;
    localparam OP_NOT   = 5'd11;
    localparam OP_LOAD  = 5'd12;
    localparam OP_STORE = 5'd13;
    localparam OP_BZ    = 5'd14;
    localparam OP_BNE   = 5'd15;
    localparam OP_BLT   = 5'd16;
    localparam OP_BGE   = 5'd17;
    localparam OP_JUMP  = 5'd18;
    localparam OP_WAIT  = 5'd19;
    localparam OP_HALT  = 5'd20;

    always @* begin
        reg_we     = 1'b0;
        mem_re     = 1'b0;
        mem_we     = 1'b0;
        wd_sel     = 2'b00;
        alu_b_imm  = 1'b0;
        set_flags  = 1'b0;
        is_bz      = 1'b0;
        is_bne     = 1'b0;
        is_blt     = 1'b0;
        is_bge     = 1'b0;
        is_jump    = 1'b0;
        is_wait    = 1'b0;
        is_halt    = 1'b0;
        alu_op     = opcode;

        case (opcode)
            OP_LI: begin
                reg_we = 1'b1;
                wd_sel = 2'b01;
            end
            OP_CMPI: begin
                set_flags = 1'b1;
                alu_b_imm = 1'b1;
                alu_op    = OP_CMP;
            end
            OP_ADD, OP_SHL, OP_SHR, OP_SUB, OP_AND, OP_OR, OP_XOR, OP_NOT: begin
                reg_we = 1'b1;
                wd_sel = 2'b00;
            end
            OP_CMP: begin
                set_flags = 1'b1;
                alu_op    = OP_CMP;
            end
            OP_LOAD: begin
                reg_we = 1'b1;
                mem_re = 1'b1;
                wd_sel = 2'b10;
            end
            OP_STORE: begin
                mem_we = 1'b1;
            end
            OP_BZ:   is_bz   = 1'b1;
            OP_BNE:  is_bne  = 1'b1;
            OP_BLT:  is_blt  = 1'b1;
            OP_BGE:  is_bge  = 1'b1;
            OP_JUMP: is_jump = 1'b1;
            OP_WAIT: is_wait = 1'b1;
            OP_HALT: is_halt = 1'b1;
            default: ; // NOP
        endcase
    end
endmodule
