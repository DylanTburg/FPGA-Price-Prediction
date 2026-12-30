// Reduced-depth wire test. Loop through two independent sessions, with UART framing and all RAM cycles.
module serial_tb;
 bit clk=0,rst=1,rx=1;
 wire tx,active,complete,fault;
 localparam integer DIV=10, N=64;
 packet_replay #(.AW(6),.DIV(DIV)) board(clk,rst,rx,tx,active,complete,fault);
 always #5 clk=!clk;
 reg [671:0] rows[0:4095];
 reg [191:0] data;
 reg [31:0] crc;
 integer i,j;
 task automatic send(input [7:0] v);
   int k;
   rx=0;repeat(DIV) @(negedge clk);
   for(k=0;k<8;k++) begin rx=v[k];repeat(DIV) @(negedge clk);end
   rx=1;repeat(DIV) @(negedge clk);
 endtask
 task automatic receive;
   int k;
   for(k=0;k<24;k++) begin
     @(negedge tx);
     repeat(DIV+DIV/2) @(negedge clk);
     for(int bitpos=0;bitpos<8;bitpos++) begin
       data[8*k+bitpos]=tx;
       repeat(DIV) @(negedge clk);
     end
     if(!tx) $fatal(1,"stop bit");
   end
 endtask
 initial begin
   repeat(1200000) @(negedge clk);
   $fatal(1,"timeout");
 end
 initial begin
    $readmemh("build/path/stress.mem",rows);
    repeat(8) @(negedge clk);
    rst=0;
    repeat(2) begin
       send("L");send("B");send("P");send("1");
       crc='1;
       for(i=0;i<N;i++) for(j=0;j<32;j++) begin
          send(rows[i][8*j+:8]);
          for(int k=0;k<8;k++) crc=(crc>>1)^((crc[0]^rows[i][8*j+k])?32'hedb88320:0);
       end
       receive();
       if(data!=={32'd10,32'd72,32'd9,32'd64,~crc,32'h3153504c}) $fatal(1,"header %h",data);
       for(i=0;i<N;i++) begin
          receive();
          if(data!==rows[i][447:256]) $fatal(1,"bad packet %d",i);
       end
       if(!complete || fault) $fatal(1,"session");
       $display("PASS 64 UART packets, timing, checksum and responses");
    end
    $finish;
 end
endmodule
