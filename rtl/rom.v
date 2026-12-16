`timescale 1ns / 1ps
// Instruction ROM: 512 x 32, комбинаторное чтение, загрузка через $readmemh.
module rom #(
    parameter ROM_FILE = "sw/prog.hex"  // путь к файлу образа ROM
) (
    input  wire [8:0]  addr,  // адрес команды (9 бит, 0..511)
    output wire [31:0] data   // прочитанная 32-битная инструкция
);
    reg [31:0] mem [0:511];  // память ROM на 512 32-битных слов
    integer k;               // счётчик цикла инициализации

    initial begin  // начальная загрузка памяти
        for (k = 0; k < 512; k = k + 1)  // проходим по всем адресам ROM
            mem[k] = 32'h0000_0000;      // по умолчанию заполняем NOP
        $readmemh(ROM_FILE, mem);        // загружаем образ из hex-файла
    end

    assign data = mem[addr];  // комбинаторное чтение слова по адресу addr
endmodule
