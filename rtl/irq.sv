module interrupt_controller(
  input  logic        clk_i,
  input  logic        rst_i,
  input  logic        exception_i,
  input  logic [15:0] irq_req_i,
  input  logic [15:0] mie_i,
  input  logic        mret_i,
  input  logic        accept_i,

  output logic [15:0] irq_ret_o,
  output logic [31:0] irq_cause_o,
  output logic        irq_o
);

logic exc_h_ff;
logic exc_h_next;
logic irq_h_ff;
logic irq_h_next;
logic irq_ret_i;
logic ready_i;
logic daisy_irq;

always_comb begin
  ready_i    = ~( ( exception_i | exc_h_ff ) | irq_h_ff );
  irq_ret_i  = mret_i & ( ~( exception_i | exc_h_ff ) );
  irq_h_next = ~mret_i & ( accept_i | irq_h_ff );
  exc_h_next = ~mret_i & ( exception_i | exc_h_ff );
end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    exc_h_ff <= '0;
  else
    exc_h_ff <= exc_h_next;
end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    irq_h_ff <= '0;
  else
    irq_h_ff <= irq_h_next;
end

daisy_chain daisy_chain_inst
(
  .clk_i        ( clk_i             ),
  .rst_i        ( rst_i             ),
  .masked_irq_i ( irq_req_i & mie_i ),
  .ready_i      ( ready_i           ),
  .irq_ret_i    ( irq_ret_i         ),
  .irq_ret_o    ( irq_ret_o         ),
  .irq_cause_o  ( irq_cause_o       ),
  .irq_o        ( daisy_irq         )
);

// The IRQ request into the core is a LEVEL that is only gated by the
// registered "interrupt handled" (irq_h_ff) and "exception handled"
// (exc_h_ff) flags. irq_h_ff is asserted solely on the actual commit of
// an IRQ trap (accept_i) -- not on the combinational daisy selection --
// so a second simultaneous IRQ line is not lost during the MRET flush.
assign irq_o = daisy_irq & ~irq_h_ff & ~exc_h_ff;

endmodule