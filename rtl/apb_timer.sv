`timescale 1ns/1ps

// apb_timer.sv — APB slave hosting N independent timers.
//
// Reference (PULP test-soc): work/miriscv/testsoc/apb_timer/apb_timer.sv
// Copyright 2017 ETH Zurich and University of Bologna (interface, register map
// and address decoding scheme), licensed under the Solderpad Hardware License
// v0.51 (http://solderpad.org/licenses/SHL-0.51). This is an independent clean
// implementation for the 004-apb-timer task.
//
// Each timer occupies a per-instance word space selected by PADDR[3:2] region,
// i.e. timers are address-packed with the low bits as used by timer.sv
// (registers 0x00/0x04/0x08 per timer). The top decodes the timer instance
// from PADDR[$clog2(TIMER_CNT)+2 -: $clog2(TIMER_CNT)] one-hot and muxes the
// response.

module apb_timer
#(
    parameter APB_ADDR_WIDTH = 12,  // APB slaves are 4KB by default
    parameter TIMER_CNT      = 2,   // how many timers to instantiate
    parameter PREADY_WAIT    = 0    // optional wait-states (simulation only)
)
(
    input  logic                      HCLK,
    input  logic                      HRESETn,
    input  logic [APB_ADDR_WIDTH-1:0] PADDR,
    input  logic               [31:0] PWDATA,
    input  logic                      PWRITE,
    input  logic                      PSEL,
    input  logic                      PENABLE,
    output logic               [31:0] PRDATA,
    output logic                      PREADY,
    output logic                      PSLVERR,

    output logic [(TIMER_CNT*2) - 1:0] irq_o // overflow and cmp interrupts
);

    // Per-timer register region selector: low register bits PADDR[3:2],
    // timer instance from the following bits.
    localparam int SLAVE_LO = 4;
    localparam int SLAVE_W  = (TIMER_CNT > 1) ? $clog2(TIMER_CNT) : 1;

    logic [TIMER_CNT-1:0] sel_onehot;
    logic [SLAVE_W-1:0]   slave_sel;
    logic [TIMER_CNT-1:0][31:0] prdata;
    logic [TIMER_CNT-1:0] pready, pslverr;

    assign slave_sel = PADDR[SLAVE_LO +: SLAVE_W];

    always_comb begin
        sel_onehot = '0;
        if (PSEL)
            sel_onehot[slave_sel] = 1'b1;
    end

    // Output mux: forward the selected timer's response; otherwise return an
    // idle (ready, no-error, zero) response for an unselected address.
    always_comb begin
        PRDATA = '0;
        PREADY = '1;
        PSLVERR = '0;
        for (int i = 0; i < TIMER_CNT; i++) begin
            if (sel_onehot[i]) begin
                PRDATA = prdata[i];
                PREADY = pready[i];
                PSLVERR = pslverr[i];
            end
        end
    end

    genvar k;
    generate
        for (k = 0; k < TIMER_CNT; k++) begin : TIMER_GEN
            timer #(
                .APB_ADDR_WIDTH (APB_ADDR_WIDTH),
                .PREADY_WAIT    (PREADY_WAIT)
            ) timer_i (
                .HCLK    (HCLK),
                .HRESETn (HRESETn),
                .PADDR   (PADDR),
                .PWDATA  (PWDATA),
                .PWRITE  (PWRITE),
                .PSEL    (sel_onehot[k]),
                .PENABLE (PENABLE),
                .PRDATA  (prdata[k]),
                .PREADY  (pready[k]),
                .PSLVERR (pslverr[k]),
                .irq_o   (irq_o[2*k+1 -: 2])
            );
        end
    endgenerate

endmodule