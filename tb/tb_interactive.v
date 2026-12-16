`timescale 1ns/1ps
// Обёртка для интерактивной симуляции: тактовый генератор 1 МГц
// расположен в Verilog, а не в Python. Это убирает два VPI-перехода
// на каждый такт и ускоряет мост в десятки раз.
module tb_interactive (
    input  wire        rst,       // вход сброса от cocotb
    input  wire        button,    // вход кнопки от cocotb
    output wire        halted,    // выход halted от SoC
    output wire        led,       // выход LED от SoC
    output wire [31:0] best,      // выход лучшего результата
    output wire [55:0] segments   // выход семисегментного индикатора
);
    reg clk = 1'b0;               // начальное состояние тактового сигнала
    always #500 clk = ~clk;       // период 1 мкс -> 1 такт = 1 мкс

    soc_top u_soc (  // экземпляр тестируемой системы
        .clk      (clk),       // тактовый сигнал 1 МГц
        .rst      (rst),       // сброс
        .button   (button),    // кнопка
        .halted   (halted),    // индикатор остановки
        .led      (led),       // LED
        .best     (best),      // лучший результат
        .segments (segments)   // семисегментный вывод
    );
endmodule
