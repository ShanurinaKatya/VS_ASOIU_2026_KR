`timescale 1ns / 1ps
// CPU Core: одноцикловый 16-битный процессор с 32-битными инструкциями.
// PC -> ROM -> Control Unit -> Register File -> ALU -> RAM / MMIO.
// WAIT останавливает PC на imm18 тактов; HALT останавливает процессор навсегда.
module cpu_core (
    input  wire        clk,
    input  wire        rst,
    input wire [15:0] captured_tick,
    output wire        halted,
    // интерфейс Instruction ROM
    output wire [8:0]  rom_addr,
    input  wire [31:0] rom_data,
    // интерфейс памяти / MMIO
    output wire [7:0]  mem_addr,
    output wire [15:0] mem_wdata,
    output wire        mem_we,
    output wire        mem_re,
    input  wire [15:0] mem_rdata
);
    // --- Program Counter и состояние ожидания ---
    reg  [8:0]  pc;
    reg         halted_r;
    reg         wait_busy;
    reg  [17:0] wait_cnt;
    reg         z_flag;
    reg         lt_flag;

    assign rom_addr = pc;
    assign halted   = halted_r;

    // --- Поля инструкции: [31:27] op | [26:24] rd | [23:21] rs | [20:18] rt | [17:0] imm ---
    wire [4:0]  opcode = rom_data[31:27];
    wire [2:0]  f_rd   = rom_data[26:24];
    wire [2:0]  f_rs   = rom_data[23:21];
    wire [2:0]  f_rt   = rom_data[20:18];
    wire [17:0] imm18  = rom_data[17:0];

    wire [15:0] imm16  = imm18[15:0];
    wire [8:0]  target = imm18[8:0];

    // --- Control Unit ---
    wire       reg_we, mem_we_c, alu_b_imm, set_flags;
    wire       is_bz, is_bne, is_blt, is_bge, is_jump, is_wait, is_halt;
    wire [1:0] wd_sel;
    wire [4:0] alu_op;
    wire       mem_re_c;

    control_unit u_ctrl (
        .opcode      (opcode),
        .reg_we      (reg_we),
        .mem_re      (mem_re_c),
        .mem_we      (mem_we_c),
        .wd_sel      (wd_sel),
        .alu_b_imm   (alu_b_imm),
        .set_flags   (set_flags),
        .is_bz       (is_bz),
        .is_bne      (is_bne),
        .is_blt      (is_blt),
        .is_bge      (is_bge),
        .is_jump     (is_jump),
        .is_wait     (is_wait),
        .is_halt     (is_halt),
        .alu_op      (alu_op)
    );

    // --- Register File ---
    // порт1: rs (R-тип) / адрес (LOAD, STORE)
    // порт2: rt (R-тип)
    // порт3: rd (источник CMPI)
    wire [15:0] rs_val, rt_val, rd_val;
    wire [15:0] wd_data;

    wire rf_we = (reg_we | (opcode == 5'd21)) & ~rst & ~halted_r & ~wait_busy;

    regfile u_rf (
        .clk    (clk),
        .rst    (rst),
        .we     (rf_we),
        .waddr  (f_rd),
        .wdata  (wd_data),
        .raddr1 (f_rs),
        .raddr2 (f_rt),
        .raddr3 (f_rd),
        .rdata1 (rs_val),
        .rdata2 (rt_val),
        .rdata3 (rd_val)
    );

    // --- ALU ---
    wire [15:0] alu_a = alu_b_imm ? rd_val : rs_val; // CMPI: Rd, imm
    wire [15:0] alu_b = alu_b_imm ? imm16 : rt_val;
    wire [15:0] alu_y;

    alu u_alu (
        .a  (alu_a),
        .b  (alu_b),
        .op (alu_op),
        .y  (alu_y)
    );

    // --- Память / MMIO ---
    assign mem_addr  = rs_val[7:0];
    assign mem_wdata = rd_val;
    assign mem_we    = mem_we_c & ~rst & ~halted_r & ~wait_busy;
    assign mem_re    = mem_re_c & ~rst & ~halted_r & ~wait_busy;

    // --- Мультиплексор записи в RF ---
    assign wd_data = (opcode == 5'd21) ? captured_tick : (wd_sel == 2'b01) ? imm16 :
                     (wd_sel == 2'b10) ? mem_rdata : alu_y;

    // --- Сравнение и ветвления ---
    wire cmp_eq = (alu_a == alu_b);
    wire cmp_lt = ($signed(alu_a) < $signed(alu_b));
    wire branch_taken = (is_bz  &&  z_flag) ||
                        (is_bne && !z_flag) ||
                        (is_blt &&  lt_flag) ||
                        (is_bge && !lt_flag);

    // --- Следующее состояние ---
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
endmodule
