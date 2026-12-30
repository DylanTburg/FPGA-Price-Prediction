`timescale 1ns/1ps
module replay_tb;
 parameter AW=4, DIV=8;
 localparam N=1<<AW;
`ifdef DEEP
 localparam integer LAT=9;
`else
 localparam integer LAT=5;
`endif
 reg clk=0,rst=1,rx=1;
 wire tx,active,complete,fault;
 replay #(.AW(AW),.DIV(DIV)) top_i(.*);
 always #5 clk=~clk;
 reg [311:0] data[0:4095];
 reg [159:0] header;
 reg [55:0] payload;
 integer i,j,k;
 task write_byte(input [7:0] b);
 integer n; begin
   rx=0;repeat(DIV)@(negedge clk);
   for(n=0;n<8;n=n+1) begin rx=b[n];repeat(DIV)@(negedge clk);end
   rx=1; repeat(DIV)@(negedge clk);
 end endtask
 task read_byte(output [7:0] b);
 integer n;begin
   @(negedge tx); repeat(DIV+DIV/2) @(posedge clk);
   for(n=0;n<8;n=n+1) begin b[n]=tx;repeat(DIV)@(posedge clk);end
   if(!tx) $fatal(1,"Stop bit missing");
 end endtask
 reg [7:0] value;
 reg [31:0] crc;
 initial begin
   $readmemh("generated/replay.mem",data);
   repeat(5)@(negedge clk);rst=0;
   write_byte("L");write_byte("B");write_byte("K");write_byte("1");
   crc=32'hffffffff;
   for(i=0;i<N;i=i+1) for(j=0;j<32;j=j+1) begin
     value=data[i][8*j+:8];write_byte(value);
     crc=crc^{24'd0,value};
     for(k=0;k<8;k=k+1) crc=(crc>>1)^(crc[0]?32'hedb88320:0);
   end
   for(j=0;j<20;j=j+1) begin read_byte(value);header[8*j+:8]=value;end
   if(header!=={(LAT+N-32'd1),LAT,32'd1<<AW,~crc,32'h3152424c}) $fatal(1,"Header %h",header);
   for(i=0;i<N;i=i+1) begin
     for(j=0;j<7;j=j+1) begin read_byte(value);payload[8*j+:8]=value;end
     if(payload!==data[i][311:256]) $fatal(1,"Record %d expected %h got %h",i,data[i][311:256],payload);
   end
   if(fault || active || !complete) $fatal(1,"Final state");
   $display("PASS serial input, CRC, BRAM replay, cycle stamps and %0d replies",N);
   $finish;
 end
 initial begin repeat((N*400+1024)*DIV) @(posedge clk);$fatal(1,"Timeout");end
endmodule
