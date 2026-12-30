// Point-to-point, one request outstanding. 100 Mb/s full duplex, RMII 50 MHz.
// Fixed untagged IPv4 / UDP service, no routing, fragmentation or IP options.
// IPs 192.0.2.1 (tester) and 192.0.2.2 (device). Locally administered MAC.
module demo_mac(input wire clk,rst,crs,rxerr,input wire [1:0] rxd,
 output reg txen,output reg [1:0] txd,output reg received,answered,fault);
 localparam [47:0] MAC=48'h020000000002;
 localparam [31:0] HOST=32'hc0000201, OUR=32'hc0000202;
 function [31:0] crc2;
   input [31:0] prev;
   input [1:0] pair;
   reg [31:0] t;
   begin
     t=(prev>>1)^((prev[0]^pair[0])?32'hedb88320:0);
     crc2=(t>>1)^((t[0]^pair[1])?32'hedb88320:0);
   end
 endfunction
 function [15:0] fold;
   input [21:0] sum;
   reg [16:0] a;
   begin a={1'b0,sum[15:0]}+{11'd0,sum[21:16]};fold=a[15:0]+{15'd0,a[16]};end
 endfunction
 reg [623:0] frame;
 reg [31:0] rxcrc;
 reg [5:0] prior;
 reg [1:0] phase;
 reg [6:0] idx;
 reg [4:0] pre;
 reg inframe,oldcrs,failed,done;
 reg [21:0] ips,udps;
 reg [7:0] high;
 wire [7:0] oct={rxd,prior};
 // CRS_DV may toggle in the tail. Two consecutive lows terminate reception.
 // The first idle pair may be sampled after the FCS, so retain the last byte CRC.
 reg [31:0] bytecrc;
 always @(posedge clk) begin
   oldcrs<=crs;done<=0;
   if(rst) begin
      inframe<=0;pre<=0;oldcrs<=0;
   end else if(!inframe) begin
      if(crs && rxd==1) begin if(!(&pre)) pre<=pre+1'b1;end
      else begin
        pre<=0;
        if(crs && rxd==3 && pre>=7) begin
          inframe<=1;idx<=0;phase<=0;rxcrc<=32'hffffffff;
          failed<=rxerr;ips<=0;udps<=22'd57; // UDP pseudoheader protocol + length
        end
      end
   end else if(!crs && !oldcrs) begin
      inframe<=0;done<=1;pre<=0;
   end else begin
      phase<=phase+1'b1;
      prior<={rxd,prior[5:2]};
      rxcrc<=crc2(rxcrc,rxd);
      if(rxerr) failed<=1;
      if(phase==3) begin
        if(idx<78) frame[idx*8+:8]<=oct;
        else failed<=1;
        if(idx<79) idx<=idx+1'b1;
        bytecrc<=crc2(rxcrc,rxd);
        if(!idx[0]) high<=oct;
        if(idx[0] && idx>=15 && idx<=33) ips<=ips+{6'd0,high,oct};
        if(idx[0] && idx>=27 && idx<=73) udps<=udps+{6'd0,high,oct};
      end
   end
 end
 // Header byte order on the wire. Body starts at byte 42.
 wire [335:0] h;
 genvar j;
 generate for(j=0;j<42;j=j+1) begin:swap
    assign h[335-8*j-:8]=frame[8*j+:8];
 end endgenerate
 wire [47:0] peer=h[287:240];
 wire [15:0] sport=h[63:48];
 wire [255:0] payload=frame[336+:256];
 wire arp=idx==64 && h[239:160]==80'h08060001080006040001 &&
         h[159:112]==peer && h[111:80]==HOST && h[31:0]==OUR;
 wire udp=idx==78 && h[335:288]==MAC && h[239:216]==24'h080045 &&
       h[207:192]==16'd60 && (h[175:160]&16'hbfff)==0 &&
       h[159:152]!=0 && h[151:144]==17 && h[127:96]==HOST &&
       h[95:64]==OUR && sport!=0 && h[47:16]==32'hbf690028 &&
       fold(ips)==16'hffff && (h[15:0]==0 || fold(udps)==16'hffff);
 wire good=done && !failed && bytecrc==32'hdebb20e3 && !peer[40];
 wire reset_msg=payload=={224'd0,32'h3052424c}; // LBR0
 wire quote=payload[31:0]==32'h3151424c;
 reg [47:0] dest;
 reg [15:0] port;
 reg take,reset_core,pending,arp_send,ack;
 wire valid;
 wire [191:0] result;
 quote_engine engine(clk,rst||reset_core,take,payload,valid,result);
 wire [191:0] body=ack ? {160'd0,32'h3041424c} : result; // LBA0
 wire [191:0] netbody;
 generate for(j=0;j<24;j=j+1) begin:swaptx
   assign netbody[191-8*j-:8]=body[j*8+:8];
 end endgenerate
 // Static IPv4 checksum for DF, TTL 64, 52 bytes. IPv4 UDP checksum disabled on TX.
 wire [527:0] outgoing=arp_send ?
    {dest,MAC,80'h08060001080006040002,MAC,OUR,dest,HOST,192'd0} :
    {dest,MAC,16'h0800,160'h45000034000040004011b6b5c0000202c0000201,
      16'hbf69,port,32'h00200000,netbody};
 wire [527:0] txbytes;
 generate for(j=0;j<66;j=j+1) begin:order
   assign txbytes[8*j+:8]=outgoing[527-8*j-:8];
 end endgenerate
 reg [591:0] shift;
 reg [8:0] remaining;
 reg [31:0] txcrc;
 reg [4:0] fcs;
 reg [5:0] idle;
 reg [5:0] head;
 wire busy=remaining!=0 || fcs!=0 || idle!=0;
 always @(posedge clk) begin
   take<=0;reset_core<=0;arp_send<=0;ack<=0;
   txen<=0;txd<=0;
   if(rst) begin
      pending<=0;remaining<=0;fcs<=0;idle<=0;received<=0;answered<=0;fault<=0;
   end else begin
     if(good && (arp || (udp && (quote || reset_msg)))) begin
       if(!busy && !pending) begin
          dest<=peer;port<=sport;
          pending<=1;
          if(arp) arp_send<=1;
          else if(reset_msg) begin reset_core<=1;ack<=1;fault<=0;end
          else begin take<=1;received<=1;end
       end else fault<=1;
     end
     if(arp_send || ack || valid) begin
       if(valid) begin answered<=1;if(result[135:128]==5)fault<=1;end
       shift<={txbytes,64'hd555555555555555};
       remaining<=arp_send?272:296;
       pending<=0;txcrc<=32'hffffffff;head<=32;
     end else if(remaining!=0) begin
       txen<=1;txd<=shift[1:0];shift<=shift>>2;remaining<=remaining-1'b1;
       if(head!=0) head<=head-1'b1;
       else txcrc<=crc2(txcrc,shift[1:0]);
       if(remaining==1) fcs<=16;
     end else if(fcs!=0) begin
       txen<=1;txd<=~txcrc[1:0];txcrc<=txcrc>>2;fcs<=fcs-1'b1;
       if(fcs==1) idle<=48;
     end else if(idle!=0) idle<=idle-1'b1;
   end
 end
endmodule
