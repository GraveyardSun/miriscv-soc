module daisy_chain
(
  input  logic        clk_i,
  input  logic        rst_i,
  input  logic [15:0] masked_irq_i,
  input  logic        ready_i,
  input  logic        irq_ret_i,
  output logic [15:0] irq_ret_o,
  output logic [31:0] irq_cause_o,
  output logic        irq_o
);

  logic [15:0] cause_ff;
  logic [15:0] cause_next;
  logic [16:0] ready;

  assign ready[0] = ready_i;

  assign cause_next = masked_irq_i & ready[15:0];

  genvar i;
  generate
    for(i = 0; i < 16; i++) begin
      assign ready[i+1] = ready[i] & ~cause_next[i];
    end
  endgenerate

  assign irq_o = |cause_next;

  assign irq_cause_o = { 12'h800, cause_next, 4'h0 };

  always_ff @ ( posedge clk_i or posedge rst_i ) begin
    if ( rst_i )
      cause_ff <= '0;
    else if ( irq_o )
      cause_ff <= cause_next;
    else
      cause_ff <= cause_ff;
  end

  always_comb begin
    if ( irq_ret_i )
      irq_ret_o = cause_ff;
    else
      irq_ret_o = '0;
  end

endmodule