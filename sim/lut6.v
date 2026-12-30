// Simulation only, for open-source tools. Vivado resolves LUT6 from UNISIM.
module LUT6 #(parameter [63:0] INIT=0)(input wire I0,I1,I2,I3,I4,I5,output wire O);
 assign O=INIT[{I5,I4,I3,I2,I1,I0}];
endmodule
