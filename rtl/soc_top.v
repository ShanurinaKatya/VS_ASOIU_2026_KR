`timescale 1ns / 1ps
// SoC top level: CPU + Instruction ROM + Data RAM + MMIO LED.
// MMIO: адрес 0xF0 — регистр светодиода (запись — младший бит, чтение — значение).
// Адреса 0x00..0xEF — Data RAM.
module soc_top #(
    // Путь к файлу программы для Instruction ROM
    parameter ROM_FILE = "sw/prog.hex",
    // Путь к файлу начального содержимого Data RAM
    parameter RAM_FILE = "sw/ram.hex"
) (
    // Тактовый вход всей системы
    input  wire clk,
    // Асинхронный сброс системы
    input  wire rst,
    // Признак остановки процессора
    output wire halted,
    // Состояние светодиода (младший бит LED-регистра)
    output wire led
);
    // Адрес MMIO-регистра светодиода
    localparam LED_ADDR = 8'hF0;

    // Адрес для чтения инструкции из ROM
    wire [8:0]  rom_addr;
    // Считанная из ROM инструкция
    wire [31:0] rom_data;
    // Адрес памяти/MMIO от процессора
    wire [7:0]  mem_addr;
    // Данные, которые процессор записывает в память/MMIO
    wire [15:0] mem_wdata;
    // Разрешение записи от процессора
    wire        mem_we;
    // Разрешение чтения от процессора
    wire        mem_re;
    // Данные, возвращаемые процессору из памяти/MMIO
    wire [15:0] mem_rdata;
    // Данные, прочитанные из Data RAM
    wire [15:0] ram_rdata;
    // Разрешение записи именно в Data RAM
    wire        ram_we;

    // Внутренний регистр состояния светодиода
    reg  led_r;

    // Экземпляр Instruction ROM
    rom #(.ROM_FILE(ROM_FILE)) u_rom (
        .addr (rom_addr),           // адрес текущей инструкции
        .data (rom_data)            // содержимое инструкции
    );

    // Запись в RAM разрешена только для адресов ниже LED-регистра
    assign ram_we = mem_we && (mem_addr < LED_ADDR);

    // Экземпляр Data RAM (0x00..0xEF)
    ram #(.RAM_FILE(RAM_FILE)) u_ram (
        .clk   (clk),               // тактовый сигнал
        .we    (ram_we),            // разрешение записи в RAM
        .addr  (mem_addr),          // адрес слова
        .wdata (mem_wdata),         // записываемые данные
        .rdata (ram_rdata)          // комбинаторно прочитанные данные
    );

    // LED-регистр: MMIO-запись по адресу 0xF0, асинхронный сброс
    always @(posedge clk or posedge rst) begin
        // При сбросе светодиод выключается
        if (rst)
            led_r <= 1'b0;
        // Запись в LED-регистр: сохраняем младший бит данных
        else if (mem_we && (mem_addr == LED_ADDR))
            led_r <= mem_wdata[0];
    end

    // Мультиплексор чтения: LED для 0xF0, RAM для 0x00..0xEF, иначе 0
    assign mem_rdata = (mem_addr == LED_ADDR) ? {15'b0, led_r} :
                       (mem_addr <  LED_ADDR) ? ram_rdata : 16'h0000;

    // Выход светодиода равен сохранённому состоянию LED-регистра
    assign led = led_r;

    // Экземпляр процессорного ядра
    cpu_core u_cpu (
        .clk       (clk),           // тактовый сигнал
        .rst       (rst),           // сброс процессора
        .halted    (halted),        // признак остановки
        .rom_addr  (rom_addr),      // адрес инструкции
        .rom_data  (rom_data),      // считанная инструкция
        .mem_addr  (mem_addr),      // адрес памяти/MMIO
        .mem_wdata (mem_wdata),     // данные для записи
        .mem_we    (mem_we),        // разрешение записи
        .mem_re    (mem_re),        // разрешение чтения
        .mem_rdata (mem_rdata)      // прочитанные данные
    );
endmodule
