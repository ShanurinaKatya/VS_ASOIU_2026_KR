// SoC top level: CPU + Instruction ROM + Data RAM
module soc_top #(
    // Путь к файлу программы для Instruction ROM
    parameter ROM_FILE = "sw/rom.mem"
) (
    // Тактовый вход всей системы
    input  wire clk,
    // Синхронный сброс системы
    input  wire rst,
    // Признак остановки процессора
    output wire halted
);
    // Адрес для чтения инструкции из ROM
    wire [7:0]  rom_addr;
    // Считанная из ROM 16-битная инструкция
    wire [15:0] rom_data;
    // Адрес слова в Data RAM
    wire [5:0]  ram_addr;
    // Данные, записываемые в Data RAM
    wire [15:0] ram_wdata;
    // Разрешение записи в Data RAM
    wire        ram_we;
    // Данные, прочитанные из Data RAM
    wire [15:0] ram_rdata;

    // Экземпляр Instruction ROM
    rom #(.ROM_FILE(ROM_FILE)) u_rom (
        .addr (rom_addr),           // адрес текущей инструкции
        .data (rom_data)            // содержимое инструкции
    );

    // Экземпляр Data RAM
    ram u_ram (
        .clk   (clk),               // тактовый сигнал
        .we    (ram_we),            // разрешение записи
        .addr  (ram_addr),          // адрес слова
        .wdata (ram_wdata),         // записываемые данные
        .rdata (ram_rdata)          // прочитанные данные
    );

    // Экземпляр процессорного ядра
    cpu_core u_cpu (
        .clk       (clk),           // тактовый сигнал
        .rst       (rst),           // сброс процессора
        .halted    (halted),        // признак остановки
        .rom_addr  (rom_addr),      // адрес инструкции
        .rom_data  (rom_data),      // считанная инструкция
        .ram_addr  (ram_addr),      // адрес данных
        .ram_wdata (ram_wdata),     // данные для записи
        .ram_we    (ram_we),        // разрешение записи
        .ram_rdata (ram_rdata)      // прочитанные данные
    );
// Конец модуля SoC
endmodule
