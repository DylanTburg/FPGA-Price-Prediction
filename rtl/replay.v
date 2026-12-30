// Row r of bank b holds event r*LANES+b. All lanes launch together.
module replay_bank #(parameter integer BW=10)(
 input wire clk,rst,write_input,fetch_input,launch,capture,fetch_output,
 input wire [BW-1:0] wr_addr,issue_addr,out_addr,read_addr,
`ifdef TWELVE
 input wire load_byte,input wire [7:0] wr_byte,
`else
 input wire [255:0] wr_data,
`endif
 output wire valid,output reg [55:0] result);
 (* ram_style="block" *) reg [255:0] stimuli[0:(1<<BW)-1];
 (* ram_style="block" *) reg [55:0] results[0:(1<<BW)-1];
 reg [255:0] x;
`ifdef TWELVE
 // Only the eight UART data bits cross the device. Assemble each word
 // beside its RAM. One edge later, commit the final byte with its row.
 (* DONT_TOUCH="TRUE" *) reg [7:0] octet;
 (* DONT_TOUCH="TRUE" *) reg take_byte,commit,read_en;
 (* DONT_TOUCH="TRUE" *) reg [BW-1:0] local_write,local_issue;
 reg [247:0] history_bytes;
 reg [255:0] ram_data;
 reg [55:0] raw_result;
 always @(posedge clk) begin
   take_byte<=load_byte && !rst;
   octet<=wr_byte;
   if(take_byte) history_bytes<={octet,history_bytes[247:8]};
   commit<=write_input && !rst;
   local_write<=wr_addr;
   local_issue<=issue_addr;
   read_en<=fetch_input && !rst;
 end
`elsif TEN
 // Leave a register directly after the BRAM read for the wide replay bus.
 // This costs one priming edge before group zero reaches the predictor.
 reg [255:0] ram_data;
`endif
 wire [1:0] code;
 wire signed [17:0] d,f,u;
 predictor dut(clk,rst,launch,x,valid,code,d,f,u);
 always @(posedge clk) begin
`ifdef TWELVE
   if(commit) stimuli[local_write]<={octet,history_bytes};
   if(read_en) ram_data<=stimuli[local_issue];
   x<=ram_data;
`else
   if(write_input) stimuli[wr_addr]<=wr_data;
`ifdef TEN
   if(fetch_input) ram_data<=stimuli[issue_addr];
   x<=ram_data;
`else
   if(fetch_input) x<=stimuli[issue_addr];
`endif
`endif
   if(capture) results[out_addr]<={code,u,f,d};
`ifdef TWELVE
   if(fetch_output) raw_result<=results[read_addr];
   result<=raw_result;
`else
   if(fetch_output) result<=results[read_addr];
`endif
 end
endmodule

module replay_core #(parameter integer AW=12,MHZ=100)(
 input wire clk,rst,got,bad,txready,input wire [7:0] byte_in,
 output wire sending,output wire [7:0] byte_out,
 output wire active,output reg complete,fault);
 // AW counts individual events. Eight or more lanes allocate 512 rows per bank.
`ifdef TWELVE
 localparam integer LANES=12;
 localparam [31:0] REQUEST=32'h4c424b43, REPLY=32'h4352424c; // LBKC, LBRC
`elsif TEN
 localparam integer LANES=10;
 localparam [31:0] REQUEST=32'h4c424b41, REPLY=32'h4152424c; // LBKA, LBRA
`elsif EIGHT
 localparam integer LANES=8;
 localparam [31:0] REQUEST=32'h4c424b38, REPLY=32'h3852424c; // LBK8, LBR8
`elsif SIX
 localparam integer LANES=6;
 localparam [31:0] REQUEST=32'h4c424b36, REPLY=32'h3652424c; // LBK6, LBR6
`else
 localparam integer LANES=4;
 localparam [31:0] REQUEST=32'h4c424b34, REPLY=32'h3452424c; // LBK4, LBR4
`endif
 localparam integer BW=AW-((LANES>=8)?3:2), N=1<<AW, GROUPS=(N+LANES-1)/LANES;
 localparam [BW-1:0] LAST_ROW=GROUPS-1;
 localparam integer BB=(LANES>=10)?4:3;
 localparam [BB-1:0] LAST_BANK=(N-1)%LANES;
 localparam [31:0] CLOCK_MHZ=MHZ;
 localparam IDLE=0,LOAD=1,PRIME=2,RUN=3,DRAIN=4,HEADER=5,FETCH=6,LATCH=7,SEND=8,PREFETCH=9,PRIME_ADDR=10,RESULT_WAIT=11;
 reg [3:0] state;
 reg [191:0] packet;
 reg [23:0] prefix;
`ifndef TWELVE
 reg [255:0] shift;
`endif
 reg [4:0] slot;
 // UART load and readback never overlap. Walk the banks without a divider.
 reg [BB-1:0] bank_id;
 reg [BW-1:0] row;
 wire last_event=(row==LAST_ROW && bank_id==LAST_BANK);
 reg [BW-1:0] issue_ptr,out_ptr;
 reg [31:0] timer,first,crc;
 reg [27:0] timeout_count;
 assign active=state!=IDLE;
 assign sending=(state==HEADER || state==SEND);
 assign byte_out=packet[7:0];
 function [31:0] update;
   input [31:0] old;
   input [7:0] b;
   integer i; reg [31:0] c;
   begin c=old^{24'b0,b};
     for(i=0;i<8;i=i+1) c=(c>>1)^(c[0]?32'hedb88320:32'd0);
     update=c;
   end
 endfunction
 wire [LANES-1:0] valid;
 wire [56*LANES-1:0] outputs_packed;
 wire [55:0] result=outputs_packed[56*bank_id+:56];
 wire launch=state==RUN;
 wire running=launch || state==DRAIN;
 wire capture=running && (&valid);
 wire store=state==LOAD && got && slot==31;
 genvar b;
 generate for(b=0;b<LANES;b=b+1) begin: lanes
   // Duplicate the final input into unused slots. Only the N real results
   // are serialized. Padding cannot contribute to the event count.
   wire selected=(bank_id==b) || (last_event && b>LAST_BANK);
   replay_bank #(.BW(BW)) bank(
     .clk(clk),.rst(rst),.write_input(store && selected),
     .fetch_input(state==PRIME_ADDR || state==PRIME || state==PREFETCH || launch),.launch(launch),.capture(capture),
     .fetch_output(state==FETCH),.wr_addr(row),.issue_addr(issue_ptr),
     .out_addr(out_ptr),.read_addr(row),
`ifdef TWELVE
     .load_byte(state==LOAD && got && selected),.wr_byte(byte_in),
`else
     .wr_data({byte_in,shift[255:8]}),
`endif
     .valid(valid[b]),.result(outputs_packed[56*b+:56]));
 end endgenerate

 always @(posedge clk) begin
   if(rst) begin
     state<=IDLE; prefix<=0;complete<=0;fault<=0;timeout_count<=0;
   end else if((state==LOAD && (bad || &timeout_count)) ||
               (running && ((|valid && !(&valid)) || timer>GROUPS+64))) begin
     fault<=1;state<=IDLE;prefix<=0;
   end else begin
     if(got || state!=LOAD) timeout_count<=0;
     else timeout_count<=timeout_count+1'b1;
     if(store || (state==SEND && txready && slot==6)) begin
       if(bank_id==LANES-1) begin bank_id<=0;row<=row+1'b1;end
       else bank_id<=bank_id+1'b1;
     end
     case(state)
       IDLE: if(got) begin
         prefix<={prefix[15:0],byte_in};
         if({prefix,byte_in}==REQUEST) begin
           state<=LOAD;row<=0;bank_id<=0;slot<=0;crc<=32'hffffffff;
           complete<=0;fault<=0;prefix<=0;
         end
       end
       LOAD: if(got) begin
         crc<=update(crc,byte_in);
`ifndef TWELVE
         shift<={byte_in,shift[255:8]};
`endif
         slot<=slot+1'b1;
         if(slot==31 && last_event) begin state<=(LANES==12) ? PRIME_ADDR : PRIME;issue_ptr<=0;end
       end
       // Twelve lanes pipeline address, RAM read and RAM output. For the
       // two-row serial test the address wraps during priming as well.
       PRIME_ADDR: begin state<=PRIME;issue_ptr<=1;end
       PRIME: begin
         // Fetch group zero from each synchronous RAM before the first launch.
         state<=(LANES>=10) ? PREFETCH : RUN;
         timer<=0;issue_ptr<=(issue_ptr==LAST_ROW) ? 0 : issue_ptr+1'b1;out_ptr<=0;
       end
       PREFETCH: begin
         state<=RUN;
         issue_ptr<=(issue_ptr==LAST_ROW) ? 0 : issue_ptr+1'b1;
       end
       RUN,DRAIN: begin
         timer<=timer+1'b1;
         if(launch) begin
           issue_ptr<=issue_ptr+1'b1;
           if(issue_ptr==LAST_ROW) issue_ptr<=0;
           // Stop after exactly GROUPS launches regardless of RAM pipeline depth.
           if(timer==GROUPS-1) state<=DRAIN;
         end
         if(capture) begin
           if(out_ptr==0) first<=timer;
           out_ptr<=out_ptr+1'b1;
           if(out_ptr==LAST_ROW) begin
             // Capture observes the preceding clock's registered outputs.
             // Reply ID, CRC, individual count, first, last, nominal MHz, all LE.
             packet<={CLOCK_MHZ,timer-32'd1,first-32'd1,32'd1<<AW,~crc,REPLY};
             slot<=0;state<=HEADER;row<=0;bank_id<=0;
           end
         end
       end
       HEADER: if(txready) begin
         packet<=packet>>8;slot<=slot+1'b1;
         if(slot==23) state<=FETCH;
       end
       FETCH: state<=(LANES==12) ? RESULT_WAIT : LATCH;
       RESULT_WAIT: state<=LATCH;
       LATCH: begin packet<={136'd0,result};slot<=0;state<=SEND;end
       SEND: if(txready) begin
         packet<=packet>>8;slot<=slot+1'b1;
         if(slot==6) begin
           if(last_event) begin state<=IDLE;complete<=1;end
           else state<=FETCH;
         end
       end
       default:state<=IDLE;
     endcase
   end
 end
endmodule

module replay #(parameter integer AW=12,MHZ=100,DIV=MHZ)(
 input wire clk,rst,rx, output wire tx,active,complete,fault);
 wire [7:0] byte_in,byte_out;
 wire got,bad,txready,sending;
 rx8 #(.DIV(DIV)) rx_i(clk,rst,rx,byte_in,got,bad);
 tx8 #(.DIV(DIV)) tx_i(clk,rst,sending,byte_out,txready,tx);
 replay_core #(.AW(AW),.MHZ(MHZ)) core_i(clk,rst,got,bad,txready,byte_in,
     sending,byte_out,active,complete,fault);
endmodule

// Each asynchronous source clears only its own release synchronizer.
// The combined signal is used only at synchronous reset inputs.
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

module nexys_top(input wire CLK100MHZ,CPU_RESETN,UART_TXD_IN,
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
 replay #(.MHZ(MHZ)) system_i(clk,rst,UART_TXD_IN,UART_RXD_OUT,LED[0],LED[1],LED[2]);
endmodule
