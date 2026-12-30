//
//  HPSDR - High Performance Software Defined Radio
//
//  Metis code. 
//
//  This program is free software; you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation; either version 2 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program; if not, write to the Free Software
//  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA


//  Metis code copyright 2010, 2011, 2012, 2013 Alex Shovkoplyas, VE3NEA.


// 2021 Updated to support KSZ9021RN and KSZ9031RN on Hermes-Lite 2.0, KF7O.

//-----------------------------------------------------------------------------
// initialize the PHY device on startup
// by writing config data to its MDIO registers; 
// continuously read PHY status from the MDIO registers
//-----------------------------------------------------------------------------

module phy_cfg(
  //input
  input clock,        //2.5 MHZ
  input init_request,
  
  //output
  output reg [1:0] speed,
  output reg duplex,
  output reg is_9031,
  
  //hardware pins
  inout mdio_pin,
  output mdc_pin  
);



//mdio register values
logic [15:0] values [19:0];

//mdio register addresses 
logic [4:0] addresses [19:0];

reg [4:0] word_no;
reg [1:0] phychip = 2'b00;
reg id_started = 1'b0;
reg configured = 1'b0;

//-----------------------------------------------------------------------------
//                            state machine
//-----------------------------------------------------------------------------

reg init_required = 1'b0;
wire ready;
wire [15:0] rd_data;
reg rd_request, wr_request;


//state machine  
localparam READING = 1'b0, WRITING = 1'b1;  
reg state = READING;  


always @(posedge clock) begin
  // Network pulses init once, even if the first PHY ID poll got no reply.
  if (init_request) init_required <= 1'b1;
  rd_request <= 1'b0;
  wr_request <= 1'b0;
  // find out if we're a 9021 or a 9031
  if (!phychip[1])  begin
    speed <= 2'b00;
    duplex <= 1'b0;
    is_9031 <= 1'b0;
    word_no <= 5'd19;
    addresses[19] <= 3; 
    values[19] <= 16'hxxxx;

    if (ready) begin
      rd_request <= 1'b1;
      id_started <= 1'b1;
      if (id_started && rd_data[9:4] == 6'b100001) begin // 9021
        phychip <= 2'b11;
        is_9031 <= 1'b0;
        values[8] <= 16'h0200; // Allow 1GB but don't advertise half duplex in 1000BASET
        values[7] <= 16'h8104;

        values[5] <= 16'h8105;

        values[3] <= 16'h8106;

        values[1] <= 16'h1300; // Restart autonegotiation
        values[0] <= 16'hxxxx;
        addresses[8] <= 9;
        addresses[7] <= 11;
        addresses[6] <= 12;
        addresses[5] <= 11;
        addresses[4] <= 12;
        addresses[3] <= 11;
        addresses[2] <= 12;
        addresses[1] <= 0;
        addresses[0] <= 31;
        word_no <= 5'd0; // first status read
      end
      else if (id_started && rd_data[9:4] == 6'b100010) begin // 9031
        phychip <= 2'b10;
        is_9031 <= 1'b1;
        values[19] <= 16'd0;    // Added: reserved register = 0
        values[18] <= 16'h0200; // Allow 1GB but don't advertise half duplex in 1000BASET
        values[17] <= 16'h0002;
        values[16] <= 16'h0004;
        values[15] <= 16'h4002;

        values[13] <= 16'h0002;
        values[12] <= 16'h0005;
        values[11] <= 16'h4002;

        values[9] <= 16'h0002;
        values[8] <= 16'h0006;
        values[7] <= 16'h4002;

        values[5] <= 16'h0002;
        values[4] <= 16'h0008;
        values[3] <= 16'h4002;

        values[1] <= 16'h1300; // Restart autonegotiation
        values[0] <= 16'h0000; // BMCR: 0 = normal mode (auto-negotiations have already been launched through
        addresses[18] <= 9;
        addresses[17] <= 5'h0d;
        addresses[16] <= 5'h0e;
        addresses[15] <= 5'h0d;
        addresses[14] <= 5'h0e;
        addresses[13] <= 5'h0d;
        addresses[12] <= 5'h0e;
        addresses[11] <= 5'h0d;
        addresses[10] <= 5'h0e;
        addresses[9] <= 5'h0d;
        addresses[8] <= 5'h0e;
        addresses[7] <= 5'h0d;
        addresses[6] <= 5'h0e;
        addresses[5] <= 5'h0d;
        addresses[4] <= 5'h0e;
        addresses[3] <= 5'h0d;
        addresses[2] <= 5'h0e;
        addresses[1] <= 0;
        addresses[0] <= 31;
        word_no <= 5'd0; // first status read
      end
    end
  end else if (ready) begin
    case (state)
      READING: begin
        if (init_required || init_request) begin
          speed <= 2'b00;
          duplex <= 1'b0;
          configured <= 1'b0;
          wr_request <= 1'b1;
          word_no <= phychip[0] ? 5'd8 : 5'd18;
          state <= WRITING;
          init_required <= 1'b0;
        end else begin
          // Only publish a fresh status read after the complete write script.
          if (configured) begin
            speed <= rd_data[6:5];
            duplex <= rd_data[3];
          end
          word_no <= 5'd0;
          rd_request <= 1'b1;
        end
      end
      WRITING: begin
        word_no <= word_no - 5'd1;
        if (word_no == 5'd1) begin
          state <= READING;
          configured <= 1'b1;
          rd_request <= 1'b1;
        end else wr_request <= 1'b1;
      end
    endcase
  end
end

// Only pad words live in memory. Updating phy_pads.mif requires
// quartus_cdb --update_mif and reassembly, no new placement or routing.
// The 9021 script writes pads at steps 6,4,2. The 9031 uses 14,10,6,2.
// The first command in both scripts is register 9 with data 0200.
// Preload the next address as the previous command completes. Thus
// the M9K result is valid before MDIO starts the next 32-bit preamble.
wire [4:0] next_index = (ready && state == WRITING) ? word_no - 5'd1 : word_no;
wire [2:0] pad_index = {is_9031, is_9031 ? next_index[3:2] : next_index[2:1]};
wire pad_write = (word_no == 2 || word_no == 6) ||
                 (is_9031 ? (word_no == 10 || word_no == 14) : (word_no == 4));
wire [15:0] pad_word;
altsyncram #(
`ifdef ORION_MKIII
  .intended_device_family("Cyclone IV E"),
`else
  .intended_device_family("Cyclone IV GX"),
`endif
  .operation_mode("ROM"), .ram_block_type("M9K"),
  .numwords_a(8), .widthad_a(3), .width_a(16), .width_byteena_a(1),
  .outdata_reg_a("UNREGISTERED"), .init_file("phy_pads.mif"),
  .clock_enable_input_a("BYPASS"), .clock_enable_output_a("BYPASS")
) pad_rom (
  .address_a(pad_index), .clock0(clock), .q_a(pad_word),
  .aclr0(1'b0), .aclr1(1'b0), .address_b(1'b1),
  .addressstall_a(1'b0), .addressstall_b(1'b0),
  .byteena_a(1'b1), .byteena_b(1'b1), .clock1(1'b1),
  .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1),
  .data_a(16'h0000), .data_b(1'b0), .rden_a(1'b1), .rden_b(1'b1),
  .wren_a(1'b0), .wren_b(1'b0), .eccstatus(), .q_b()
);
mdio mdio_inst (
  .clock(clock), 
  .addr(addresses[word_no]), 
  .rd_request(rd_request),
  .wr_request(wr_request),
  .ready(ready),
  .rd_data(rd_data),
  .wr_data(pad_write ? pad_word : values[word_no]),
  .mdio_pin(mdio_pin),
  .mdc_pin(mdc_pin)
  );  
  



  
  
endmodule
