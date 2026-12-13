`timescale 1ns / 1ps
// SoC top level: CPU + Instruction ROM + Data RAM + MMIO LED.
// MMIO: адрес 0xF0 — регистр светодиода (запись — младший бит, чтение — значение).
// Адреса 0x00..0xEF — Data RAM.
module soc_top #(
    parameter ROM_FILE = "sw/prog.hex",
    parameter RAM_FILE = "sw/ram.hex"
) (
    input  wire clk,
    input  wire rst,
    output wire halted,
    output wire led
);
    localparam LED_ADDR = 8'hF0;

    wire [8:0]  rom_addr;
    wire [31:0] rom_data;
    wire [7:0]  mem_addr;
    wire [15:0] mem_wdata;
    wire        mem_we;
    wire        mem_re;
    wire [15:0] mem_rdata;
    wire [15:0] ram_rdata;
    wire        ram_we;

    reg  led_r;

    rom #(.ROM_FILE(ROM_FILE)) u_rom (
        .addr (rom_addr),
        .data (rom_data)
    );

    assign ram_we = mem_we && (mem_addr < LED_ADDR);

    ram #(.RAM_FILE(RAM_FILE)) u_ram (
        .clk   (clk),
        .we    (ram_we),
        .addr  (mem_addr),
        .wdata (mem_wdata),
        .rdata (ram_rdata)
    );

    // LED-регистр: MMIO-запись по адресу 0xF0, асинхронный сброс
    always @(posedge clk or posedge rst) begin
        if (rst)
            led_r <= 1'b0;
        else if (mem_we && (mem_addr == LED_ADDR))
            led_r <= mem_wdata[0];
    end

    assign mem_rdata = (mem_addr == LED_ADDR) ? {15'b0, led_r} :
                       (mem_addr <  LED_ADDR) ? ram_rdata : 16'h0000;

    assign led = led_r;

    cpu_core u_cpu (
        .clk       (clk),
        .rst       (rst),
        .halted    (halted),
        .rom_addr  (rom_addr),
        .rom_data  (rom_data),
        .mem_addr  (mem_addr),
        .mem_wdata (mem_wdata),
        .mem_we    (mem_we),
        .mem_re    (mem_re),
        .mem_rdata (mem_rdata)
    );
endmodule
