`timescale 1ns/1ps
module replay_tb;
 parameter AW=4;
`ifdef TWELVE
`ifdef CLOCK150
 parameter DIV=150;
`else
 parameter DIV=125;
`endif
`else
 parameter DIV=8;
`endif
 localparam N=1<<AW;
`ifdef TWELVE
 localparam integer LANES=12;
 localparam [7:0] TAG="C";
 localparam [31:0] REPLY=32'h4352424c;
`elsif TEN
 localparam integer LANES=10;
 localparam [7:0] TAG="A";
 localparam [31:0] REPLY=32'h4152424c;
`elsif EIGHT
 localparam integer LANES=8;
 localparam [7:0] TAG="8";
 localparam [31:0] REPLY=32'h3852424c;
`elsif SIX
 localparam integer LANES=6;
 localparam [7:0] TAG="6";
 localparam [31:0] REPLY=32'h3652424c;
`else
 localparam integer LANES=4;
 localparam [7:0] TAG="4";
 localparam [31:0] REPLY=32'h3452424c;
`endif
 localparam integer GROUPS=(N+LANES-1)/LANES;

`ifdef CLOCK150
 localparam integer MHZ=150;
`elsif CLOCK125
 localparam integer MHZ=125;
`else
 localparam integer MHZ=100;
`endif
`ifdef DEEP
 localparam integer LAT=9;
`else
 localparam integer LAT=5;
`endif
 reg clk=0,rst=1,rx=1;
 wire tx,active,complete,fault;
 replay #(.AW(AW),.MHZ(MHZ),.DIV(DIV)) top_i(.*);
 always #(500.0/MHZ) clk=~clk;
 reg [311:0] data[0:4095];
 reg [191:0] header;
 reg [55:0] payload;
 integer i,j,k;
 task write_byte(input [7:0] b,input integer final_byte);
 integer n; begin
   rx=0;repeat(DIV)@(negedge clk);
   for(n=0;n<8;n=n+1) begin rx=b[n];repeat(DIV)@(negedge clk);end
   // The DUT samples mid-stop. A short replay can begin transmitting
   // before this stop bit ends. Leave RX idle and arm the TX monitor now.
   rx=1;
   if(!final_byte) repeat(DIV)@(negedge clk);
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
   write_byte("L",0);write_byte("B",0);write_byte("K",0);write_byte(TAG,0);
   crc=32'hffffffff;
   for(i=0;i<N;i=i+1) for(j=0;j<32;j=j+1) begin
     value=data[i][8*j+:8];write_byte(value,i==N-1 && j==31);
     crc=crc^{24'd0,value};
     for(k=0;k<8;k=k+1) crc=(crc>>1)^(crc[0]?32'hedb88320:0);
   end
   for(j=0;j<24;j=j+1) begin read_byte(value);header[8*j+:8]=value;end
   if(header!=={MHZ,(LAT+GROUPS-32'd1),LAT,32'd1<<AW,~crc,REPLY}) $fatal(1,"Header %h",header);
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
