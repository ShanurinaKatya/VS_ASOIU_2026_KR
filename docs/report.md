# Отчёт по курсовой работе

## 1. Титульный лист

- **Дисциплина:** Вычислительные средства АСОИУ
- **Тема:** Проектирование, верификация и реализация процессорного ядра на языке Verilog
- **Вариант:** Reaction Tester — измеритель времени реакции
- **Целевая оценка:** 5 — «Игровая консоль»
- **Выполнил:** ______________________________
- **Группа:** ______________________________
- **Преподаватель:** ______________________________  
**Год:** 2026

### 1.1. Цель работы

Получить практические навыки проектирования цифровых устройств на Verilog,
автоматической верификации, синтеза для ПЛИС и разработки низкоуровневого
программного обеспечения для собственной системы команд.

### 1.2. Задачи

1. Спроектировать ISA под задачу измерения времени реакции.
2. Реализовать модульное RTL-ядро: ALU, регистровый файл, устройство
   управления, PC, ROM, RAM, SoC верхнего уровня.
3. Подключить MMIO-периферию: кнопку, LED, LFSR, 32-битный таймер,
   аппаратный захват по фронту кнопки, восьмиразрядный семисегментный выход.
4. Реализовать кастомную инструкцию `HIGH_RES_TICK`.
5. Написать автоматический тестбенч и интерактивный мост `pygame + cocotb`.
6. Разработать ассемблер и прошивку Reaction Tester.
7. Выполнить синтез и проанализировать ресурсы.
8. Подготовить отчёт и продемонстрировать «живой» геймплей.

### 1.3. Краткое описание работы

Пользователь нажимает и отпускает SPACE. Прошивка выдерживает случайную
задержку, зажигает LED и запускает аппаратный таймер. По фронту следующего
нажатия таймер захватывается в регистр `capture`. Прошивка читает захват,
сравнивает его с лучшим 32-битным результатом и выводит лучший результат
на семисегментный индикатор и в окно pygame. Раннее нажатие отменяет
попытку. Тактовая частота проекта — 1 МГц, поэтому один такт равен
одной микросекунде.

---

## 2. Описание разработанной системы команд (ISA)

Полное описание находится в **[docs/isa.md](../docs/isa.md)**; ниже приведена
сводка, необходимая для понимания отчёта.

### 2.1. Общие характеристики

| Параметр | Значение |
|---|---|
| Разрядность инструкции | 32 бита |
| Разрядность данных | 16 бит |
| Регистровый файл | 8 × 16 бит (R0…R7), все регистры общего назначения |
| Program Counter | 9 бит (адреса ROM 0…511) |
| Instruction ROM | 512 × 32 |
| Data RAM | 240 × 16 (`0x00…0xEF`) |
| MMIO | `0xF0…0xF5` |
| Таймер | 32 бита, 1 такт = 1 мкс при 1 МГц |
| Сброс | асинхронный, активный высокий |
| Архитектура | однотактная; `WAIT`/`HALT` останавливают выборку |

### 2.2. Формат инструкции

```
 31    27 26   24 23   21 20   18 17                    0
+--------+-------+-------+-------+-----------------------+
| opcode |  rd   |  rs   |  rt   |        imm18          |
+--------+-------+-------+-------+-----------------------+
   5 бит    3       3       3             18 бит
```

* `opcode` — код операции;
* `rd`, `rs`, `rt` — номера регистров `R0…R7`;
* `imm18` — непосредственное значение, абсолютный адрес перехода или
  счётчик `WAIT`.

Типы инструкций:

| Тип | Поля | Пример |
|---|---|---|
| R-тип | `op rd rs rt`, `imm18 = 0` | `ADD R2, R1, R3` |
| LI / CMPI | `op rd imm18` | `LI R3, 0x80` |
| LOAD / STORE | `op rd rs` | `LOAD R1, [R0]` |
| Ветвление / JUMP | `op imm18` | `BZ done`, `JUMP loop` |
| WAIT | `op imm18` | `WAIT 2000` |
| HALT / NOP | только `opcode` | `HALT` |
| HIGH_RES_TICK | `op rd` | `HIGH_RES_TICK R2` |

Для `LI` и `CMPI` используются младшие 16 бит `imm18`.
`CMP` и `CMPI` сравнивают операнды как знаковые 16-битные числа.

### 2.3. Регистры и флаги

| Регистр | Назначение в прошивке |
|---|---|
| R0 | временное значение / младшее слово результата |
| R1 | константа 1 / временное значение |
| R2 | число итераций задержки; младшие 16 бит захвата |
| R3 | старшие 16 бит захвата |
| R4 | младшие 16 бит лучшего результата |
| R5 | старшие 16 бит лучшего результата |
| R6 | адрес MMIO / временное значение |
| R7 | адрес регистра кнопки (`0xF1`) |

R0 не является аппаратным нулём — все восемь регистров доступны для записи.

Флаги:

* `Z` — равенство результатов `CMP`/`CMPI`;
* `LT` — знаковое «меньше»;
* меняют флаги только `CMP` и `CMPI`;
* `BZ`, `BNE`, `BLT`, `BGE` используют `Z`/`LT`;
* `ADD/SUB/AND/OR/XOR/NOT/SHL/SHR` флаги не меняют.

### 2.4. Карта памяти и MMIO

| Адрес | Назначение |
|---|---|
| `0x000…0x1FF` | Instruction ROM (адреса PC) |
| `0x00…0xEF` | Data RAM |
| `0xF0` | LED: запись бита 0; запись 1 сбрасывает таймер и `valid` |
| `0xF1` | `{14'b0, valid, b2}`: бит 0 — кнопка, бит 1 — захват готов |
| `0xF2` | LFSR[15:0] — свободно работающий генератор |
| `0xF3` | `capture[31:16]` — старшие 16 бит захвата |
| `0xF4` | `best[15:0]` — младшее слово лучшего результата |
| `0xF5` | `best[31:16]` — старшее слово лучшего результата |
| `0xF6…0xFF` | резерв; чтение = 0, запись игнорируется |

### 2.5. Система команд

| opcode | Мнемоника | Описание |
|---:|---|---|
| `00000` | NOP | ничего не делает |
| `00001` | LI `rd, imm18` | `Rd ← imm18[15:0]` |
| `00010` | CMPI `rd, imm18` | `Z/LT ← сравнение Rd и imm18[15:0]` |
| `00011` | ADD `rd, rs, rt` | `Rd ← Rs + Rt` |
| `00100` | SHL `rd, rs, rt` | `Rd ← Rs << Rt[3:0]` |
| `00101` | SHR `rd, rs, rt` | `Rd ← Rs >> Rt[3:0]` |
| `00110` | CMP `rs, rt` | `Z/LT ← сравнение Rs и Rt` |
| `00111` | SUB `rd, rs, rt` | `Rd ← Rs − Rt` |
| `01000` | AND `rd, rs, rt` | `Rd ← Rs & Rt` |
| `01001` | OR `rd, rs, rt` | `Rd ← Rs \| Rt` |
| `01010` | XOR `rd, rs, rt` | `Rd ← Rs ^ Rt` |
| `01011` | NOT `rd, rs` | `Rd ← ~Rs` |
| `01100` | LOAD `rd, [rs]` | `Rd ← MEM[Rs[7:0]]` / MMIO |
| `01101` | STORE `rd, [rs]` | `MEM[Rs[7:0]] ← Rd` / MMIO |
| `01110` | BZ `target` | если `Z = 1`: `PC ← target` |
| `01111` | BNE `target` | если `Z = 0`: `PC ← target` |
| `10000` | BLT `target` | если `LT = 1`: `PC ← target` |
| `10001` | BGE `target` | если `LT = 0`: `PC ← target` |
| `10010` | JUMP `target` | `PC ← target` |
| `10011` | WAIT `imm18` | задержка `imm18` тактов |
| `10100` | HALT | остановка навсегда |
| `10101` | HIGH_RES_TICK `rd` | `Rd ← capture[15:0]` |

Ветвления и `JUMP` используют абсолютный адрес `imm18[8:0]`.
`BZ` функционально заменяет `BEQ` из базового задания.

### 2.6. Кастомная инструкция `HIGH_RES_TICK`

`HIGH_RES_TICK Rd` (opcode 21) читает младшие 16 бит аппаратно
захваченного таймера. Захват выполняется не инструкцией, а аппаратурой
по фронту сигнала с кнопки — это обязательная фича варианта. Старшие
16 бит доступны через MMIO `F3`. Прошивка собирает 32-битное значение
`R3:R2`.

---

## 3. Схема архитектуры процессора

### 3.1. Иерархия модулей

```
soc_top
├── rom             — Instruction ROM 512 × 32
├── ram             — Data RAM 240 × 16
├── cpu_core
│   ├── pc          — Program Counter, 9 бит
│   ├── control_unit— декодер opcode → управляющие сигналы
│   ├── regfile     — 8 × 16, три комбинаторных порта чтения
│   └── alu         — ALU 16 бит
└── периферия/MMIO  — LED, кнопка, LFSR, таймер, capture, best, BCD, 7-seg
```

### 3.2. Блок-схема связей

```
                  +---------------------------------------------+
                  |                  soc_top                    |
                  |                                             |
  button ────────>| синхронизатор b1/b2/prev ──> edge_up        |
                  |        │                                    |
                  |        ├──> F1[0] (кнопка)                  |
                  |        └──> захват: capture ← tick           |
                  |                                             |
  +---------+     |   +---------+    rom_data    +---------+    |
  |  CPU    |<────┼───|  ROM    |<───────────────|  PC     |    |
  | cpu_core|     |   | 512×32  |                +---------+    |
  |  ALU    |     |   +---------+                               |
  |  RF     |     |                                             |
  |  CU     |     |   +---------+    ram_rdata   +---------+    |
  |         |<────┼───|  RAM    |<───────────────| адрес   |    |
  |         |     |   | 240×16  |                +---------+    |
  |         |     |   +---------+                               |
  |         |     |                                             |
  |         |────>| MMIO F0…F5: LED, кнопка, LFSR, capture, best|
  +---------+     |        │              │                     |
                  |        v              v                     |
                  |      LED          BCD-преобразователь       |
                  |                   (double-dabble)           |
                  |                       │                     |
                  |                       v                     |
                  |              segments[55:0] (8 разрядов)     |
                  +---------------------------------------------+
```

### 3.3. Описание модулей

| Модуль | Назначение |
|---|---|
| `alu.v` | 16-битные ADD/SUB/AND/OR/XOR/NOT/SHL/SHR/CMP |
| `regfile.v` | 8 × 16 бит, асинхронное чтение, синхронная запись, асинхронный сброс |
| `control_unit.v` | Комбинационный декодер `opcode` → управляющие сигналы |
| `cpu_core.v` | PC, `wait_busy`, флаги Z/LT, выбор следующего PC, мультиплексор записи RF |
| `rom.v` | 512 × 32, инициализация `$readmemh`, комбинационное чтение |
| `ram.v` | 240 × 16, синхронная запись, комбинационное чтение |
| `soc_top.v` | Интеграция CPU, памяти, MMIO, таймера, LFSR, BCD и 7-seg |

### 3.4. Таймер и аппаратный захват

* `tick` — 32-битный счётчик, увеличивается на каждом такте, пока
  `led = 1` и `valid = 0`;
* запись 1 в `F0` сбрасывает `tick` и `valid`, включает LED;
* при фронте кнопки `capture ← tick`, `valid ← 1`, счёт останавливается;
* прошивка читает младшие 16 бит через `HIGH_RES_TICK`, старшие — через `F3`;
* при частоте 1 МГц один такт равен 1 мкс;
* 32-битный счётчик переполняется примерно через 71,6 минуты.

Кнопка проходит через двухступенчатый синхронизатор:

```
b1 ← button; b2 ← b1; prev ← b2; edge_up = b2 & ~prev
```

Фронт обнаруживается через 2–3 такта после стабильного нажатия. Дребезг
отдельно не подавляется; повторные захваты блокируются флагом `valid`
до следующего включения LED.

### 3.5. Семисегментный дисплей

Выход `segments[55:0]` содержит 8 разрядов по 7 сегментов:
`segments[7*i + 6 : 7*i]` — i-й разряд, i = 0 — младший.

| Цифра | Код | Цифра | Код |
|---:|---|---:|---|
| 0 | `0x3F` | 5 | `0x6D` |
| 1 | `0x06` | 6 | `0x7D` |
| 2 | `0x5B` | 7 | `0x07` |
| 3 | `0x4F` | 8 | `0x7F` |
| 4 | `0x66` | 9 | `0x6F` |

При `best = 0xFFFFFFFF` все сегменты погашены. Иначе выводятся десятичные
цифры `best` в микросекундах; незначащие старшие нули гасятся, кроме
младшего разряда. Преобразование binary → BCD выполнено последовательным
алгоритмом double-dabble за 32 такта. Это сделано для синтезируемости:
комбинационные делители на 10 в ПЛИС неприемлемо велики.

### 3.6. Тактирование и сброс

* В симуляции SoC тактируется генератором 1 МГц (период 1 мкс).
* Сброс асинхронный, активный высокий: PC, регистры, флаги, WAIT, LED,
  `best`, `tick`, `capture`, `valid`, LFSR и BCD-преобразователь
  сбрасываются.
* ROM и RAM инициализируются в `initial`; сброс их содержимое не меняет.

---

## 4. Листинги ключевых модулей

### 4.1. ALU (`rtl/alu.v`)

```verilog
`timescale 1ns / 1ps
// ALU: арифметико-логическое устройство, 16 бит.
// op — 5-битный код операции (совпадает с полем opcode инструкции).
// Флаги Z/LT формируются в cpu_core по результату CMP/CMPI.
module alu (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire [4:0]  op,
    output reg  [15:0] y
);
    localparam OP_ADD = 5'd3;
    localparam OP_SHL = 5'd4;
    localparam OP_SHR = 5'd5;
    localparam OP_CMP = 5'd6;
    localparam OP_SUB = 5'd7;
    localparam OP_AND = 5'd8;
    localparam OP_OR  = 5'd9;
    localparam OP_XOR = 5'd10;
    localparam OP_NOT = 5'd11;

    always @* begin
        case (op)
            OP_ADD: y = a + b;
            OP_SUB: y = a - b;
            OP_AND: y = a & b;
            OP_OR:  y = a | b;
            OP_XOR: y = a ^ b;
            OP_NOT: y = ~a;
            OP_SHL: y = a << b[3:0];
            OP_SHR: y = a >> b[3:0];
            OP_CMP: y = a - b;       // используется только для флагов
            default: y = 16'h0000;
        endcase
    end
endmodule
```

### 4.2. Регистровый файл (`rtl/regfile.v`)

```verilog
`timescale 1ns / 1ps
// Регистровый файл: 8 x 16 бит (R0..R7), три комбинаторных порта чтения.
// R0 не является аппаратным нулём — в программе он используется как указатель.
module regfile (
    input  wire        clk,
    input  wire        rst,
    input  wire        we,
    input  wire [2:0]  waddr,
    input  wire [15:0] wdata,
    input  wire [2:0]  raddr1,
    input  wire [2:0]  raddr2,
    input  wire [2:0]  raddr3,
    output wire [15:0] rdata1,
    output wire [15:0] rdata2,
    output wire [15:0] rdata3
);
    reg [15:0] regs [0:7];
    integer i;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            for (i = 0; i < 8; i = i + 1)
                regs[i] <= 16'h0000;
        end else if (we) begin
            regs[waddr] <= wdata;
        end
    end

    assign rdata1 = regs[raddr1];
    assign rdata2 = regs[raddr2];
    assign rdata3 = regs[raddr3];
endmodule
```

### 4.3. Устройство управления (`rtl/control_unit.v`)

```verilog
`timescale 1ns / 1ps
// Control Unit: декодер 5-битного opcode -> управляющие сигналы.
// Ветвления абсолютные: целевой адрес берётся из imm18.
module control_unit (
    input  wire [4:0] opcode,
    output reg        reg_we,      // запись в регистровый файл
    output reg        mem_re,      // чтение памяти (LOAD)
    output reg        mem_we,      // запись в память (STORE / LED MMIO)
    output reg  [1:0] wd_sel,      // 00 = ALU, 01 = imm18[15:0], 10 = память
    output reg        alu_b_imm,   // 1: второй операнд ALU = imm18[15:0]
    output reg        set_flags,   // CMP/CMPI обновляют Z/LT
    output reg        is_bz,
    output reg        is_bne,
    output reg        is_blt,
    output reg        is_bge,
    output reg        is_jump,
    output reg        is_wait,
    output reg        is_halt,
    output reg  [4:0] alu_op
);
    localparam OP_NOP   = 5'd0;
    localparam OP_LI    = 5'd1;
    localparam OP_CMPI  = 5'd2;
    localparam OP_ADD   = 5'd3;
    localparam OP_SHL   = 5'd4;
    localparam OP_SHR   = 5'd5;
    localparam OP_CMP   = 5'd6;
    localparam OP_SUB   = 5'd7;
    localparam OP_AND   = 5'd8;
    localparam OP_OR    = 5'd9;
    localparam OP_XOR   = 5'd10;
    localparam OP_NOT   = 5'd11;
    localparam OP_LOAD  = 5'd12;
    localparam OP_STORE = 5'd13;
    localparam OP_BZ    = 5'd14;
    localparam OP_BNE   = 5'd15;
    localparam OP_BLT   = 5'd16;
    localparam OP_BGE   = 5'd17;
    localparam OP_JUMP  = 5'd18;
    localparam OP_WAIT  = 5'd19;
    localparam OP_HALT  = 5'd20;

    always @* begin
        reg_we     = 1'b0;
        mem_re     = 1'b0;
        mem_we     = 1'b0;
        wd_sel     = 2'b00;
        alu_b_imm  = 1'b0;
        set_flags  = 1'b0;
        is_bz      = 1'b0;
        is_bne     = 1'b0;
        is_blt     = 1'b0;
        is_bge     = 1'b0;
        is_jump    = 1'b0;
        is_wait    = 1'b0;
        is_halt    = 1'b0;
        alu_op     = opcode;

        case (opcode)
            OP_LI: begin
                reg_we = 1'b1;
                wd_sel = 2'b01;
            end
            OP_CMPI: begin
                set_flags = 1'b1;
                alu_b_imm = 1'b1;
                alu_op    = OP_CMP;
            end
            OP_ADD, OP_SHL, OP_SHR, OP_SUB, OP_AND, OP_OR, OP_XOR, OP_NOT: begin
                reg_we = 1'b1;
                wd_sel = 2'b00;
            end
            OP_CMP: begin
                set_flags = 1'b1;
                alu_op    = OP_CMP;
            end
            OP_LOAD: begin
                reg_we = 1'b1;
                mem_re = 1'b1;
                wd_sel = 2'b10;
            end
            OP_STORE: begin
                mem_we = 1'b1;
            end
            OP_BZ:   is_bz   = 1'b1;
            OP_BNE:  is_bne  = 1'b1;
            OP_BLT:  is_blt  = 1'b1;
            OP_BGE:  is_bge  = 1'b1;
            OP_JUMP: is_jump = 1'b1;
            OP_WAIT: is_wait = 1'b1;
            OP_HALT: is_halt = 1'b1;
            default: ; // NOP
        endcase
    end
endmodule
```

### 4.4. Ядро CPU: ключевой фрагмент (`rtl/cpu_core.v`)

```verilog
    // --- Program Counter и состояние ожидания ---
    reg  [8:0]  pc;
    reg         halted_r;
    reg         wait_busy;
    reg  [17:0] wait_cnt;
    reg         z_flag;
    reg         lt_flag;

    assign rom_addr = pc;
    assign halted   = halted_r;

    // --- Поля инструкции ---
    wire [4:0]  opcode = rom_data[31:27];
    wire [2:0]  f_rd   = rom_data[26:24];
    wire [2:0]  f_rs   = rom_data[23:21];
    wire [2:0]  f_rt   = rom_data[20:18];
    wire [17:0] imm18  = rom_data[17:0];
    wire [15:0] imm16  = imm18[15:0];
    wire [8:0]  target = imm18[8:0];

    // --- Запись в RF, включая HIGH_RES_TICK ---
    wire rf_we = (reg_we | (opcode == 5'd21)) & ~rst & ~halted_r & ~wait_busy;

    // --- Мультиплексор записи в RF ---
    assign wd_data = (opcode == 5'd21) ? captured_tick :
                     (wd_sel == 2'b01) ? imm16 :
                     (wd_sel == 2'b10) ? mem_rdata : alu_y;

    // --- Сравнение и ветвления ---
    wire cmp_eq = (alu_a == alu_b);
    wire cmp_lt = ($signed(alu_a) < $signed(alu_b));
    wire branch_taken = (is_bz  &&  z_flag) ||
                        (is_bne && !z_flag) ||
                        (is_blt &&  lt_flag) ||
                        (is_bge && !lt_flag);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pc        <= 9'd0;
            halted_r  <= 1'b0;
            wait_busy <= 1'b0;
            wait_cnt  <= 18'd0;
            z_flag    <= 1'b0;
            lt_flag   <= 1'b0;
        end else if (halted_r) begin
            // остановлен навсегда
        end else if (wait_busy) begin
            if (wait_cnt == 18'd1)
                wait_busy <= 1'b0;
            else
                wait_cnt <= wait_cnt - 18'd1;
        end else begin
            if (set_flags) begin
                z_flag  <= cmp_eq;
                lt_flag <= cmp_lt;
            end

            if (is_halt) begin
                halted_r <= 1'b1;
            end else if (is_wait) begin
                pc <= pc + 9'd1;
                if (imm18 != 18'd0) begin
                    wait_busy <= 1'b1;
                    wait_cnt  <= imm18;
                end
            end else if (is_jump || branch_taken) begin
                pc <= target;
            end else begin
                pc <= pc + 9'd1;
            end
        end
    end
```

### 4.5. SoC верхнего уровня (`rtl/soc_top.v`)

```verilog
`timescale 1ns/1ps
module soc_top(input clk, rst, button, output halted, output reg led, output reg [31:0] best, output [55:0] segments);
wire [8:0] rom_addr; wire [31:0] rom_data;
wire [7:0] mem_addr; wire [15:0] mem_wdata, ram_rdata; wire mem_we, mem_re;
reg b1,b2,prev,valid; reg [31:0] tick,capture; reg [15:0] lfsr;
wire edge_up = b2 & ~prev;
wire [15:0] mem_rdata = mem_addr==8'hF1 ? {14'b0,valid,b2} : mem_addr==8'hF2 ? lfsr : mem_addr==8'hF3 ? capture[31:16] : mem_addr<8'hF0 ? ram_rdata : 16'b0;
reg [31:0] bcd_digits; reg [31:0] best_seen; reg [63:0] conv_shift; reg [5:0] conv_cnt; reg conv_busy;
wire [63:0] conv_next = {add3(conv_shift[63:32]), conv_shift[31:0]} << 1;
rom u_rom(rom_addr,rom_data);
ram u_ram(clk,mem_we && mem_addr<8'hF0,mem_addr,mem_wdata,ram_rdata);
cpu_core u_cpu(.clk(clk),.rst(rst),.captured_tick(capture[15:0]),.halted(halted),.rom_addr(rom_addr),.rom_data(rom_data),.mem_addr(mem_addr),.mem_wdata(mem_wdata),.mem_we(mem_we),.mem_re(mem_re),.mem_rdata(mem_rdata));
function [31:0] add3; input [31:0] b; integer k; begin
 for(k=0;k<8;k=k+1) add3[k*4+:4]=(b[k*4+:4]>=4'd5)?b[k*4+:4]+4'd3:b[k*4+:4];
end endfunction
function [6:0] digit; input [3:0] n; begin case(n)
0:digit=7'h3f;1:digit=7'h06;2:digit=7'h5b;3:digit=7'h4f;4:digit=7'h66;5:digit=7'h6d;6:digit=7'h7d;7:digit=7'h07;8:digit=7'h7f;9:digit=7'h6f;default:digit=0;endcase end endfunction
always @(posedge clk or posedge rst) begin
 if(rst) begin best_seen<=32'hFFFFFFFF;conv_busy<=0;conv_cnt<=0;conv_shift<=0;bcd_digits<=0; end
 else begin
  if(best!=best_seen && best!=32'hFFFFFFFF) begin best_seen<=best;conv_shift<={32'b0,best};conv_cnt<=0;conv_busy<=1; end
  else if(conv_busy) begin
   conv_shift<=conv_next;
   if(conv_cnt==6'd31) begin conv_busy<=0;bcd_digits<=conv_next[63:32]; end
   conv_cnt<=conv_cnt+1;
  end
 end
end
always @(posedge clk or posedge rst) begin
 if(rst) begin b1<=0;b2<=0;prev<=0;valid<=0;tick<=0;capture<=0;led<=0;best<=32'hFFFFFFFF;lfsr<=16'hACE1; end
 else begin
 b1<=button;b2<=b1;prev<=b2;
 lfsr<={lfsr[14:0],lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
 if(led && !valid) tick<=tick+1;
 if(led && edge_up && !valid) begin capture<=tick;valid<=1;end
 if(mem_we) case(mem_addr)
 8'hF0: begin led<=mem_wdata[0]; if(mem_wdata[0]) begin tick<=0;valid<=0;end end
 8'hF4: best[15:0]<=mem_wdata;
 8'hF5: best[31:16]<=mem_wdata;
 endcase
 end
end
genvar i; generate for(i=0;i<8;i=i+1) begin: display_digit
 assign segments[i*7+:7]=(best==32'hFFFFFFFF)?7'b0:
  ((i==0 || (bcd_digits>>(4*i))!=0)?digit(bcd_digits[4*i+:4]):7'b0);
end endgenerate
endmodule
```

### 4.6. ROM и RAM (`rtl/rom.v`, `rtl/ram.v`)

```verilog
// ROM: 512 x 32, комбинаторное чтение, загрузка через $readmemh.
module rom #(parameter ROM_FILE = "sw/prog.hex") (
    input  wire [8:0]  addr,
    output wire [31:0] data
);
    reg [31:0] mem [0:511];
    integer k;
    initial begin
        for (k = 0; k < 512; k = k + 1) mem[k] = 32'h0000_0000; // NOP
        $readmemh(ROM_FILE, mem);
    end
    assign data = mem[addr];
endmodule

// RAM: 240 x 16 (0x00..0xEF), комбинаторное чтение, синхронная запись.
module ram #(parameter RAM_FILE = "sw/ram.hex") (
    input  wire        clk,
    input  wire        we,
    input  wire [7:0]  addr,
    input  wire [15:0] wdata,
    output wire [15:0] rdata
);
    reg [15:0] mem [0:239];
    integer k;
    initial begin
        for (k = 0; k < 240; k = k + 1) mem[k] = 16'h0000;
        $readmemh(RAM_FILE, mem);
    end
    assign rdata = (addr < 8'd240) ? mem[addr] : 16'h0000;
    always @(posedge clk) begin
        if (we && (addr < 8'd240)) mem[addr] <= wdata;
    end
endmodule
```

---

## 5. Методика тестирования

### 5.1. Автоматический тестбенч `tb/tb_soc.v`

Тестбенч:

* генерирует такт 1 МГц и асинхронный сброс;
* загружает `sw/prog.hex` и `sw/ram.hex` через `$readmemh`;
* формирует нажатия кнопки с заданными интервалами;
* проверяет `best`, `segments`, R4/R5, LED и отсутствие ложных срабатываний;
* записывает VCD для GTKWave.

Сценарий:

| Раунд | Действие | Ожидание |
|---|---|---|
| 1 | реакция через 12 345 тактов после LED | `best = 12346` (детектор добавляет 1 такт), R4/R5 и `segments` совпадают |
| 2 | худшая реакция 20 000 тактов | `best` не меняется |
| 3 | лучшая реакция 5 000 тактов | `best = 5001`, R4/R5 и `segments` совпадают |
| 4 | нажатие во время случайной задержки | попытка отменена, LED не загорался, `best` не изменился |

Тестовые векторы задаются временем удержания кнопки и задержкой после
включения LED. Например, в раунде 1:

```verilog
press(20);                  // нажатие и отпускание для старта
wait(led);                  // ждать случайную задержку и LED
repeat(12345) @(negedge clk);
button=1;                   // реакция
wait(!led);                 // захват и выключение LED
```

### 5.2. Интерактивный мост `tb/interactive.py`

Мост:

* создаёт окно pygame и обрабатывает `KEYDOWN`/`KEYUP` для SPACE и ESC;
* защёлкивает нажатие минимум на один чанк 1 мс, поэтому короткий тап
  не теряется;
* раз в 1 мс модельного времени читает `led`, `best`, `segments`, `valid`,
  `capture` и перерисовывает окно не чаще 30 кадров/с;
* в режиме `REACTION_AUTOTEST=1` автоматически нажимает SPACE, ждёт LED,
  нажимает снова и проверяет, что `best` и `segments` обновились.

### 5.3. Результаты

```text
$ make sim
round1 best=12346
round2 best=12346
round3 best=5001
PASS best1=12346 best3=5001
tb/tb_soc.v:203: $finish called at 1101887000000 (1ps)
```

```text
$ make test-interactive
PASS auto interactive: best=10034 us, segments=67efe7e6
```

```text
$ make compare
OK: sw/prog.hex == sw/prog_hand.hex
```

Интерактивный автотест использует случайную задержку LFSR, поэтому
конкретное значение `best` может немного отличаться от `10034 us`;
проверяется диапазон и факт обновления `best`.

---

## 6. Временные диаграммы

VCD создаётся командой `make sim` в файле `sim/tb_soc.vcd`. Для уменьшения
размера дампятся только ключевые узлы (без массивов RAM/ROM и без `tick`,
меняющегося каждый такт) и только раунды 1 и 3:

```verilog
$dumpvars(0, tb_soc.clk, tb_soc.rst, tb_soc.button, tb_soc.led,
             tb_soc.halted, tb_soc.best, tb_soc.segments);
$dumpvars(0, tb_soc.dut.capture, tb_soc.dut.valid, tb_soc.dut.bcd_digits);
$dumpvars(0, tb_soc.dut.u_cpu.pc, tb_soc.dut.u_cpu.opcode,
             tb_soc.dut.u_cpu.mem_addr, tb_soc.dut.u_cpu.mem_we,
             tb_soc.dut.u_cpu.mem_wdata, tb_soc.dut.u_cpu.mem_rdata,
             tb_soc.dut.u_cpu.wait_busy, tb_soc.dut.u_cpu.z_flag,
             tb_soc.dut.u_cpu.lt_flag);
```

Открыть:

```bash
make wave
# или
gtkwave sim/tb_soc.vcd sim/tb_soc.gtkw
```

Что смотреть:

1. `button` — стартовое нажатие и отпускание.
2. `led` — включается после случайной задержки.
3. `capture` — фиксируется по фронту второго нажатия.
4. `valid` — становится 1 после захвата.
5. `pc`, `opcode`, `mem_addr`, `mem_we`, `mem_wdata` — выполнение
   сравнения и запись `best` через `F4/F5`.
6. `best` — обновляется только при улучшении результата.
7. `segments` — обновляется после 32-тактового BCD-преобразования.

Для более подробного анализа можно добавить в `$dumpvars` сигнал
`tb_soc.dut.tick` или внутренние сигналы ALU; при этом VCD вырастет.

---

## 7. Отчёт о синтезе

### 7.1. Команды

```bash
make synth
```

Выполняются два прохода Yosys:

* generic: `synth -top soc_top; stat` → `synth/yosys_stat.txt`
  (11444 ячейки после techmap);
* Xilinx 7-series: `synth_xilinx -top soc_top; stat` →
  `synth/xilinx_stat.txt`.

### 7.2. Ресурсы Xilinx 7-series

| Ресурс | Количество |
|---|---:|
| LUT1 | 8 |
| LUT2 | 79 |
| LUT3 | 152 |
| LUT4 | 55 |
| LUT5 | 187 |
| LUT6 | 280 |
| **Всего LUT** | **761** |
| FDCE | 339 |
| FDPE | 72 |
| **Всего триггеров** | **411** |
| CARRY4 | 36 |
| MUXF7 | 49 |
| MUXF8 | 18 |
| RAM256X1S | 16 |
| BUFG | 1 |
| IBUF | 3 |
| OBUF | 90 |
| **Всего ячеек** | **1438** |

ROM и RAM отображаются в LUT/RAM-ресурсы; точное распределение зависит
от опций синтеза и целевого кристалла. Для отчёта использован generic
7-series flow Yosys 0.33.

### 7.3. Fmax

В окружении есть только Yosys, без timing-aware САПР (Vivado, Quartus,
nextpnr). Поэтому Fmax не измерена; отчёты содержат ресурсы. Целевая
частота проекта — 1 МГц, что заведомо ниже ожидаемой Fmax для 7-series.

Для получения Fmax необходимо выполнить place & route и STA во внешней
САПР, например:

```tcl
# Vivado
read_verilog [glob rtl/*.v]
synth_design -top soc_top -part xc7a35ticsg324-1L
create_clock -name clk -period 1000.000 [get_ports clk]  ;# 1 МГц
report_timing_summary
```

```tcl
# Quartus: после compilation
# Tools -> Timing Analyzer -> Report Timing -> clk
```

Это единственный незакрытый пункт этапа «Синтез», требующий внешней САПР.

---

## 8. Программная часть

### 8.1. Формат входных/выходных данных

| Интерфейс | Формат |
|---|---|
| Кнопка | 1 бит, активный высокий; синхронизируется, старт — по нажатию и отпусканию |
| LED | 1 бит; 1 — измерение активно |
| Семисегментный выход | 56 бит = 8 разрядов × 7 сегментов, активный высокий |
| `best` | 32-битное время в микросекундах; `0xFFFFFFFF` — результата нет |
| MMIO | `0xF0…0xF5`, см. раздел 2.4 |

### 8.2. Ассемблер `tools/asm.py`

Самостоятельный ассемблер на Python 3 без сторонних зависимостей.
Поддерживает:

* метки, комментарии `;`, `//`, `#`;
* числа `10/0x/0b`, символы `'A'`, выражения `+ - * // % << >> & | ^`;
* директивы `.text`, `.data`, `.org`, `.word`, `.str`, `.equ`;
* проверки диапазонов, неизвестных символов и количества операндов.

Ключевой фрагмент кодирования:

```python
def encode(op, rd=0, rs=0, rt=0, imm=0) -> int:
    return ((op & 0x1F) << 27) | ((rd & 7) << 24) | \
           ((rs & 7) << 21) | ((rt & 7) << 18) | (imm & 0x3FFFF)

def encode_instruction(mnem, ops, ev, where):
    mnem = mnem.upper()
    if mnem == "HIGH_RES_TICK":
        if len(ops) != 1:
            raise AsmError(f"{where}: HIGH_RES_TICK Rd")
        return encode(21, rd=parse_reg(ops[0], where))
    ...
```

Запуск:

```bash
python3 tools/asm.py sw/prog.asm
```

Выходы: `sw/prog.hex` (ROM), `sw/ram.hex` (RAM), `sw/listing.txt`
(листинг). Полный исходник — `tools/asm.py`.

### 8.3. Прошивка `sw/prog.asm`

Алгоритм:

```
start:
    R7 = 0xF1                  ; кнопка/valid
    R4:R5 = 0xFFFFFFFF         ; лучший результат ещё не установлен
idle:
    ждать нажатия кнопки (F1[0] = 1)
    ждать отпускания
    R2 = (LFSR & 0xFF) + 50    ; 50…305 итераций
delay:
    WAIT 2000
    если кнопка нажата -> finish    ; раннее нажатие отменяет попытку
    R2 = R2 - 1
    если R2 != 0 -> delay
    LED = 1                    ; зажечь LED, сбросить таймер, valid = 0
react:
    ждать valid (F1[1] = 1)    ; аппаратный захват по фронту кнопки
    R2 = HIGH_RES_TICK         ; младшие 16 бит capture
    R3 = [0xF3]                ; старшие 16 бит capture
    LED = 0
    сравнить (R3:R2) с (R5:R4) как беззнаковые 32-битные
    если новый результат меньше:
        R4:R5 = R3:R2
        [0xF4] = R4
        [0xF5] = R5
finish:
    ждать отпускания кнопки
    JUMP idle
```

Случайная задержка: `WAIT 2000` плюс ~8 тактов опроса на итерацию,
`50…305` итераций → примерно `100 000…612 000` тактов, то есть
`0,10…0,61 с` при 1 МГц.

Сравнение 32-битных чисел беззнаковое: знаковый бит инвертируется
(`XOR 0x8000`), затем используется знаковое сравнение `CMP`/`BLT`/`BGE`.

### 8.4. Машинный код и cross-verification

Полный листинг — в приложении А и в `sw/listing.txt`. Первые слова:

```text
addr  hex       binary                            mnemonic
----  --------  --------------------------------  ------------------------------
0000  0F0000F1  00001111000000000000000011110001  LI R7, 0xF1
0001  0C00FFFF  00001100000000001111111111111111  LI R4, 0xFFFF
0002  0D00FFFF  00001101000000001111111111111111  LI R5, 0xFFFF
0003  60E00000  01100000111000000000000000000000  LOAD R0, [R7]
0004  09000001  00001001000000000000000000000001  LI R1, 1
...
003C  90000003  10010000000000000000000000000011  JUMP idle
```

Команда `make compare` сверяет ручной файл `sw/prog_hand.hex`
с результатом ассемблера `sw/prog.hex`:

```text
OK: sw/prog.hex == sw/prog_hand.hex
```

Таким образом, часть 1 (ручной машинный код) и часть 2 (ассемблер +
прошивка) дают идентичный код.

---

## 9. Выводы

В ходе работы спроектировано и верифицировано 16-битное процессорное
ядро с 32-битными инструкциями, собственной ISA, MMIO-периферией и
кастомной инструкцией `HIGH_RES_TICK`. Реализована задача Reaction
Tester: случайная задержка, LED, аппаратный захват таймера по фронту
кнопки, 32-битное сравнение лучшего результата и вывод на восьмиразрядный
семисегментный индикатор.

Разработан ассемблер, прошивка и интерактивный мост `pygame + cocotb`.
Автоматический тестбенч проходит (`PASS best1=12346 best3=5001`),
интерактивный автотест проходит (`PASS auto interactive`), ручной и
скомпилированный машинный код совпадают. Синтез Yosys завершается;
получены отчёты о ресурсах (761 LUT, 411 триггеров, 16 RAM256X1S,
1438 ячеек в Xilinx-маппинге).

Осталось ограничение: Fmax не измерена, так как в окружении нет
timing-aware САПР. Для целевой частоты 1 МГц проект имеет большой запас;
для получения Fmax нужно выполнить place & route и STA в Vivado/Quartus.
Возможные оптимизации: конвейеризация, дебаунс кнопки, мультиплексирование
семисегментных разрядов, более быстрый мост на Verilator для реального
масштаба времени.

---

## Приложение А. Листинг прошивки

```text
addr  hex       binary                            mnemonic
----  --------  --------------------------------  ------------------------------
0000  0F0000F1  00001111000000000000000011110001  LI R7, 0xF1
0001  0C00FFFF  00001100000000001111111111111111  LI R4, 0xFFFF
0002  0D00FFFF  00001101000000001111111111111111  LI R5, 0xFFFF
0003  60E00000  01100000111000000000000000000000  LOAD R0, [R7]
0004  09000001  00001001000000000000000000000001  LI R1, 1
0005  40040000  01000000000001000000000000000000  AND R0,R0,R1
0006  10000000  00010000000000000000000000000000  CMPI R0,0
0007  70000003  01110000000000000000000000000011  BZ idle
0008  60E00000  01100000111000000000000000000000  LOAD R0, [R7]
0009  40040000  01000000000001000000000000000000  AND R0,R0,R1
000A  10000000  00010000000000000000000000000000  CMPI R0,0
000B  78000008  01111000000000000000000000001000  BNE release
000C  0E0000F2  00001110000000000000000011110010  LI R6,0xF2
000D  62C00000  01100010110000000000000000000000  LOAD R2,[R6]
000E  0B0000FF  00001011000000000000000011111111  LI R3,255
000F  424C0000  01000010010011000000000000000000  AND R2,R2,R3
0010  0B000032  00001011000000000000000000110010  LI R3,50
0011  1A4C0000  00011010010011000000000000000000  ADD R2,R2,R3
0012  980007D0  10011000000000000000011111010000  WAIT 2000
0013  60E00000  01100000111000000000000000000000  LOAD R0, [R7]
0014  40040000  01000000000001000000000000000000  AND R0,R0,R1
0015  10000000  00010000000000000000000000000000  CMPI R0,0
0016  78000037  01111000000000000000000000110111  BNE finish
0017  3A440000  00111010010001000000000000000000  SUB R2,R2,R1
0018  12000000  00010010000000000000000000000000  CMPI R2,0
0019  78000012  01111000000000000000000000010010  BNE delay
001A  0E0000F0  00001110000000000000000011110000  LI R6,0xF0
001B  69C00000  01101001110000000000000000000000  STORE R1,[R6]
001C  60E00000  01100000111000000000000000000000  LOAD R0, [R7]
001D  0B000002  00001011000000000000000000000010  LI R3,2
001E  400C0000  01000000000011000000000000000000  AND R0,R0,R3
001F  10000000  00010000000000000000000000000000  CMPI R0,0
0020  7000001C  01110000000000000000000000011100  BZ react
0021  AA000000  10101010000000000000000000000000  HIGH_RES_TICK R2
0022  0E0000F3  00001110000000000000000011110011  LI R6,0xF3
0023  63C00000  01100011110000000000000000000000  LOAD R3,[R6]
0024  0E0000F0  00001110000000000000000011110000  LI R6,0xF0
0025  08000000  00001000000000000000000000000000  LI R0,0
0026  68C00000  01101000110000000000000000000000  STORE R0,[R6]
0027  0E008000  00001110000000001000000000000000  LI R6,0x8000
0028  50780000  01010000011110000000000000000000  XOR R0,R3,R6
0029  51B80000  01010001101110000000000000000000  XOR R1,R5,R6
002A  30040000  00110000000001000000000000000000  CMP R0,R1
002B  80000031  10000000000000000000000000110001  BLT update
002C  78000037  01111000000000000000000000110111  BNE finish
002D  50580000  01010000010110000000000000000000  XOR R0,R2,R6
002E  51980000  01010001100110000000000000000000  XOR R1,R4,R6
002F  30040000  00110000000001000000000000000000  CMP R0,R1
0030  88000037  10001000000000000000000000110111  BGE finish
0031  4C480000  01001100010010000000000000000000  OR R4,R2,R2
0032  4D6C0000  01001101011011000000000000000000  OR R5,R3,R3
0033  0E0000F4  00001110000000000000000011110100  LI R6,0xF4
0034  6CC00000  01101100110000000000000000000000  STORE R4,[R6]
0035  0E0000F5  00001110000000000000000011110101  LI R6,0xF5
0036  6DC00000  01101101110000000000000000000000  STORE R5,[R6]
0037  09000001  00001001000000000000000000000001  LI R1,1
0038  60E00000  01100000111000000000000000000000  LOAD R0, [R7]
0039  40040000  01000000000001000000000000000000  AND R0,R0,R1
003A  10000000  00010000000000000000000000000000  CMPI R0,0
003B  78000038  01111000000000000000000000111000  BNE held
003C  90000003  10010000000000000000000000000011  JUMP idle
```
