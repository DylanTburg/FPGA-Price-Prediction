// Serial transfer before and after a fully local, one-vector-per-cycle burst.
// Response: LBR1, input CRC32, count, first & last valid cycle (zero based),
// then N 56-bit little-endian results. Times refer to the predictor interface.
module replay #(parameter integer AW=12,DIV=100)(
 input wire clk,rst,rx, output wire tx,active,output reg complete,fault);
 localparam N=1<<AW;
 localparam IDLE=0,LOAD=1,PRIME=2,RUN=3,DRAIN=4,HEADER=5,FETCH=6,LATCH=7,SEND=8;
 reg [3:0] state;
 assign active=(state!=IDLE);
 wire [7:0] byte_in;
 wire got,bad,txready;
 rx8 #(.DIV(DIV)) rx_i(clk,rst,rx,byte_in,got,bad);
 reg [159:0] packet;
 wire sending=(state==HEADER || state==SEND);
 tx8 #(.DIV(DIV)) tx_i(clk,rst,sending,packet[7:0],txready,tx);
 reg [23:0] prefix;
 reg [255:0] shift;
 reg [4:0] slot;
 reg [AW-1:0] load_ptr,issue_ptr,out_ptr,read_ptr;
 reg [31:0] timer,first,crc;
 reg [27:0] timeout_count;
 function [31:0] update;
   input [31:0] old;
   input [7:0] b;
   integer i; reg [31:0] c;
   begin c=old^{24'b0,b};
     for(i=0;i<8;i=i+1) c=(c>>1)^(c[0]?32'hedb88320:32'd0);
     update=c;
   end
 endfunction
 (* ram_style="block" *) reg [255:0] stimuli[0:N-1];
 (* ram_style="block" *) reg [55:0] results[0:N-1];
 reg [255:0] x;reg [55:0] result;
 wire valid;wire [1:0] code;wire signed [17:0] d,f,u;
 wire launch=state==RUN;
 wire capture=valid && (state==RUN || state==DRAIN);
 predictor dut(clk,rst,launch,x,valid,code,d,f,u);
 always @(posedge clk) begin
   if(state==LOAD && got && slot==31) stimuli[load_ptr]<={byte_in,shift[255:8]};
   if(state==PRIME || state==RUN) x<=stimuli[issue_ptr];
   if(capture) results[out_ptr]<={code,u,f,d};
   if(state==FETCH) result<=results[read_ptr];
 end
 always @(posedge clk) begin
   if(rst) begin
     state<=IDLE; prefix<=0;complete<=0;fault<=0;timeout_count<=0;
   end else if(state==LOAD && (bad || &timeout_count)) begin
     fault<=1;state<=IDLE;prefix<=0;
   end else begin
     if(got || state!=LOAD) timeout_count<=0;
     else timeout_count<=timeout_count+1'b1;
     case(state)
       IDLE: if(got) begin
         prefix<={prefix[15:0],byte_in};
         if({prefix,byte_in}==32'h4c424b31) begin
           state<=LOAD;load_ptr<=0;slot<=0;crc<=32'hffffffff;
           complete<=0;fault<=0;prefix<=0;
         end
       end
       LOAD: if(got) begin
         crc<=update(crc,byte_in);
         shift<={byte_in,shift[255:8]};slot<=slot+1'b1;
         if(slot==31) begin
           load_ptr<=load_ptr+1'b1;
           if(&load_ptr) begin state<=PRIME;issue_ptr<=0;end
         end
       end
       PRIME: begin
         state<=RUN;timer<=0;issue_ptr<=1;out_ptr<=0;
       end
       RUN,DRAIN: begin
         timer<=timer+1'b1;
         if(launch) begin
           issue_ptr<=issue_ptr+1'b1;
           if(issue_ptr==0) state<=DRAIN;
         end
         if(capture) begin
           if(out_ptr==0) first<=timer;
           out_ptr<=out_ptr+1'b1;
           if(&out_ptr) begin
             // An output accepted on this edge was produced on the preceding edge.
             packet<={timer-32'd1,first-32'd1,32'd1<<AW,~crc,32'h3152424c};
             slot<=0;state<=HEADER;read_ptr<=0;
           end
         end
         if(timer>N+64) begin fault<=1;state<=IDLE;end
       end
       HEADER: if(txready) begin
         packet<=packet>>8;slot<=slot+1'b1;
         if(slot==19) state<=FETCH;
       end
       FETCH: state<=LATCH;
       LATCH: begin packet<={104'd0,result};slot<=0;state<=SEND;end
       SEND: if(txready) begin
         packet<=packet>>8;slot<=slot+1'b1;
         if(slot==6) begin
           read_ptr<=read_ptr+1'b1;
           if(&read_ptr) begin state<=IDLE;complete<=1;end
           else state<=FETCH;
         end
       end
       default:state<=IDLE;
     endcase
   end
 end
endmodule

module nexys_top(input wire CLK100MHZ,CPU_RESETN,UART_TXD_IN,
 output wire UART_RXD_OUT,output wire [2:0] LED);
 (* ASYNC_REG="TRUE" *) reg [2:0] reset_pipe=0;
 always @(posedge CLK100MHZ) reset_pipe<={reset_pipe[1:0],CPU_RESETN};
 replay system_i(CLK100MHZ,!reset_pipe[2],UART_TXD_IN,UART_RXD_OUT,LED[0],LED[1],LED[2]);
endmodule
