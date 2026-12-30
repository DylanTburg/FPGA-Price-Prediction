module net_top(input wire CLK100MHZ,CPU_RESETN,ETH_CRSDV,ETH_RXERR,
 input wire [1:0] ETH_RXD,output wire ETH_REFCLK,ETH_RSTN,
 output reg ETH_TXEN,output reg [1:0] ETH_TXD,output wire [2:0] LED);
 wire fb,fb0,c0,c1,clk,sample,locked;
 MMCME2_BASE #(.CLKIN1_PERIOD(10.0),.DIVCLK_DIVIDE(1),.CLKFBOUT_MULT_F(10.0),
   .CLKOUT0_DIVIDE_F(20.0),.CLKOUT1_DIVIDE(20),.CLKOUT1_PHASE(36.0)) clocks(
   .CLKIN1(CLK100MHZ),.CLKFBIN(fb),.CLKFBOUT(fb0),.CLKOUT0(c0),.CLKOUT1(c1),
   .LOCKED(locked),.PWRDWN(1'b0),.RST(!CPU_RESETN));
 BUFG b0(.I(c0),.O(clk));
 BUFG b1(.I(c1),.O(sample));
 BUFG bf(.I(fb0),.O(fb));
 ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) forward(.C(clk),.CE(1'b1),.D1(1'b1),
   .D2(1'b0),.Q(ETH_REFCLK),.R(1'b0),.S(1'b0));
 (* ASYNC_REG="TRUE" *) reg [2:0] ready=0;
 always @(posedge clk or negedge locked)
   if(!locked) ready<=0; else ready<={ready[1:0],1'b1};
 reg [19:0] count=0;
 always @(posedge clk)
   if(!ready[2])count<=0;else if(!count[19])count<=count+1'b1;
 assign ETH_RSTN=count[19];
 (* IOB="TRUE" *) reg [3:0] sampled;
 always @(posedge sample) sampled<={ETH_CRSDV,ETH_RXERR,ETH_RXD};
 wire txen;wire [1:0] txd;
 always @(negedge clk) begin ETH_TXEN<=txen;ETH_TXD<=txd;end
 demo_mac mac(clk,!count[19],sampled[3],sampled[2],sampled[1:0],
               txen,txd,LED[0],LED[1],LED[2]);
endmodule
