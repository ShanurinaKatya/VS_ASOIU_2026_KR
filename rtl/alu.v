`timescale 1ns / 1ps
// ALU: арифметико-логическое устройство, 16 бит.
// op — 5-битный код операции (совпадает с полем opcode инструкции).
// Флаги Z/LT формируются в cpu_core по результату CMP/CMPI.
module alu (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire [4:0]  op,
    output reg  [15:0] y
);
    localparam OP_ADD = 5'd3;
    localparam OP_SHL = 5'd4;
    localparam OP_SHR = 5'd5;
    localparam OP_CMP = 5'd6;
    localparam OP_SUB = 5'd7;
    localparam OP_AND = 5'd8;
    localparam OP_OR  = 5'd9;
    localparam OP_XOR = 5'd10;
    localparam OP_NOT = 5'd11;

    always @* begin
        case (op)
            OP_ADD: y = a + b;
            OP_SUB: y = a - b;
            OP_AND: y = a & b;
            OP_OR:  y = a | b;
            OP_XOR: y = a ^ b;
            OP_NOT: y = ~a;
            OP_SHL: y = a << b[3:0];
            OP_SHR: y = a >> b[3:0];
            OP_CMP: y = a - b;       // используется только для флагов
            default: y = 16'h0000;
        endcase
    end
endmodule
