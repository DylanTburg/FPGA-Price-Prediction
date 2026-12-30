`timescale 1ns/1ps
module reset_tb;
 reg clk=0,button_n=0,locked=0,run_clock=1;
 wire rst;
 replay_reset dut(.*);
 always #4 if(run_clock) clk=~clk;
 task check_reset(input logic want);
 begin
   #1;
   if(rst!==want) $fatal(1,"Reset mismatch at %0t, expected %b got %b",$time,want,rst);
 end endtask
 task release_check;
 begin
   repeat(2) begin @(posedge clk);check_reset(1);end
   @(posedge clk);check_reset(0);
 end endtask
 initial begin
   repeat(3) @(posedge clk);
   check_reset(1);
   @(negedge clk);button_n=1;
   repeat(5) begin @(posedge clk);check_reset(1);end
   @(negedge clk);locked=1;release_check();
   @(negedge clk);button_n=0;check_reset(1);button_n=1;release_check();
   @(negedge clk);run_clock=0;#12;locked=0;check_reset(1);
   #10;locked=1;#16;check_reset(1);run_clock=1;release_check();
   @(negedge clk);locked=0;button_n=0;check_reset(1);locked=1;
   repeat(4) begin @(posedge clk);check_reset(1);end
   @(negedge clk);button_n=1;@(posedge clk);check_reset(1);
   @(negedge clk);locked=0;check_reset(1);locked=1;release_check();
   $display("PASS reset startup, button, lock loss, stopped clock and overlapping sources");
   $finish;
 end
 initial begin #2000;$fatal(1,"reset test timeout");end
endmodule
