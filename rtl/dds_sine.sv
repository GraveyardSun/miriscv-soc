// DDS sine source: 32-bit phase accumulator + 256x16 sine LUT + octave shift.
// One of two sample sources selectable by source_sel in audio_ctrl (0 = DDS).
// f_sample = 49.15865 MHz / 1024 = 48 006.1 Hz. C4 increment as in
// tone_generator.sv. Octave semantics identical: 0..7 -> >>3,>>2,>>1,*1,<<1,<<2,<<3,<<4.
module dds_sine (
  input  wire         clk      ,
  input  wire         rst_n    ,
  input  wire  [2:0]  octave_sel,
  output wire  [15:0] sample   ,
  output wire         valid    ,
  input  wire         ready
);

  localparam [31:0] INCREMENT_C4 = 32'h01652AB0;   // 261.63 Hz

  logic [31:0] increment;
  logic [31:0] base_increment;
  logic [31:0] acc;

  always_comb begin
    base_increment = INCREMENT_C4;
  end

  always_comb begin
    increment = base_increment;
    case ( octave_sel )
      3'd0:       increment = base_increment >> 3;
      3'd1:       increment = base_increment >> 2;
      3'd2:       increment = base_increment >> 1;
      3'd3:       increment = base_increment     ;
      3'd4:       increment = base_increment << 1;
      3'd5:       increment = base_increment << 2;
      3'd6:       increment = base_increment << 3;
      3'd7:       increment = base_increment << 4;
      default:    increment = base_increment     ;
    endcase
  end

  assign valid = 1'b1;

  always_ff @( posedge clk or negedge rst_n ) begin
    if ( !rst_n )
      acc <= 32'd0;
    else if ( valid && ready )
      acc <= acc + increment;
  end

  logic [15:0] sine_word;

  sine_rom sine_rom_inst (
    .clk  ( clk              ),
    .rst_n( rst_n            ),
    .addr ( acc [31:24]      ),
    .word ( sine_word        )
  );

  assign sample = sine_word;

endmodule