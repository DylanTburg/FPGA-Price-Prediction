`timescale 1ns/1ps
// Full-size byte interface, including stalls at the transmit boundary.
module quad_tb;
 localparam integer N=4096;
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
 reg clk=0,rst=1,got=0,bad=0,txready=0;
 reg [7:0] byte_in=0;
 wire [7:0] byte_out;
 wire sending,active,complete,fault;
 replay_core #(.MHZ(MHZ)) dut(.*);
 always #(500.0/MHZ) clk=~clk;
 reg [311:0] data[0:4095];
 reg [31:0] crc;
 reg [191:0] header;
 reg [55:0] payload;
 reg [7:0] value;
 integer launches,captures,base_tick,tick=0;
 integer i,j,k,pass;
 // Check inputs independently of the scores. Different inputs can share a leaf.
 wire [255:0] observed[0:LANES-1];
 genvar b;
 generate for(b=0;b<LANES;b=b+1) begin: monitors
   assign observed[b]=dut.lanes[b].bank.x;
 end endgenerate
 integer idx,pos;
 always @(posedge clk) begin
   tick=tick+1;
   if(!rst && dut.launch) begin
     if(launches==0) base_tick=tick;
     if(tick!=base_tick+launches || launches>=GROUPS) $fatal(1,"Launch gap or overflow");
     for(idx=0;idx<LANES;idx=idx+1) begin
       pos=LANES*launches+idx;
       if(pos>=N) pos=N-1;
       if(observed[idx]!==data[pos][255:0]) $fatal(1,"Bank routing at group %d lane %d",launches,idx);
     end
     launches=launches+1;
   end
   if(!rst && dut.capture) begin
     if(tick!=base_tick+LAT+1+captures || captures>=GROUPS) $fatal(1,"Capture gap or latency mismatch");
     captures=captures+1;
   end
 end
 task put(input [7:0] v);
   begin byte_in=v;got=1;@(negedge clk);got=0;end
 endtask
 task begin_frame;
   begin put("L");put("B");put("K");put(TAG);end
 endtask
 task take(output [7:0] v);
   begin
     while(!sending) @(negedge clk);
     v=byte_out;
     if(tick%7==0) begin
       repeat(2) @(negedge clk);
       if(!sending || byte_out!==v) $fatal(1,"Lost byte during stall");
     end
     txready=1;@(negedge clk);txready=0;
   end
 endtask
 initial begin
   repeat(4)@(negedge clk); rst=0;
   put("L");put("B");put("K");put(TAG=="4" ? "8" : "4");
   if(active) $fatal(1,"Accepted obsolete protocol");
   begin_frame();put(5);bad=1;@(negedge clk);bad=0;
   if(!fault || active) $fatal(1,"Framing error missed");
   begin_frame();put(9);rst=1;@(negedge clk);rst=0;
   if(active || complete || fault) $fatal(1,"Reset failed");
   for(pass=0;pass<2;pass=pass+1) begin
     if(pass==0) $readmemh("generated/replay.mem",data);
     else $readmemh("generated/stress.mem",data);
     launches=0;captures=0;crc=32'hffffffff;
     begin_frame();
     for(i=0;i<4096;i=i+1) for(j=0;j<32;j=j+1) begin
       value=data[i][8*j+:8];put(value);
       crc=crc^{24'd0,value};
       for(k=0;k<8;k=k+1) crc=(crc>>1)^(crc[0]?32'hedb88320:0);
     end
     for(j=0;j<24;j=j+1) begin take(value);header[j*8+:8]=value;end
     if(header!=={MHZ,(LAT+GROUPS-32'd1),LAT,32'd4096,~crc,REPLY}) $fatal(1,"Header %h",header);
     if(launches!=GROUPS || captures!=GROUPS) $fatal(1,"Burst count");
     for(i=0;i<4096;i=i+1) begin
       for(j=0;j<7;j=j+1) begin take(value);payload[8*j+:8]=value;end
       if(payload!==data[i][311:256] || ^payload===1'bx) $fatal(1,"Row %0d mismatch",i);
     end
     if(active || fault || !complete) $fatal(1,"End state");
     $display("Checked fixture %0d, CRC %h, first %0d last %0d",pass,~crc,header[127:96],header[159:128]);
   end
   $display("PASS replay and stress, 8192 ordered events, 24576 scores, %0d lanes",LANES);
   $finish;
 end
 initial begin repeat(600000) @(posedge clk);$fatal(1,"Timeout");end
endmodule
