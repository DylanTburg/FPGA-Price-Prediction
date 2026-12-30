`timescale 1ns/1ps
module predictor_tb;
`ifdef DEEP
 localparam integer LAT=9;
`else
 localparam integer LAT=5;
`endif
 reg clk=0,rst=1,in_valid=0;
 reg [255:0] features=0;
 wire out_valid; wire [1:0] decision; wire signed [17:0] down,flat,up;
 predictor dut(.*);
 always #5 clk=~clk;
 reg [311:0] frames[0:8191];
 reg [55:0] expected[0:9];
 reg [9:0] valid=0;
 integer i,j,count=0;
 reg [55:0] wanted;
 always @(posedge clk) begin
   if(rst) valid=0;
   else valid={valid[8:0],in_valid};
   for(j=9;j>0;j=j-1) expected[j]=expected[j-1];
   expected[0]=wanted;
   #1;
   if(out_valid!==valid[LAT]) $fatal(1,"Validity error at %0t",$time);
   if(out_valid) begin
     if({decision,up,flat,down}!==expected[LAT] || ^expected[LAT]===1'bx)
       $fatal(1,"Output %0d expected %h got %h",count,expected[LAT],{decision,up,flat,down});
     count=count+1;
   end
 end
 initial begin
   $readmemh("generated/replay.mem",frames,0,4095);
   $readmemh("generated/stress.mem",frames,4096,8191);
   repeat(3) @(negedge clk);
   rst=0;
   repeat(5) begin in_valid=1;@(negedge clk);end
   rst=1;@(negedge clk);rst=0;
   for(i=0;i<8192;i=i+1) begin
     if(i>=4096 && i%5==1) begin in_valid=0;features=~features;@(negedge clk);end
     in_valid=1;{wanted,features}=frames[i];@(negedge clk);
   end
   in_valid=0;repeat(13) @(negedge clk);
   if(count!=8192) $fatal(1,"Count %0d",count);
   $display("PASS 8192 vectors, all signed scores and classes, %0d cycles, bubbles and reset",LAT);
   $finish;
 end
endmodule
