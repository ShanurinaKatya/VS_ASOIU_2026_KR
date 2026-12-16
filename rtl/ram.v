`timescale 1ns / 1ps
// Data RAM: 240 x 16 (0x00..0xEF), комбинаторное чтение, синхронная запись.
// Начальное содержимое загружается из sw/ram.hex.
module ram #(
    parameter RAM_FILE = "sw/ram.hex"  // путь к файлу начального содержимого RAM
) (
    input  wire        clk,    // тактовый сигнал
    input  wire        we,     // разрешение записи
    input  wire [7:0]  addr,   // адрес (8 бит, допустим диапазон 0..239)
    input  wire [15:0] wdata,  // записываемые 16-битные данные
    output wire [15:0] rdata   // прочитанные 16-битные данные
);
    reg [15:0] mem [0:239];  // память RAM на 240 16-битных слов
    integer k;               // счётчик цикла инициализации

    initial begin  // начальная загрузка памяти
        for (k = 0; k < 240; k = k + 1)  // проходим по всем адресам RAM
            mem[k] = 16'h0000;           // по умолчанию заполняем нулями
        $readmemh(RAM_FILE, mem);        // загружаем образ из hex-файла
    end

    assign rdata = (addr < 8'd240) ? mem[addr] : 16'h0000;  // чтение: вне диапазона возвращаем 0

    always @(posedge clk) begin  // синхронная запись по фронту такта
        if (we && (addr < 8'd240))  // пишем только при разрешении и допустимом адресе
            mem[addr] <= wdata;     // сохраняем wdata по адресу addr
    end
endmodule
