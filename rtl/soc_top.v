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
