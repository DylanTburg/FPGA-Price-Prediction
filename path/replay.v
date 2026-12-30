// Local BRAM benchmark with UART preloading and readback. Timing starts at packet acceptance.
module packet_replay #(parameter integer AW=12,DIV=150)(
 input wire clk,rst,rx, output wire tx,active,output reg complete,fault);
 localparam N=1<<AW;
 localparam IDLE=0,LOAD=1,PRIME=2,RUN=3,DRAIN=4,HEADER=5,FETCH=6,LATCH=7,SEND=8,BUFFER=9;
 reg [3:0] state;
 assign active=(state!=IDLE);
 wire [7:0] byte_in;
 wire got,bad,txready;
 rx8 #(.DIV(DIV)) rx_i(clk,rst,rx,byte_in,got,bad);
 reg [191:0] packet;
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
 (* ram_style="block" *) reg [191:0] results[0:N-1];
 // PRIME reads the BRAM. BUFFER isolates its output before E0.
 reg [255:0] ram_q;
 (* shreg_extract="no" *) reg [255:0] x;
 reg [191:0] result;
 wire valid; wire [191:0] reply;
 wire launch=state==RUN;
 wire capture=valid && (state==RUN || state==DRAIN);
 quote_engine dut(clk,rst || state==PRIME,launch,x,valid,reply);
 always @(posedge clk) begin
   if(state==LOAD && got && slot==31) stimuli[load_ptr]<={byte_in,shift[255:8]};
   if(state==PRIME || state==BUFFER || state==RUN) ram_q<=stimuli[issue_ptr];
   x<=ram_q;
   if(capture) results[out_ptr]<=reply;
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
         if({prefix,byte_in}==32'h4c425031) begin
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
         state<=BUFFER;issue_ptr<=1;
       end
       BUFFER: begin
         state<=RUN;timer<=0;issue_ptr<=2;out_ptr<=0;
       end
       RUN,DRAIN: begin
         timer<=timer+1'b1;
         if(launch) begin
           issue_ptr<=issue_ptr+1'b1;
           if(issue_ptr==1) state<=DRAIN;
         end
         if(capture) begin
           if(out_ptr==0) first<=timer;
           out_ptr<=out_ptr+1'b1;
           if(&out_ptr) begin
             // An output accepted on this edge was produced on the preceding edge.
             packet<={DIV[31:0],timer-32'd1,first-32'd1,32'd1<<AW,~crc,32'h3153504c};
             slot<=0;state<=HEADER;read_ptr<=0;
           end
         end
         if(timer>N+64) begin fault<=1;state<=IDLE;end
       end
       HEADER: if(txready) begin
         packet<=packet>>8;slot<=slot+1'b1;
         if(slot==23) state<=FETCH;
       end
       FETCH: state<=LATCH;
       LATCH: begin packet<=result;slot<=0;state<=SEND;end
       SEND: if(txready) begin
         packet<=packet>>8;slot<=slot+1'b1;
         if(slot==23) begin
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

module replay_reset(input wire clk,button_n,locked,output wire rst);
 (* ASYNC_REG="TRUE" *) reg [2:0] button_ok=3'b000;
 (* ASYNC_REG="TRUE" *) reg [2:0] clock_ok=3'b000;
 always @(posedge clk or negedge button_n)
   if(!button_n) button_ok<=3'b000;
   else button_ok<={button_ok[1:0],1'b1};
 always @(posedge clk or negedge locked)
   if(!locked) clock_ok<=3'b000;
   else clock_ok<={clock_ok[1:0],1'b1};
 assign rst=!(button_ok[2] && clock_ok[2]);
endmodule

module packet_top(input wire CLK100MHZ,CPU_RESETN,UART_TXD_IN,
 output wire UART_RXD_OUT,output wire [2:0] LED);
`ifdef CLOCK150
 localparam MHZ=150;
 wire clk,locked,raw_clk,fb,raw_fb;
 // 100 MHz x 9 = 900 MHz VCO, divided by 6.
 MMCME2_BASE #(.CLKIN1_PERIOD(10.0),.DIVCLK_DIVIDE(1),
   .CLKFBOUT_MULT_F(9.0),.CLKOUT0_DIVIDE_F(6.0)) gen150(
   .CLKIN1(CLK100MHZ),.CLKFBIN(fb),.CLKFBOUT(raw_fb),.CLKOUT0(raw_clk),
   .LOCKED(locked),.PWRDWN(1'b0),.RST(!CPU_RESETN));
 BUFG feedback(.I(raw_fb),.O(fb));
 BUFG clock_out(.I(raw_clk),.O(clk));
`elsif CLOCK125
 localparam MHZ=125;
 wire clk,locked,raw_clk,fb,raw_fb;
 MMCME2_BASE #(.CLKIN1_PERIOD(10.0),.DIVCLK_DIVIDE(1),
   .CLKFBOUT_MULT_F(10.0),.CLKOUT0_DIVIDE_F(8.0)) gen125(
   .CLKIN1(CLK100MHZ),.CLKFBIN(fb),.CLKFBOUT(raw_fb),.CLKOUT0(raw_clk),
   .LOCKED(locked),.PWRDWN(1'b0),.RST(!CPU_RESETN));
 BUFG feedback(.I(raw_fb),.O(fb));
 BUFG clock_out(.I(raw_clk),.O(clk));
`else
 localparam MHZ=100;
 wire clk=CLK100MHZ;
 wire locked=1'b1;
`endif
 wire rst;
 replay_reset reset_i(clk,CPU_RESETN,locked,rst);
 packet_replay #(.DIV(MHZ)) system_i(clk,rst,UART_TXD_IN,UART_RXD_OUT,LED[0],LED[1],LED[2]);
endmodule
