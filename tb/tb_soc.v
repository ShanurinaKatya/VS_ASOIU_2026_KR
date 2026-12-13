`timescale 1ns/1ps
// Автоматическая проверка Reaction Tester.
// 1) сброс и запуск программы;
// 2) три раунда: обычная реакция, худший результат, лучший результат;
// 3) проверка лучшего результата, регистров R4/R5 и семисегментного выхода;
// 4) проверка отмены попытки ранним нажатием;
// 5) запись VCD для GTKWave.
module tb_soc;
reg clk=0,rst=1,button=0; wire halted,led; wire [31:0] best; wire [55:0] segments;
soc_top dut(clk,rst,button,halted,led,best,segments);
always #500 clk=~clk;

function [6:0] digit; input [3:0] n; begin case(n)
0:digit=7'h3f;1:digit=7'h06;2:digit=7'h5b;3:digit=7'h4f;4:digit=7'h66;5:digit=7'h6d;6:digit=7'h7d;7:digit=7'h07;8:digit=7'h7f;9:digit=7'h6f;default:digit=0;endcase end endfunction

// Повторяет аппаратное формирование 56-битного выхода, включая
// гашение незначащих старших нулей.
function [55:0] make_segments; input [31:0] v; integer k; reg [31:0] d;
begin
 make_segments=56'b0;
 if(v!=32'hFFFFFFFF) begin
  d=v;
  for(k=0;k<8;k=k+1) begin
   if(k==0 || d!=0) make_segments[k*7 +: 7]=digit(d%10);
   else             make_segments[k*7 +: 7]=7'b0;
   d=d/10;
  end
 end
end
endfunction

task press; input integer hold; begin
 button=1; repeat(hold) @(negedge clk); button=0; repeat(30) @(negedge clk);
end endtask

task release_button; begin
 button=0; repeat(100) @(negedge clk);
end endtask

integer errors=0;
integer i;
reg [31:0] best1,best3;
reg early_ok;

initial begin
 $dumpfile("sim/tb_soc.vcd");
 // Дамп только ключевых узлов (без массивов RAM/ROM и без счётчика tick,
 // который меняется каждый такт). Раунд 1 и раунд 3 включаются отдельно.
 $dumpvars(0, tb_soc.clk, tb_soc.rst, tb_soc.button, tb_soc.led,
              tb_soc.halted, tb_soc.best, tb_soc.segments);
 $dumpvars(0, tb_soc.dut.capture, tb_soc.dut.valid, tb_soc.dut.bcd_digits);
 $dumpvars(0, tb_soc.dut.u_cpu.pc, tb_soc.dut.u_cpu.opcode,
              tb_soc.dut.u_cpu.mem_addr, tb_soc.dut.u_cpu.mem_we,
              tb_soc.dut.u_cpu.mem_wdata, tb_soc.dut.u_cpu.mem_rdata,
              tb_soc.dut.u_cpu.wait_busy, tb_soc.dut.u_cpu.z_flag,
              tb_soc.dut.u_cpu.lt_flag);

 repeat(4) @(negedge clk); rst=0;
 repeat(20) @(negedge clk);

 // ---------- Раунд 1: эталонная реакция 12345 тактов ----------
 press(20);
 wait(led);
 repeat(12345) @(negedge clk);
 button=1;
 wait(!led);
 repeat(200) @(negedge clk);
 best1=best;
 $display("round1 best=%0d",best1);
 if(best1<12340 || best1>12355) begin
  $display("FAIL: round1 best=%0d, ожидалось ~12346",best1); errors=errors+1;
 end
 if(segments!==make_segments(best1)) begin
  $display("FAIL: segments=%h, ожидалось %h",segments,make_segments(best1)); errors=errors+1;
 end
 if(dut.u_cpu.u_rf.regs[4]!==best1[15:0] || dut.u_cpu.u_rf.regs[5]!==best1[31:16]) begin
  $display("FAIL: R4/R5=%h/%h, best=%h",dut.u_cpu.u_rf.regs[4],dut.u_cpu.u_rf.regs[5],best1); errors=errors+1;
 end
 release_button;
 $dumpoff;

 // ---------- Раунд 2: худший результат не должен обновить best ----------
 press(20);
 wait(led);
 repeat(20000) @(negedge clk);
 button=1;
 wait(!led);
 repeat(200) @(negedge clk);
 $display("round2 best=%0d",best);
 if(best!==best1) begin
  $display("FAIL: худший результат изменил best: %0d -> %0d",best1,best); errors=errors+1;
 end
 release_button;

 // ---------- Раунд 3: лучший результат должен обновиться ----------
 $dumpon;
 press(20);
 wait(led);
 repeat(5000) @(negedge clk);
 button=1;
 wait(!led);
 repeat(200) @(negedge clk);
 best3=best;
 $display("round3 best=%0d",best3);
 if(best3>=best1 || best3<4980 || best3>5040) begin
  $display("FAIL: round3 best=%0d, ожидалось ~5001",best3); errors=errors+1;
 end
 if(segments!==make_segments(best3)) begin
  $display("FAIL: segments=%h, ожидалось %h",segments,make_segments(best3)); errors=errors+1;
 end
 if(dut.u_cpu.u_rf.regs[4]!==best3[15:0] || dut.u_cpu.u_rf.regs[5]!==best3[31:16]) begin
  $display("FAIL: R4/R5=%h/%h, best=%h",dut.u_cpu.u_rf.regs[4],dut.u_cpu.u_rf.regs[5],best3); errors=errors+1;
 end
 release_button;
 $dumpoff;

 // ---------- Раунд 4: раннее нажатие отменяет попытку ----------
 press(20);
 repeat(5000) @(negedge clk);
 button=1; repeat(3000) @(negedge clk); button=0;
 early_ok=1;
 for(i=0;i<700000;i=i+1) begin
  @(negedge clk);
  if(led) early_ok=0;
 end
 if(!early_ok) begin
  $display("FAIL: раннее нажатие не отменило попытку (LED загорелся)"); errors=errors+1;
 end
 if(best!==best3) begin
  $display("FAIL: раннее нажатие изменило best: %0d -> %0d",best3,best); errors=errors+1;
 end
 if(led) begin
  $display("FAIL: LED остался включённым"); errors=errors+1;
 end

 if(errors==0) $display("PASS best1=%0d best3=%0d",best1,best3);
 else $fatal(1,"FAIL errors=%0d",errors);
 $finish;
end

initial begin #10000000000; $fatal(1,"timeout"); end
endmodule
