`timescale 1ns / 1ps
// Data RAM: 240 x 16 (0x00..0xEF), комбинаторное чтение, синхронная запись.
// Начальное содержимое (строка + таблица Морзе) загружается из sw/ram.hex.
module ram #(
    parameter RAM_FILE = "sw/ram.hex"
) (
    input  wire        clk,
    input  wire        we,
    input  wire [7:0]  addr,
    input  wire [15:0] wdata,
    output wire [15:0] rdata
);
    reg [15:0] mem [0:239];
    integer k;

    initial begin
        for (k = 0; k < 240; k = k + 1)
            mem[k] = 16'h0000;
        $readmemh(RAM_FILE, mem);
    end

    assign rdata = (addr < 8'd240) ? mem[addr] : 16'h0000;

    always @(posedge clk) begin
        if (we && (addr < 8'd240))
            mem[addr] <= wdata;
    end
endmodule
