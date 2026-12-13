`timescale 1ns / 1ps
// Instruction ROM: 512 x 32, комбинаторное чтение, загрузка через $readmemh.
module rom #(
    parameter ROM_FILE = "sw/prog.hex"
) (
    input  wire [8:0]  addr,
    output wire [31:0] data
);
    reg [31:0] mem [0:511];
    integer k;

    initial begin
        for (k = 0; k < 512; k = k + 1)
            mem[k] = 32'h0000_0000;     // NOP
        $readmemh(ROM_FILE, mem);
    end

    assign data = mem[addr];
endmodule
