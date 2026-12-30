// One application packet per accepted cycle. Reset starts a fresh instrument/window.
// E0 history, E1-E4 arithmetic, E5-E10 forest, E11 mock order.
module quote_engine(input wire clk,rst,take,input wire [255:0] packet,
 output reg valid,output reg [191:0] reply);
 wire [31:0] magic,seq,ts,b,a,u,v,flags;
 assign {flags,v,u,a,b,ts,seq,magic}=packet;
 reg [31:0] next_seq;
 reg poisoned;
 reg [5:0] warm;
 reg [29:0] bid,ask,oldbid,oldask,uq[0:16],vq[0:16];
 reg [30:0] mid[0:32];
 reg [31:0] stamp[0:32];
 wire invalid = poisoned || magic!=32'h3151424c || seq!=next_seq ||
     (warm!=0 && ts<stamp[0]) || flags>1 || b==0 || a<=b ||
     u==0 || v==0 || |{a[31:30],u[31:30],v[31:30]};
 reg [10:0] fire,error_pipe,warming,stop_buy,stop_sell;
 reg [31:0] id[0:10],bp[0:10],ap[0:10];
 integer i;
 always @(posedge clk) begin
   if(rst) begin
     next_seq<=0;warm<=0;poisoned<=0;fire<=0;
   end else begin
     fire<={fire[9:0],take};
     if(take) begin
       poisoned<=invalid;
       next_seq<=next_seq+1;
       if(warm<32) warm<=warm+1'b1;
       oldbid<=bid;oldask<=ask;bid<=b[29:0];ask<=a[29:0];
       mid[0]<={1'b0,b[29:0]}+{1'b0,a[29:0]}; stamp[0]<=ts;
       uq[0]<=u[29:0]; vq[0]<=v[29:0];
       for(i=1;i<=16;i=i+1) begin uq[i]<=uq[i-1];vq[i]<=vq[i-1];end
       for(i=1;i<=32;i=i+1) begin mid[i]<=mid[i-1];stamp[i]<=stamp[i-1];end
     end
   end
   error_pipe<={error_pipe[9:0],invalid};
   warming<={warming[9:0],warm<32};
   stop_buy<={stop_buy[9:0],flags[0] || a!=b+1 || v<1000};
   stop_sell<={stop_sell[9:0],flags[0] || a!=b+1 || u<1000};
   id[0]<=seq; bp[0]<=b; ap[0]<=a;
   for(i=1;i<=10;i=i+1) begin id[i]<=id[i-1];bp[i]<=bp[i-1];ap[i]<=ap[i-1];end
 end

 // Convert floor(x/100)>b to x>=100*(b+1). No division or saturation
 // is needed for interior int16 thresholds. Time is relative to session start.
 reg signed [36:0] z1[0:15],z2[0:15],z3[0:15],z4[0:15];
 reg signed [36:0] buy_inc,sell_inc,inc;
 reg [36:0] prefix[0:16];
 reg signed [36:0] flow4,flow16;
 reg first;
 integer k;
 always @(posedge clk) begin
   z1[0]<={7'd0,ask}-{7'd0,bid};
   z1[1]<={7'd0,uq[0]}; z1[2]<={7'd0,vq[0]};
   z1[4]<={7'd0,uq[0]}-{7'd0,uq[1]};
   z1[5]<={7'd0,vq[0]}-{7'd0,vq[1]};
   z1[6]<={5'd0,stamp[0]}-{5'd0,stamp[1]};
   z1[7]<={6'd0,mid[0]}-{6'd0,mid[1]};
   z1[8]<={6'd0,mid[0]}-{6'd0,mid[4]};
   z1[9]<={6'd0,mid[0]}-{6'd0,mid[16]};
   z1[10]<={6'd0,mid[0]}-{6'd0,mid[32]};
   z1[15]<={5'd0,stamp[0]}-{5'd0,stamp[32]};
   for(k=0;k<16;k=k+1) begin z2[k]<=z1[k]; z3[k]<=z2[k]; z4[k]<=z3[k]; end
   first<=id[0]==0;
   buy_inc<= (bid>=oldbid ? {7'd0,uq[0]} : 37'd0) -
             (bid<=oldbid ? {7'd0,uq[1]} : 37'd0);
   sell_inc<=(ask<=oldask ? {7'd0,vq[0]} : 37'd0) -
             (ask>=oldask ? {7'd0,vq[1]} : 37'd0);
   inc<=first ? 37'd0 : buy_inc-sell_inc;
   // Modulo prefix subtraction is exact. |16 increments| < 2^35.
   if(rst) prefix[0]<=0;
   else if(fire[2]) begin
     prefix[0]<=prefix[0]+inc;
     for(k=1;k<=16;k=k+1) prefix[k]<=prefix[k-1];
   end
   flow4<=prefix[0]-prefix[4];
   flow16<=prefix[0]-prefix[16];
 end
 wire [222:0] keys;
 `include "cuts.vh"
 wire scored;
 wire [1:0] side;
 wire signed [17:0] d,f,h;
 path_predictor forest(clk,rst,fire[4],keys,scored,side,d,f,h);
 wire blocked = side==2 ? stop_buy[10] : side==0 ? stop_sell[10] : (stop_buy[10] && stop_sell[10]);
 // A flat prediction has no liquidity requirement.
 reg [10:0] halt;
 always @(posedge clk) halt<={halt[9:0],flags[0] || a!=b+1};
 wire suppress=side==1 ? halt[10] : blocked;
 wire [7:0] status=error_pipe[10]?5:warming[10]?4:suppress?3:side==2?1:side==0?2:0;
 wire [31:0] price=status==1 ? ap[10] : status==2 ? bp[10] : 0;
 always @(posedge clk) begin
   valid<=!rst && scored;
   reply<={(warming[10]||error_pipe[10]) ? 56'd0 : {side,h,f,d},
       status,price==0 ? 32'd0 : 32'd1000,price,id[10],32'h314f424c};
 end
endmodule
