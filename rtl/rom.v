`timescale 1ns / 1ps
// Instruction ROM: 512 x 32, комбинаторное чтение, загрузка через $readmemh.
module rom #(
    // Путь к файлу образа ROM (по 32-битному слову в строке)
    parameter ROM_FILE = "sw/prog.hex"
) (
    // Адрес инструкции (0..511)
    input  wire [8:0]  addr,
    // Прочитанная 32-битная инструкция
    output wire [31:0] data
);
    // Массив ROM: 512 инструкций по 32 бита
    reg [31:0] mem [0:511];
    // Переменная цикла для инициализации ROM
    integer k;

    // Инициализация ROM при старте моделирования
    initial begin
        // Сначала заполняем ROM нулями (код NOP)
        for (k = 0; k < 512; k = k + 1)
            mem[k] = 32'h0000_0000;     // NOP
        // Загружаем программу из hex-файла
        $readmemh(ROM_FILE, mem);
    end

    // Комбинаторное чтение инструкции по текущему адресу
    assign data = mem[addr];
endmodule
