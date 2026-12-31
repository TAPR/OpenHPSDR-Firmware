# Orion.sdc

#**************************************************************
# Time Information
#**************************************************************

set_time_format -unit ns -decimal_places 3

#**************************************************************
# Create Clock (base clocks, external to the FPGA)
#**************************************************************

create_clock -name {_122MHz} -period 8.138 -waveform { 0.000 4.069 } [get_ports {_122MHz}]
create_clock -name {LTC2208_122MHz} -period 8.138 -waveform { 0.000 4.069 } [get_ports {LTC2208_122MHz}]
create_clock -name {LTC2208_122MHz_2} -period 8.138 -waveform { 0.000 4.069 } [get_ports {LTC2208_122MHz_2}]
create_clock -name {OSC_10MHZ} -period 100.000 -waveform { 0.000 50.000 } [get_ports {OSC_10MHZ}]
create_clock -name {PHY_CLK125} -period 8.000 -waveform { 0.000 4.000 } [get_ports {PHY_CLK125}]
create_clock -name {PHY_RX_CLOCK} -period 8.000 -waveform { 2.000 6.000 } [get_ports {PHY_RX_CLOCK}]
create_clock -name {CLOCK_25MHZ} -period 40.000 -waveform { 0.000 20.000 } [get_ports {CLOCK_25MHZ}]

#virtual base clocks on required inputs
create_clock -name {virt_PHY_RX_CLOCK} -period 8.000 -waveform { 0.000 4.000 } 
create_clock -name {virt_122MHz} -period 8.138 -waveform { 0.000 4.069 } 
create_clock -name {virt_CBCLK} -period 325.520 -waveform { 0.000 162.760 } 

# Engineering fit. External budgets are assumptions pending board characterization.
# Keep each virtual launch clock related to its physical capture clock.
derive_pll_clocks
#assign more familiar names!
set _122_90 {PLL_IF_inst|altpll_component|auto_generated|pll1|clk[0]}
set CMCLK  {PLL_IF_inst|altpll_component|auto_generated|pll1|clk[1]}
set CBCLK  {PLL_IF_inst|altpll_component|auto_generated|pll1|clk[2]}
set CLRCLK {PLL_IF_inst|altpll_component|auto_generated|pll1|clk[3]}

set clock_12_5MHz {network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[2]}
set clock_2_5MHz  {network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[3]}

#**************************************************************
# Create Generated Clock (internal to the FPGA)
#**************************************************************
# NOTE: Whilst derive_pll_clocks constrains PLL clocks if these are connected to an FPGA output pin then a generated
# clock needs to be attached to the pin and a false path set to it

# Use c0 as derived. c1 already has +2333 ps in tx_pll.v.
# Reference output delays to a copy of c1 at the actual forwarded clock pin.
set tx_clock {network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[0]}
set tx_forward {network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[1]}
create_generated_clock -name PHY_TX_CLOCK -source [get_pins $tx_forward] -divide_by 1 [get_ports {PHY_TX_CLOCK}]

create_generated_clock -name data_clk -source $CMCLK -divide_by 2

# data_clk2 = CBCLK/4 used by Attenuator
create_generated_clock -name data_clk2 -source $CBCLK -divide_by 4

# The telemetry converter uses a locally generated 7.68 MHz serial clock.
# It is synchronous to its own 30.72 MHz state machine, not CBCLK/4.
# Its PLL shares remote Y27. No external alignment to Y27 is required.
# A virtual /4 reference represents active clocks. Frame gaps lengthen low.
set meter_parent {PLL_30MHz_inst|altpll_component|auto_generated|pll1|clk[0]}
create_generated_clock -name meter_spi -source [get_pins $meter_parent] -divide_by 4

# PLL generated clocks feeding output pins 
create_generated_clock -name CBCLK   -source $CBCLK  [get_ports CBCLK]
create_generated_clock -name CMCLK   -source $CMCLK  [get_ports CMCLK]
create_generated_clock -name CLRCIN  -source $CLRCLK [get_ports CLRCIN]
create_generated_clock -name CLRCOUT -source $CLRCLK [get_ports CLRCOUT]

#**************************************************************
# Set Clock Groups
#**************************************************************
set_clock_groups -asynchronous  -group { \
					PHY_CLK125 \
					network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[0] \
					network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[1] \
					network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[2] \
					network_inst|tx_pll_inst|altpll_component|auto_generated|pll1|clk[3] \
					PHY_TX_CLOCK \
				       } \
				-group { \
					LTC2208_122MHz \
					LTC2208_122MHz_2 \
                    virt_122MHz virt_CBCLK \
					_122MHz \
					PLL_IF_inst|altpll_component|auto_generated|pll1|clk[0] \
					PLL_IF_inst|altpll_component|auto_generated|pll1|clk[1] \
					PLL_IF_inst|altpll_component|auto_generated|pll1|clk[2] \
					PLL_IF_inst|altpll_component|auto_generated|pll1|clk[3] \
					PLL_inst|altpll_component|auto_generated|pll1|clk[0] \
					PLL_30MHz_inst|altpll_component|auto_generated|pll1|clk[0] \
					data_clk \
					data_clk2 meter_spi \
					CBCLK \
					CMCLK \
					CLRCIN \
					CLRCOUT \
				       } \
				-group {OSC_10MHZ} \
				-group {PHY_RX_CLOCK virt_PHY_RX_CLOCK} \
                -group {CLOCK_25MHZ}
derive_clock_uncertainty

# Ask the fitter for extra headroom on internal paths. These are additional
# setup and hold targets only. Sign-off and all independent reports retain the full
# derived uncertainty, original periods, I/O budgets and exceptions below.
if {[info exists ::quartus(nameofexecutable)] && $::quartus(nameofexecutable) eq "quartus_fit"} {
    set dac_pll {PLL_IF_inst|altpll_component|auto_generated|pll1|clk[0]}
    foreach {src_clk dst_clk reserve} [list \
            LTC2208_122MHz LTC2208_122MHz 0.650 \
            PHY_RX_CLOCK PHY_RX_CLOCK 0.950 \
            $tx_clock $tx_clock 1.000 \
            LTC2208_122MHz $dac_pll 1.100 \
            $dac_pll $dac_pll 0.950] {
        set_clock_uncertainty -add -setup -from [get_clocks [list $src_clk]] -to [get_clocks [list $dst_clk]] $reserve
        set_clock_uncertainty -add -hold -enable_same_physical_edge -from [get_clocks [list $src_clk]] -to [get_clocks [list $dst_clk]] 0.030
    }
    post_message -type info "E115 added internal fitter setup and hold margins"
}
# KSZ9031RNX model (DS00002117J, pp. 22, 58). Require 1 ns TX
# setup and hold. RX 1.2 ns less 180 ps nominal configured clock
# advance gives 1.02 ns before capture. Keep 1.2 ns after capture.
# KSZ9021 DS00003050A pp.32,53. F067/0000/7777 puts RXC 1.80 ns
# after data and control (+/-0.5 ns). No additional PCB skew assumed.
# TXC is adjusted by -0.12 ns. To stay in the 1.0..2.6 ns window at
# a 4 ns half cycle, constrain FPGA TX to 1.12 setup and 1.28 hold.
# Apply the tighter of the two models to each edge. Confirm the board
# delay, duty cycle and jitter budget before hardware qualification.
		

#**************************************************************
# Set Output Delay
#**************************************************************

# If setup and hold delays are equal then only need to specify once without max or min 

#12.5MHz clock for Config EEPROM  +/- 10nS
set_output_delay  10 -clock $clock_12_5MHz {ASMI_interface:ASMI_int_inst|ASMI:ASMI_inst|ASMI_altasmi_parallel_smm2:ASMI_altasmi_parallel_smm2_component|sd2~ALTERA_DCLK ASMI_interface:ASMI_int_inst|ASMI:ASMI_inst|ASMI_altasmi_parallel_smm2:ASMI_altasmi_parallel_smm2_component|sd2~ALTERA_SCE ASMI_interface:ASMI_int_inst|ASMI:ASMI_inst|ASMI_altasmi_parallel_smm2:ASMI_altasmi_parallel_smm2_component|sd2~ALTERA_SDO }

#122.88MHz clock for Tx DAC 
set_output_delay 0.8 -clock _122MHz {DACD[*]} -add_delay

set_output_delay  -max 1.12 -clock PHY_TX_CLOCK [get_ports {PHY_TX[*]}] -add_delay
set_output_delay  -min -1.28 -clock PHY_TX_CLOCK [get_ports {PHY_TX[*]}]  -add_delay
set_output_delay  -max 1.12 -clock PHY_TX_CLOCK [get_ports {PHY_TX[*]}]  -clock_fall -add_delay
set_output_delay  -min -1.28 -clock PHY_TX_CLOCK [get_ports {PHY_TX[*]}]  -clock_fall -add_delay

set_output_delay  -max 1.12 -clock PHY_TX_CLOCK [get_ports {PHY_TX_EN}] -add_delay
set_output_delay  -min -1.28 -clock PHY_TX_CLOCK [get_ports {PHY_TX_EN}]  -add_delay
set_output_delay  -max 1.12 -clock PHY_TX_CLOCK [get_ports {PHY_TX_EN}]  -clock_fall -add_delay
set_output_delay  -min -1.28 -clock PHY_TX_CLOCK [get_ports {PHY_TX_EN}]  -clock_fall -add_delay

# Set false paths to remove irrelevant setup and hold analysis
set_false_path -fall_from [get_clocks $tx_clock] -rise_to [get_clocks PHY_TX_CLOCK] -setup
set_false_path -rise_from [get_clocks $tx_clock] -fall_to [get_clocks PHY_TX_CLOCK] -setup
set_false_path -fall_from [get_clocks $tx_clock] -fall_to [get_clocks PHY_TX_CLOCK] -hold
set_false_path -rise_from [get_clocks $tx_clock] -rise_to [get_clocks PHY_TX_CLOCK] -hold

# Attenuators - min is referenced to falling edge of clock 
set_output_delay  10  -clock data_clk { ATTN_DATA* ATTN_LE* MICBIAS_ENABLE MICBIAS_SELECT MIC_SIG_SELECT PTT_SELECT } -add_delay
set_output_delay  10  -clock data_clk { ATTN_DATA* ATTN_LE* MICBIAS_ENABLE MICBIAS_SELECT MIC_SIG_SELECT PTT_SELECT } -clock_fall -add_delay

#TLV320 SPI  
set_output_delay  20 -clock data_clk { MOSI nCS} -add_delay

#TLV320 Data out 
set_output_delay  10 -clock $CBCLK {CDIN CMODE} -add_delay

#Alex  uses CBCLK/4
set_output_delay  10 -clock data_clk2 { SPI_SDO J15_5 J15_6} -add_delay

#EEPROM (2.5MHz)
set_output_delay  40 -clock $clock_2_5MHz {SCK SI CS} -add_delay

#ADC78H90 
set_output_delay  10 -clock meter_spi {ADCMOSI nADCCS} -add_delay

#PHY (2.5MHz)
set_output_delay  10 -clock $clock_2_5MHz {PHY_MDIO} -add_delay

#************************************************************** 
# Set Input Delay
#**************************************************************

# If setup and hold delays are equal then only need to specify once without max or min 

#12.5MHz clock for Config EEPROM  +/- 10nS setup and hold
set_input_delay 10  -clock  $clock_12_5MHz { ASMI_interface:ASMI_int_inst|ASMI:ASMI_inst|ASMI_altasmi_parallel_smm2:ASMI_altasmi_parallel_smm2_component|sd2~ALTERA_DATA0 }

# data from LTC2208 +/- 2nS setup and hold 
set_input_delay -add_delay  -clock [get_clocks {virt_122MHz}]  2.000 [get_ports {INA[*]}]
set_input_delay -add_delay  -clock [get_clocks {virt_122MHz}]  2.000 [get_ports {INA_2[*]}]

## RGMII RX with configured pad delay, see above

# data from PHY
set_input_delay  -max 0.98  -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {PHY_RX[*]}]
set_input_delay  -min -0.8 -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {PHY_RX[*]}] 				
set_input_delay  -max 0.98 -clock_fall -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {PHY_RX[*]}]
set_input_delay  -min -0.8 -clock_fall -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {PHY_RX[*]}]	

set_input_delay  -max 0.98  -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {RX_DV}]
set_input_delay  -min -0.8 -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {RX_DV}] 				
set_input_delay  -max 0.98 -clock_fall -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {RX_DV}]
set_input_delay  -min -0.8 -clock_fall -clock [get_clocks virt_PHY_RX_CLOCK] -add_delay [get_ports {RX_DV}]	

# Set false paths to remove irrelevant setup and hold analysis
set_false_path -fall_from [get_clocks virt_PHY_RX_CLOCK] -rise_to [get_clocks {PHY_RX_CLOCK}] -setup
set_false_path -rise_from [get_clocks virt_PHY_RX_CLOCK] -fall_to [get_clocks {PHY_RX_CLOCK}] -setup
set_false_path -fall_from [get_clocks virt_PHY_RX_CLOCK] -fall_to [get_clocks {PHY_RX_CLOCK}] -hold
set_false_path -rise_from [get_clocks virt_PHY_RX_CLOCK] -rise_to [get_clocks {PHY_RX_CLOCK}] -hold

#TLV320 Data in +/- 20nS setup and hold
set_input_delay  20  -clock virt_CBCLK  {CDOUT} -add_delay

#EEPROM Data in +/- 40nS setup and hold
set_input_delay  40  -clock $clock_2_5MHz {SO} -add_delay 

#PHY PHY_MDIO Data in +/- 10nS setup and hold
set_input_delay  10  -clock $clock_2_5MHz -reference_pin [get_ports PHY_MDC] {PHY_MDIO} -add_delay

#ADC78H90 Data in +/- 10nS setup and hold
set_input_delay  10  -clock meter_spi {ADCMISO} -add_delay


#**************************************************************
# Use native setup/hold relationships. No clock-wide min/max
# delays or unproven header multicycles. Restore only with design evidence.
# Set False Paths
#**************************************************************
 


# Set false path to generated clocks that feed output pins
set_false_path -to [get_ports {CMCLK CBCLK CLRCIN CLRCOUT ATTN_CLK* SSCK ADCCLK SPI_SCK PHY_MDC}]

# 'get_keepers' denotes either ports or registers
# don't need fast paths to the LEDs and adhoc outputs so set false paths so Timing will be ignored
set_false_path -to [get_keepers { Status_LED DEBUG_LED* DITH* FPGA_PTT  NCONFIG  RAND*  USEROUT* FPGA_PLL DAC_ALC DRIVER_PA_EN CTRL_TRSW IO1 TX_ATTEN* atu_ctrl}]

#don't need fast paths from the following inputs
set_false_path -from [get_keepers  {ANT_TUNE IO2 IO4 IO5 IO6 IO8 KEY_DASH KEY_DOT OVERFLOW* PTT MODE2 TX_ATTEN_SELECT}]
