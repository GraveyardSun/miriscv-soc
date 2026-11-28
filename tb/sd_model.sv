// sd_model : behavioral SD-card model (SDHC v2) for sd_reader simulation (FR-5).
//
// Drives:
//   - sdcmd : per-command response bits, LSB-first capture matching sdcmd_ctrl's
//             {resp_st, resp_cmd, resp_arg} shift register.
//                 s0 -> resp_st, s1..s6 -> cmd[5:0], s7..s38 -> arg[31:0]
//             with arg[i]=s(38-i), cmd[k]=s(6-k).
//   - sddat0: single-block (CMD17) read of 512 bytes generated from a PRNG
//             seeded by the sector number (identical to TB reference function).
//
// Host 52-bit command frames are parsed: the first LOW bit (after idle) is
// request[47]; trailing bits recover CMD and ARG.
`timescale 1ns/1ps

module sd_model (
    input  wire         rst_n,     // active-low (holds driver in reset)
    input  wire         sdclk,
    inout               sdcmd,
    output wire         sddat0
);

    // ------------------------------------------------------------------
    // Sector pattern PRNG. MUST be byte-identical to the TB reference.
    // ------------------------------------------------------------------
    function automatic [7:0] sd_pattern;
        input [31:0] sector;
        input [ 8:0] idx;
        integer i;
        reg [31:0] x;
        begin
            x = sector ^ 32'hDEADBEEF;
            for (i = 0; i < (idx + 17); i = i + 1) begin
                x = x ^ (x << 13);
                x = x ^ (x >> 17);
                x = x ^ (x << 5);
            end
            sd_pattern = x[7:0] ^ idx[7:0];
        end
    endfunction

    // ------------------------------------------------------------------
    // tri-state drivers
    // ------------------------------------------------------------------
    reg cmd_en  = 1'b0;
    reg cmd_bit = 1'b1;
    assign sdcmd = cmd_en ? cmd_bit : 1'bz;

    reg dat_en  = 1'b0;
    reg dat_bit = 1'b1;
    assign sddat0 = dat_en ? dat_bit : 1'bz;

    // ------------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------------
    localparam [2:0] P_IDLE     = 3'd0,
                     P_FRAME    = 3'd1,
                     P_WAITRESP = 3'd2,
                     P_RESP     = 3'd3,
                     P_DATADLY  = 3'd4,
                     P_DATA     = 3'd5,
                     P_DATTail  = 3'd6;

    reg [2:0] st = P_IDLE;

    reg [7:0]  fc      = 8'd0;     // frame bit counter (sampled tail bits)
    reg [6:0]  prcmd   = 7'd0;     // parsed cmd
    reg [31:0] prarg   = 32'd0;    // parsed arg (captured from frame)
    reg        head_ok = 1'b0;     // first-low seen

    reg [6:0]  rcmd    = 7'd0;     // resolved response cmd
    reg [31:0] rarg    = 32'd0;    // resolved response arg
    reg [7:0]  rcnt    = 8'd0;
    reg [7:0]  dly     = 8'd0;

    reg [2:0]  acmd41_cnt = 3'd0;
    reg [31:0] host_rsector = 32'd0;

    reg [8:0]  byte_idx = 9'd0;
    reg [2:0]  bit_sel  = 3'd0;
    reg [7:0]  qdl      = 8'd0;
    reg [7:0]  ta       = 8'd0;

    // serialize response bit for driven falling-edge index d (0..39).
    // Bit d==0 is the WIRE start bit: the sdcmd_ctrl cnt3 loop consumes the
    // first LOW sample as its timeout-breaker and NOT as data, so the 39
    // captured bits are driven at indices d=1..39 (s_i = driven d=i+1).
    //   s0 = resp_st, s1..s6 = cmd[5:0], s7..s38 = arg[31:0]
    function automatic logic resp_ser;
        input integer d;
        integer p;   // captured sample index = d-1
        begin
            p = d - 1;
            if (d == 0)
                resp_ser = 1'b0;              // line start (breaker, low)
            else if (p == 0)
                resp_ser = 1'b0;              // resp_st
            else if (p <= 6)
                resp_ser = rcmd[6-p];         // cmd[k]=s(6-k)
            else
                resp_ser = rarg[38-p];        // arg[i]=s(38-i)
        end
    endfunction

    always @(negedge sdclk or negedge rst_n) begin
        if (!rst_n) begin
            st          <= P_IDLE;
            fc          <= 8'd0;
            prcmd       <= 7'd0;
            prarg       <= 32'd0;
            head_ok     <= 1'b0;
            cmd_en      <= 1'b0;
            cmd_bit     <= 1'b1;
            dat_en      <= 1'b0;
            dat_bit     <= 1'b1;
            rcmd        <= 7'd0;
            rarg        <= 32'd0;
            rcnt        <= 8'd0;
            dly         <= 8'd0;
            acmd41_cnt  <= 3'd0;
            host_rsector<= 32'd0;
            byte_idx    <= 9'd0;
            bit_sel     <= 3'd0;
            qdl         <= 8'd0;
            ta          <= 8'd0;
        end else begin
            case (st)
                // --------------------------------------------------
                P_IDLE : begin
                    cmd_en <= 1'b0;
                    if (sdcmd == 1'b0) begin      // first-low = request[47]
                        head_ok <= 1'b1;
                        fc      <= 8'd0;
                        prcmd   <= 7'd0;
                        prarg   <= 32'd0;
                        st      <= P_FRAME;
                    end
                end

                // --------------------------------------------------
                P_FRAME : begin
                    // sample current bit (request[47-fc-? ] -> t(fc+1))
                    // t1=request[46]. cmd[i]=t(7-i), arg[j]=t(39-j)
                    if (fc <= 6)
                        prcmd[6-fc] <= sdcmd;         // t(fc+1)->cmd[6-fc]
                    else if (fc <= 38)
                        prarg[38-fc] <= sdcmd;        // t(fc+1)->arg[38-fc]
                    if (fc == 46) begin
                        // frame complete
                        rcmd    <= {1'b0, prcmd[5:0]};
                        // resolve response arg / behavior
                        case (prcmd[5:0])
                            6'd8  : rarg <= 32'h0000_01AA;      // R7
                            6'd3  : rarg <= 32'h1234_0000;      // R6 (RCA=0x1234)
                            6'd16 : rarg <= 32'h0000_0200;
                            6'd41 : begin                       // ACMD41 occ
                                if (acmd41_cnt == 0) begin
                                    acmd41_cnt <= acmd41_cnt + 1'b1;
                                    rarg <= 32'h0000_0000;      // busy: bit31=0
                                end else begin
                                    rarg <= 32'hC000_0000;      // ready(31)+CCS(30)=HC
                                end
                            end
                            6'd17 : begin                       // CMD17 sector read
                                host_rsector <= prarg;
                                rarg <= 32'd0;
                            end
                            default : rarg <= 32'd0;            // R1
                        endcase
                        rcnt <= 8'd0;
                        dly  <= 8'd4;
                        st   <= P_WAITRESP;
                    end else begin
                        fc <= fc + 8'd1;
                    end
                end

                // --------------------------------------------------
                P_WAITRESP : begin
                    if (dly == 8'd0) begin
                        cmd_en <= 1'b1;
                        cmd_bit <= resp_ser(8'd0);   // start bit (low)
                        rcnt    <= 8'd0;
                        st      <= P_RESP;
                    end else begin
                        dly <= dly - 8'd1;
                    end
                end

                // --------------------------------------------------
                P_RESP : begin
                    if (rcnt < 8'd39) begin
                        cmd_bit <= resp_ser(rcnt + 1);
                        rcnt    <= rcnt + 8'd1;
                    end else begin
                        cmd_en <= 1'b0;
                        cmd_bit <= 1'b1;
                        if (rcmd == 8'd17) begin
                            qdl <= 8'd16;       // wait for READING2
                            st  <= P_DATADLY;
                        end else begin
                            st <= P_IDLE;
                        end
                    end
                end

                // --------------------------------------------------
                P_DATADLY : begin
                    if (qdl == 8'd0) begin
                        dat_en   <= 1'b1;
                        dat_bit  <= 1'b0;      // start bit
                        byte_idx <= 9'd0;
                        bit_sel  <= 3'd7;
                        st       <= P_DATA;
                    end else begin
                        qdl <= qdl - 8'd1;
                    end
                end

                // --------------------------------------------------
                P_DATA : begin
                    // emit bit for this falling edge, then advance.
                    dat_bit <= sd_pattern(host_rsector, byte_idx) >> bit_sel & 1'b1;
                    if (bit_sel == 3'd0) begin
                        bit_sel <= 3'd7;
                        if (byte_idx == 9'd511) begin
                            ta <= 8'd0;
                            st <= P_DATTail;
                        end else begin
                            byte_idx <= byte_idx + 9'd1;
                        end
                    end else begin
                        bit_sel <= bit_sel - 3'd1;
                    end
                end

                // --------------------------------------------------
                P_DATTail : begin
                    dat_bit <= 1'b1;           // CRC/end, held high
                    if (ta >= 8'd70) begin
                        dat_en <= 1'b0;
                        dat_bit <= 1'b1;
                        st <= P_IDLE;
                    end else begin
                        ta <= ta + 8'd1;
                    end
                end

                default : st <= P_IDLE;
            endcase
        end
    end

endmodule