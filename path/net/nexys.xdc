# Digilent Nexys-A7-100T-Master.xdc, SMSC Ethernet PHY
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports {CLK100MHZ}]
set_property -dict {PACKAGE_PIN C12 IOSTANDARD LVCMOS33} [get_ports {CPU_RESETN}]
set_property -dict {PACKAGE_PIN H17 IOSTANDARD LVCMOS33} [get_ports {LED[0]}]
set_property -dict {PACKAGE_PIN K15 IOSTANDARD LVCMOS33} [get_ports {LED[1]}]
set_property -dict {PACKAGE_PIN J13 IOSTANDARD LVCMOS33} [get_ports {LED[2]}]
set_property -dict {PACKAGE_PIN D5 IOSTANDARD LVCMOS33} [get_ports {ETH_REFCLK}]
set_property -dict {PACKAGE_PIN B3 IOSTANDARD LVCMOS33} [get_ports {ETH_RSTN}]
set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports {ETH_CRSDV}]
set_property -dict {PACKAGE_PIN C10 IOSTANDARD LVCMOS33} [get_ports {ETH_RXERR}]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33} [get_ports {ETH_RXD[0]}]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports {ETH_RXD[1]}]
set_property -dict {PACKAGE_PIN B9 IOSTANDARD LVCMOS33} [get_ports {ETH_TXEN}]
set_property -dict {PACKAGE_PIN A10 IOSTANDARD LVCMOS33} [get_ports {ETH_TXD[0]}]
set_property -dict {PACKAGE_PIN A8 IOSTANDARD LVCMOS33} [get_ports {ETH_TXD[1]}]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
create_clock -name sys100 -period 10 [get_ports CLK100MHZ]
create_generated_clock -name rmii_ref -source [get_pins forward/C] -divide_by 1 [get_ports ETH_REFCLK]
# LAN8720A REF_CLK IN mode, 3..14 ns output, 4/1.5 ns setup/hold.
# Allow up to 1 ns extra round trip to RX and 0.5 ns TX skew per direction.
set_input_delay -clock rmii_ref -max 15 [get_ports {ETH_CRSDV ETH_RXERR ETH_RXD[*]}]
set_input_delay -clock rmii_ref -min 3 [get_ports {ETH_CRSDV ETH_RXERR ETH_RXD[*]}]
# 50 MHz RX sampler is shifted +2 ns. The symbol launched at 0 ns is
# captured at 22 ns, with hold checked at 2 ns against that same launch.
# UG903 positive phase shift: setup 2 also advances the default hold edge.
# No exception applies to TX, the sampler-to-MAC crossing or internal logic.
set_multicycle_path 2 -setup -end -from [get_ports {ETH_CRSDV ETH_RXERR ETH_RXD[*]}]
set_output_delay -clock rmii_ref -max 4.5 [get_ports {ETH_TXEN ETH_TXD[*]}]
set_output_delay -clock rmii_ref -min -2 [get_ports {ETH_TXEN ETH_TXD[*]}]
set_property IOB TRUE [get_ports {ETH_TXEN ETH_TXD[*]}]
set_false_path -from [get_ports CPU_RESETN]
set_false_path -to [get_ports {ETH_RSTN LED[*]}]
