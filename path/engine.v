// One complete packet can be accepted each clock. All histories advance by
// accepted quote count, while bubbles advance through the five forest stages.
module quote_engine(input wire clk,rst,take,input wire [255:0] packet,
 output reg valid,output reg [191:0] reply);
 wire [31:0] magic,seq,ts,b,a,u,v,flags;
 assign {flags,v,u,a,b,ts,seq,magic}=packet;
 reg [31:0] next_seq;
 reg [5:0] warm;
 reg [29:0] bid,ask,prev_u,prev_v,uq[0:16],vq;
 reg [30:0] mid[0:32],total[0:16];
 reg [31:0] stamp[0:32];
 reg [8:0] fire,warming,small_ask,small_bid;
 reg [31:0] id[0:8],bp[0:8],ap[0:8];
 reg bad_tag,bad_seq,bad_time,bad_width,bad_price,bad_size,first;
 reg ge_bid,le_bid,ge_ask,le_ask;
 reg [7:0] error_pipe,halt;
 reg kill,poisoned;
 wire invalid=poisoned || bad_tag || bad_seq || bad_time ||
              bad_width || bad_price || bad_size;
 integer i;
 always @(posedge clk) begin
   // E0: separate validation checks. No reduction tree on the RAM output.
   bad_tag<=magic!=32'h3151424c;
   bad_seq<=seq!=next_seq;
   bad_time<=warm!=0 && ts<stamp[0];
   bad_width<=flags>1 || |{a[31:30],u[31:30],v[31:30]};
   bad_price<=b==0 || a<=b;
   bad_size<=u==0 || v==0;
   first<=warm==0;
   ge_bid<=b[29:0]>=bid; le_bid<=b[29:0]<=bid;
   ge_ask<=a[29:0]>=ask; le_ask<=a[29:0]<=ask;
   kill<=flags[0];
   if(rst) begin
     next_seq<=0;warm<=0;poisoned<=0;fire<=0;
   end else begin
     fire<={fire[7:0],take};
     // E1: once invalid, fail closed for this entire session.
     if(fire[0]) poisoned<=invalid;
     if(take) begin
       next_seq<=next_seq+1;
       if(warm<32) warm<=warm+1'b1;
       bid<=b[29:0];ask<=a[29:0];
       prev_u<=uq[0];prev_v<=vq;uq[0]<=u[29:0];vq<=v[29:0];
       total[0]<={1'b0,u[29:0]}+{1'b0,v[29:0]};
       mid[0]<={1'b0,b[29:0]}+{1'b0,a[29:0]};stamp[0]<=ts;
       for(i=1;i<=16;i=i+1) begin uq[i]<=uq[i-1];total[i]<=total[i-1];end
       for(i=1;i<=32;i=i+1) begin mid[i]<=mid[i-1];stamp[i]<=stamp[i-1];end
     end
   end
   error_pipe<={error_pipe[6:0],invalid};
   warming<={warming[7:0],warm<32};
   small_ask<={small_ask[7:0],v<1000};
   small_bid<={small_bid[7:0],u<1000};
   halt<={halt[6:0],kill || ask!=bid+1'b1};
   id[0]<=seq;bp[0]<=b;ap[0]<=a;
   for(i=1;i<=8;i=i+1) begin id[i]<=id[i-1];bp[i]<=bp[i-1];ap[i]<=ap[i-1];end
 end

 // E1: signed unscaled features. E2: align with the rolling totals.
 reg signed [36:0] z1[0:15],z2[0:15];
 reg [36:0] buy_inc,sell_inc;
 reg [36:0] expiry[0:15];
 reg [15:0] occupied;
 reg signed [36:0] flow4,flow16;
 // rolling' = rolling + bid_inc - ask_inc + (old_ask_inc - old_bid_inc).
 // Two carry-save levels, one carry chain. The low carry bit supplies
 // the +1 for the inverted ask term. |flow16| < 2^35.
 function [36:0] roll;
   input [36:0] current,bi,si,drop;
   reg [36:0] s,c,p,q;
   begin
     s=current^bi^~si;
     c=(current&bi)|(current&~si)|(bi&~si);
     p={c[35:0],1'b1};
     q=(s&p)|(s&drop)|(p&drop);
     roll=(s^p^drop)+{q[35:0],1'b0};
   end
 endfunction
 integer k;
 always @(posedge clk) begin
   z1[0]<={7'd0,ask}-{7'd0,bid};
   z1[1]<={7'd0,uq[0]};z1[2]<={7'd0,vq};
   z1[4]<={7'd0,uq[0]}-{7'd0,prev_u};
   z1[5]<={7'd0,vq}-{7'd0,prev_v};
   z1[6]<={5'd0,stamp[0]}-{5'd0,stamp[1]};
   z1[7]<={6'd0,mid[0]}-{6'd0,mid[1]};
   z1[8]<={6'd0,mid[0]}-{6'd0,mid[4]};
   z1[9]<={6'd0,mid[0]}-{6'd0,mid[16]};
   z1[10]<={6'd0,mid[0]}-{6'd0,mid[32]};
   z1[15]<={5'd0,stamp[0]}-{5'd0,stamp[32]};
   // The other five features have dedicated ratio and flow datapaths.
   for(k=0;k<16;k=k+1)
     if(k!=3 && (k<11 || k==15)) z2[k]<=z1[k];
   buy_inc<=((ge_bid && !first)?{7'd0,uq[0]}:37'd0)-
            ((le_bid && !first)?{7'd0,prev_u}:37'd0);
   sell_inc<=((le_ask && !first)?{7'd0,vq}:37'd0)-
             ((ge_ask && !first)?{7'd0,prev_v}:37'd0);
   if(rst) begin flow4<=0;flow16<=0;occupied<=0;end
   else if(fire[1]) begin
     occupied<={occupied[14:0],1'b1};
     expiry[0]<=sell_inc-buy_inc;
     for(k=1;k<16;k=k+1) expiry[k]<=expiry[k-1];
     flow4<=roll(flow4,buy_inc,sell_inc,occupied[3]?expiry[3]:37'd0);
     flow16<=roll(flow16,buy_inc,sell_inc,occupied[15]?expiry[15]:37'd0);
   end
 end
 wire [222:0] keys;
 `include "cuts.vh"
 wire scored;
 wire [1:0] side;
 wire signed [17:0] d,f,h;
 // E3: local split registers. E4: leaf ROMs. E5-E8: scores and label.
 path_predictor forest(clk,rst,fire[2],keys,scored,side,d,f,h);
 wire suppress=halt[7] || (side==2 && small_ask[8]) || (side==0 && small_bid[8]);
 wire [7:0] status=error_pipe[7]?5:warming[8]?4:suppress?3:side==2?1:side==0?2:0;
 wire [31:0] price=status==1 ? ap[8] : status==2 ? bp[8] : 0;
 // E9: keep the final price mux separate from the forest's score comparisons.
 always @(posedge clk) begin
   valid<=!rst && scored;
   reply<={(warming[8]||error_pipe[7]) ? 56'd0 : {side,h,f,d},
       status,(status==1 || status==2) ? 32'd1000 : 32'd0,price,id[8],32'h314f424c};
 end
endmodule
