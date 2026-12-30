module path_tb;
 bit clk=0,rst=1,take=0;
 logic [255:0] pkt;
 wire valid;
 wire [191:0] result;
 quote_engine dut(clk,rst,take,pkt,valid,result);
 always #5 clk=!clk;
 reg [671:0] rows[0:4095];
 int pos,seen,cycle,j;
 int launched[0:4095];
 string name;
 task automatic run(input bit gaps);
   rst=1;take=0;repeat(3) @(negedge clk);
   rst=0;pos=0;seen=0;cycle=0;
   while(seen<4096 && cycle<10000) begin
      take=pos<4096 && (!gaps || (cycle%7!=1 && cycle%13!=4));
      if(take) begin pkt=rows[pos][255:0];launched[pos]=cycle;pos++; end
      else pkt='1;
      @(negedge clk);
      if(valid) begin
        if(cycle-launched[seen]!=9 || result!==rows[seen][447:256])
          $fatal(1,"cycle %d row %d got %h want %h",cycle,seen,result,rows[seen][447:256]);
        seen++;
      end
      if(dut.fire[2]) begin
        j=pos-1;
        while(j>0 && launched[j]>cycle-2) j--;
        if(rows[j][391:384]<4 && dut.keys!==rows[j][670:448])
          $fatal(1,"row %d predicates xor %h",j,dut.keys^rows[j][670:448]);
      end
      cycle++;
   end
   if(seen!=4096) $fatal(1,"missing replies");
   $display("PASS %s gaps=%d, exact predicates and packets, latency 9",name,gaps);
 endtask
 initial begin
    if(!$value$plusargs("SET=%s",name)) name="stress";
    $readmemh({"build/path/",name,".mem"},rows);
    run(0);
    take=1;repeat(5) @(negedge clk);
    run(1);
    $finish;
 end
endmodule
