// 8N1 receiver, single midpoint sample. DIV is an integer clocks per bit.
module rx8 #(parameter integer DIV=100)(
 input wire clk,rst,serial, output reg [7:0] data,output reg valid,error);
 (* ASYNC_REG="TRUE" *) reg [1:0] sync=3;
 reg [3:0] state;
 reg [15:0] ticks;
 always @(posedge clk) begin
   sync<={sync[0],serial};
   valid<=0;error<=0;
   if(rst) begin state<=0;ticks<=0;end
   else if(state==0) begin
     if(!sync[1]) begin ticks<=DIV/2-1; state<=1;end
   end else if(ticks!=0) ticks<=ticks-1'b1;
   else begin
     ticks<=DIV-1;
     if(state==1) state<=sync[1]?0:2;
     else if(state==10) begin valid<=sync[1]; error<=!sync[1]; state<=0;end
     else begin data<={sync[1],data[7:1]};state<=state+1'b1;end
   end
 end
endmodule
module tx8 #(parameter integer DIV=100)(
 input wire clk,rst,send,input wire [7:0] data,output wire ready,serial);
 reg [9:0] frame; reg [3:0] left; reg [15:0] ticks;
 assign serial=frame[0];
 assign ready=left==0;
 always @(posedge clk) begin
   if(rst) begin frame<=10'h3ff;left<=0;ticks<=0;end
   else if(ready) begin
     if(send) begin frame<={1'b1,data,1'b0};left<=10;ticks<=DIV-1;end
   end else if(ticks!=0) ticks<=ticks-1'b1;
   else begin frame<={1'b1,frame[9:1]};left<=left-1'b1;ticks<=DIV-1;end
 end
endmodule
