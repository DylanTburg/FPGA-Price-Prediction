module net_tb;
  bit clk=0,rst=1,crs=0,rxerr=0;
  logic [1:0] rxd=0;
  wire txen,received,answered,fault;
  wire [1:0] txd;
  demo_mac mac(clk,rst,crs,rxerr,rxd,txen,txd,received,answered,fault);
  always #5 clk=!clk;
  reg [1391:0] rows[0:133];
  integer i,k,n,m;
  initial begin
    $readmemh("build/path/network.mem",rows);
    repeat(10) @(negedge clk);
    rst=0;
    for(i=0;i<134;i++) begin
      n=rows[i][695:688]*4;m=rows[i][1391:1384]*4;
      for(k=0;k<n;k++) begin
         crs=(i%2==0 || k<n-16 || k%2==1);
         rxd=rows[i][k*2+:2];
         @(negedge clk);
      end
      crs=0;rxd=0;
      k=0;
      while(!txen && k<100) begin @(negedge clk); k++;end
      if(txen!=(m!=0)) $fatal(1,"reply presence %d wanted %d, crc %h, ip %h, udp %h",i,m,mac.bytecrc,mac.ips,mac.udps);
      for(k=0;k<m;k++) begin
         if(!txen || txd!==rows[i][696+k*2+:2]) $fatal(1,"response %d pair %d got %d want %d",i,k,txd,rows[i][696+k*2+:2]);
         @(negedge clk);
      end
      if(txen || fault) $fatal(1,"unexpected tx/fault");
      repeat(60) @(negedge clk);
    end
    $display("PASS 134 frames: ARP, FCS/IP/UDP rejection, resets and 128 quote responses");
    $finish;
  end
endmodule
