`timescale 1ns/1ps
// Обёртка для интерактивной симуляции: тактовый генератор 1 МГц
// расположен в Verilog, а не в Python. Это убирает два VPI-перехода
// на каждый такт и ускоряет мост в десятки раз.
module tb_interactive (
    input  wire        rst,
    input  wire        button,
    output wire        halted,
    output wire        led,
    output wire [31:0] best,
    output wire [55:0] segments
);
    reg clk = 1'b0;
    always #500 clk = ~clk; // период 1 мкс -> 1 такт = 1 мкс

    soc_top u_soc (
        .clk      (clk),
        .rst      (rst),
        .button   (button),
        .halted   (halted),
        .led      (led),
        .best     (best),
        .segments (segments)
    );
endmodule
