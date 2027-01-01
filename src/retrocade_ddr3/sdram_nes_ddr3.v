// All NES memories in the DDR3 of the Tang Primer 20K module; the carrier SDRAM is not used.
//
// Clocks: pclk 86.4 MHz = 4 x clk (21.6 MHz, the NES master clock), CK 345.6 MHz, all from one PLL, so no clock crossing is
// needed. PHY, training and self test are the ones of the SNES DDR3 build (snescore, release/ddr3-beta); this scheduler is new.
//
// One DDR3 bank for each memory: 0 PRG ROM, 1 CHR, 2 PRG RAM / battery RAM. The byte address is the one of the SDRAM build:
// PRG ROM from 0, CHR from 0x200000 (bit 21), PRG RAM at 0x3C0000 and up (bits 21:18 all 1).
//
// One access at a time: ACT, then READ or WRITE with auto precharge one pclk later, and the next ACT 8 pclk after this one.
// That covers every bank timing and turnaround rule of the PHY without tracking banks. Priority PPU, CPU, loader.
// A refresh (10 pclk) goes in when nothing waits; up to 8 are allowed to pile up and one is forced at 7.
//
// Requests: the core's oe/we are looked at once per clk, 3 pclk after the clk edge (mph == 2). A rising oe or we is a request and the
// address and data belonging to it are taken at the same moment. Read data is put into doutA/doutB as soon as it is there;
// the core takes it at a clk edge later (the late counters below check that at least 3 pclk are left).
// Loader writes use a toggle request with acknowledge, like the SDRAM build.
`timescale 1ps / 1ps
module sdram_nes_ddr3
(
    inout  [15:0] DDR3_DQ,
    inout  [1:0]  DDR3_DQS,
    output [13:0] DDR3_A,
    output [2:0]  DDR3_BA,
    output DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output [1:0] DDR3_DM,

    input             clk27,
    output            pclk,             // 86.4 MHz
    output            mclk,             // 21.6 MHz: the NES clock
    output            pll_lock,
    input             resetn,           // in the mclk domain
    output            busy,             // in the mclk domain: the DDR3 is not ready

    input      [21:0] addrA,            // PPU
    input             weA,
    input       [7:0] dinA,
    input             oeA,
    output reg  [7:0] doutA,

    input      [21:0] addrB,            // CPU
    input             weB,
    input       [7:0] dinB,
    input             oeB,
    output reg  [7:0] doutB,

    input      [21:0] ld_addr,          // ROM loader: byte writes, toggle request
    input       [7:0] ld_din,
    input             ld_req,
    output reg        ld_req_ack,

    output reg [127:0] dbg_rows,
    output            dbg_done
);

// ---------------------------------------------------------------- clocks
wire fclk4;
wire pclk_pll /* synthesis syn_keep = 1 */;
ddr3only_pll pll (.clkin(clk27), .clkout(fclk4), .clkoutd(pclk_pll), .lock(pll_lock));
assign pclk = pclk_pll;

// mclk = pclk / 4. It lags pclk by the clock-to-out of this register and the way to the clock network.
reg [1:0] mph = 2'd0;                   // 3: the next pclk edge raises mclk
reg mclk_r = 1'b0 /* synthesis syn_preserve=1 */;
always @(posedge pclk) begin
    mph <= mph + 2'd1;
    if (mph == 2'd3) mclk_r <= 1'b1; else if (mph == 2'd1) mclk_r <= 1'b0;
end
`ifdef SIM
assign #2000 mclk = mclk_r;
`else
BUFG mclk_buf (.I(mclk_r), .O(mclk));
`endif

reg [15:0] rstcnt = 16'd0;
always @(posedge pclk or negedge pll_lock) begin
    if (!pll_lock) rstcnt <= 16'd0;
    else if (rstcnt != 16'hFFFF) rstcnt <= rstcnt + 16'd1;
end
reg ddr_resetn = 1'b0;
always @(posedge pclk) ddr_resetn <= (rstcnt == 16'hFFFF) & resetn;

// ---------------------------------------------------------------- PHY
localparam [2:0] NOP = 3'b111, ACT = 3'b011, RD = 3'b101, WR = 3'b100, REF = 3'b001, PRE = 3'b010;
reg  [2:0] op, ba;                      // combinational: the command registers are in the PHY
reg [12:0] a;
reg [15:0] din;
reg  [1:0] be;
wire [127:0] dout128;
wire phy_ready;
wire [15:0] wstep;
reg [13:0] rc_val = 14'd0;
reg rc_load = 1'b0, flush = 1'b0, bflush = 1'b0;
reg ctl_resetn = 1'b0;
reg [1:0] stop_ph = 2'd0;
reg wr_early = 1'b1;
assign DDR3_A[13] = 1'b0;

ddr3_phy #(.ROW_WIDTH(13), .COL_WIDTH(10)) u_ddr3 (
    .pclk(pclk), .fclk(fclk4), .resetn(ctl_resetn),
    .op(op), .ba(ba), .a(a), .din(din), .be(be), .dout128(dout128), .flush(flush | bflush), .ready(phy_ready),
    .write_level_done(), .wstep(wstep), .rc_val(rc_val), .rc_load(rc_load), .adj_hold(1'b1), .dll_hold(1'b0),
    .stop_en(1'b1), .stop_ph(stop_ph), .ck_inv(1'b0), .wr_early(wr_early), .phy_up(), .dll_off(8'd0), .dll_step(), .debug(),
    .DDR3_nRESET(DDR3_nRESET), .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A[12:0]),
    .DDR3_BA(DDR3_BA), .DDR3_nCS(), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
    .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);

// ---------------------------------------------------------------- read path
// The training finds the burst slot of the first word for each byte lane and rl, the pclk from the READ command register to
// the edge that captures the word, less 7.
reg [2:0] slot0 = 3'd0, slot1 = 3'd0;
reg [1:0] rl = 2'd0;
wire [15:0] slotw[0:7];
genvar gi;
generate for (gi = 0; gi < 8; gi = gi + 1) begin : g_slot
    assign slotw[gi] = dout128[127 - 16 * gi -: 16];
end endgenerate
wire [7:0] d0 = slotw[slot0][7:0];
wire [7:0] d1 = slotw[slot1][15:8];
reg [9:0] tv = 10'd0;                   // a READ went out n+1 pclk ago
reg [3:0] tg[0:9];                      // and for whom
reg tag_v; reg [3:0] tag;               // with this command
integer i;
always @(posedge pclk) begin
    tv <= {tv[8:0], tag_v};
    tg[0] <= tag;
    for (i = 1; i < 10; i = i + 1) tg[i] <= tg[i-1];
end
wire       rv = tv[4'd6 + rl];
wire [3:0] rg = tg[4'd6 + rl];
// The same for the run mode, in its own shift register: the boot training must not see the scheduler's tags
reg [9:0] tvr = 10'd0;
reg [3:0] tgr[0:9];
wire [3:0] rtag;                        // assigned below (rta0, rcl)
wire       rtag_v;
always @(posedge pclk) begin
    tvr <= {tvr[8:0], rtag_v};
    tgr[0] <= rtag;
    for (i = 1; i < 10; i = i + 1) tgr[i] <= tgr[i-1];
end
wire       rvr = tvr[4'd6 + rl];
wire [3:0] rgr = tgr[4'd6 + rl];

// ---------------------------------------------------------------- boot: calibrate, train, self test, retry
localparam [3:0] B_RST = 4'd0, B_CAL = 4'd1, B_TW = 4'd2, B_TL = 4'd3, B_TS = 4'd4, B_TC = 4'd5, B_TE = 4'd6, B_TF = 4'd7,
                 B_WR = 4'd8, B_RD = 4'd9, B_DR = 4'd10, B_END = 4'd11, B_RUN = 4'd12;
reg [3:0] bs = B_RST;
reg [20:0] bt = 21'd0;
reg init_done = 1'b0;
reg [9:0] attempts = 10'd0;
reg [2:0] bop, bba; reg [12:0] ba13; reg [15:0] bdin; reg [1:0] bbe;    // registered boot command
reg btv = 1'b0;

// Training. Eight words are written once; for each gate position (gp, quarter CK) and read latency they are read with gaps of 0,
// 1, 2 and 6 pclk, with a write in the longest gap, and without clearing the FIFO in between. A position is right for a byte lane if one burst slot returned the
// right word all eight times: then exactly four strobes got through for every burst.
`ifdef SIM
localparam [6:0] GP_FIRST = 7'd8, GP_LAST = 7'd15;
localparam [1:0] RL_FIRST = 2'd1;
`else
localparam [6:0] GP_FIRST = 7'd0, GP_LAST = 7'd47;
localparam [1:0] RL_FIRST = 2'd0;
`endif
reg [6:0] gp = 7'd0;
reg [2:0] tw = 3'd0;
reg [7:0] tok0 = 8'd0, tok1 = 8'd0;
reg [127:0] cap; reg cap_v = 1'b0; reg [2:0] cap_g;
reg tv0 = 1'b0, tv1 = 1'b0;
reg [2:0] ts0 = 3'd0, ts1 = 3'd0, ls0 = 3'd0, ls1 = 3'd0, bs0 = 3'd0, bs1 = 3'd0;
reg [6:0] run0 = 7'd0, run1 = 7'd0, best0 = 7'd0, best1 = 7'd0, end0 = 7'd0, end1 = 7'd0;
reg [6:0] topq = 7'd0, top0 = 7'd0, top1 = 7'd0;
reg [13:0] top_rc = 14'd0; reg [5:0] top_slot = 6'd0; reg [1:0] top_rl = 2'd0;
function [15:0] tpat(input [2:0] n);
    tpat = {~n, 1'b0, n, 1'b1, n ^ 3'd5, n, ~n[1:0]} ^ 16'h2996;
endfunction
function [2:0] first(input [7:0] v);
    first = v[0] ? 3'd0 : v[1] ? 3'd1 : v[2] ? 3'd2 : v[3] ? 3'd3 : v[4] ? 3'd4 : v[5] ? 3'd5 : v[6] ? 3'd6 : 3'd7;
endfunction
wire [6:0] nrun0 = (run0 != 7'd0 && ts0 == ls0) ? run0 + 7'd1 : 7'd1;
wire [6:0] nrun1 = (run1 != 7'd0 && ts1 == ls1) ? run1 + 7'd1 : 7'd1;
wire [6:0] bestm = best0 < best1 ? best0 : best1;
wire [6:0] ctr0 = end0 - best0[6:1], ctr1 = end1 - best1[6:1];
wire [15:0] cap_e = tpat(cap_g);
// The last word of the burst sits one slot before the first, one pclk later. It is there only if all four strobes got through.
reg capl_v = 1'b0; reg [2:0] capl_g; reg [15:0] capl_7;
wire [15:0] cap_l = tpat({~capl_g[2], capl_g[1:0] + 2'd3});

// Self test: 32 words in each bank (every row and column address line on its own, then a scatter), written one by one, then
// written again with all byte enable combinations, then read in back-to-back pairs from different banks.
reg [8:0] bn = 9'd0;                    // {second write pass, word}
reg [2:0] bc = 3'd0;
reg [7:0] rn = 8'd0;                    // word expected next
reg [15:0] berr = 16'd0, bbad = 16'd0;
reg bto = 1'b0;
wire [4:0] bk = bn[7:3];
wire [12:0] brow = bk < 5'd13 ? 13'd1 << bk : bk <= 5'd23 ? 13'd0 : {bk, ~bk, bk[2:0]};
wire  [9:0] bcol = bk < 5'd13 || bk == 5'd23 ? 10'd0 : bk < 5'd23 ? 10'd1 << (bk - 5'd13) : {~bk, bk};
function [15:0] bpat(input [7:0] n, input s);
    bpat = {n, ~n} ^ 16'h5A3C ^ {16{s}} ^ {4{n[3:0]}};
endfunction
function [1:0] bmask(input [7:0] n); bmask = n[1:0] ^ n[4:3]; endfunction
wire [1:0] rmask = bmask(rn);
wire [15:0] rx0 = bpat(rn, 1'b0), rx1 = bpat(rn, 1'b1);
wire [15:0] rx = {rmask[1] ? rx1[15:8] : rx0[15:8], rmask[0] ? rx1[7:0] : rx0[7:0]};
reg [15:0] rxq, rdq; reg rdv = 1'b0;

`ifdef DDR3_STRESS
localparam [7:0] LOOPS = 8'd250;
reg [7:0] s_n = 8'd0; reg [1:0] s_ph = 2'd0; reg s_done = 1'b0;
reg [7:0] s_fail[0:3], s_to[0:3]; reg [7:0] s_min = 8'hFF; reg [15:0] s_bad = 16'd0;
initial for (i = 0; i < 4; i = i + 1) begin s_fail[i] = 0; s_to[i] = 0; end
`endif

integer t;
always @(posedge pclk) begin
    bop <= NOP; btv <= 1'b0; rc_load <= 1'b0; bbe <= 2'b11; bflush <= 1'b0;
    // After the gate has moved: one read that nobody looks at closes a gate that the last position left open. Then clear the FIFOs.
    if (bs == B_TL || bs == B_TF) begin
        bba <= 3'd7; ba13 <= 13'h0AAA;
        if (bt == 21'd24) bop <= ACT;
        if (bt == 21'd28) begin bop <= RD; ba13 <= 13'h1000; end
        if (bt == 21'd40) begin bop <= PRE; ba13 <= 13'h0400; end
        if (bt == 21'd44 || bt == 21'd45) bflush <= 1'b1;
    end
    cap <= dout128; cap_v <= rv; cap_g <= rg[2:0]; capl_v <= cap_v; capl_g <= cap_g; capl_7 <= cap[15:0];
    if (cap_v && bs == B_TS) for (t = 0; t < 8; t = t + 1) begin
        if (cap[127 - 16 * t - 8 -: 8] != cap_e[7:0])  tok0[t] <= 1'b0;
        if (cap[127 - 16 * t -: 8]     != cap_e[15:8]) tok1[t] <= 1'b0;
    end
    if (capl_v && bs == B_TS) begin
        if (capl_7[7:0]  != cap_l[7:0])  tok0[0] <= 1'b0;
        if (capl_7[15:8] != cap_l[15:8]) tok1[0] <= 1'b0;
        for (t = 1; t < 8; t = t + 1) begin
            if (cap[127 - 16 * (t - 1) - 8 -: 8] != cap_l[7:0])  tok0[t] <= 1'b0;
            if (cap[127 - 16 * (t - 1) -: 8]     != cap_l[15:8]) tok1[t] <= 1'b0;
        end
    end
    rdv <= 1'b0;
    if (rv && (bs == B_RD || bs == B_DR)) begin rdq <= {d1, d0}; rxq <= rx; rdv <= 1'b1; rn <= rn + 8'd1; end
    if (rdv && rdq != rxq) begin berr <= (&berr) ? berr : berr + 16'd1; bbad <= bbad | (rdq ^ rxq); end

    if (!ddr_resetn) begin
        bs <= B_RST; bt <= 21'd0; ctl_resetn <= 1'b0; init_done <= 1'b0; attempts <= 10'd0; stop_ph <= 2'd0; wr_early <= 1'b1;
    end else begin
        bt <= bt + 21'd1;
        case (bs)
        B_RST: begin
            ctl_resetn <= 1'b0; berr <= 16'd0; bbad <= 16'd0; bto <= 1'b0; tw <= 3'd0; bn <= 9'd0; bc <= 3'd0; rn <= 8'd0;
            topq <= 7'd0; top0 <= 7'd0; top1 <= 7'd0; rl <= RL_FIRST; gp <= GP_FIRST;
            run0 <= 7'd0; run1 <= 7'd0; best0 <= 7'd0; best1 <= 7'd0;
`ifdef DDR3_STRESS
            stop_ph <= s_ph;
`endif
            if (bt[8]) begin ctl_resetn <= 1'b1; bt <= 21'd0; bs <= B_CAL; end
        end
        B_CAL: begin
            if (bt[4] && phy_ready) begin bs <= B_TW; bt <= 21'd0; end
            else if (bt[20]) begin bto <= 1'b1; bs <= B_END; end        // 12 ms: write leveling is stuck
        end
        B_TW: begin                     // write the eight training words, 8 pclk each
            bba <= 3'd7; ba13 <= bt[0] ? {10'b0000000001, tw} & 13'h03FF : 13'h0AAA; bdin <= tpat(tw);
            if (bt[2:0] == 3'd0) bop <= ACT;
            if (bt[2:0] == 3'd1) begin bop <= WR; ba13 <= {3'b001, 7'd1, tw}; end
            if (bt[2:0] == 3'd7) begin tw <= tw + 3'd1; if (tw == 3'd7) begin bs <= B_TL; bt <= 21'd0; end end
        end
        B_TL: begin                     // move the gate; the PHY holds the DQS blocks and this clears the FIFOs
            tok0 <= 8'hFF; tok1 <= 8'hFF; tw <= 3'd0;
            if (bt == 21'd0) begin rc_val <= {gp, gp}; rc_load <= 1'b1; end
            if (bt == 21'd56) begin bs <= B_TS; bt <= 21'd0; end
        end
        B_TS: begin                     // READs 0, 1, 2, 4, 5, 8, 15 and 16 pclk after the first, and a WRITE at 10
            bba <= 3'd7; ba13 <= 13'h0AAA;
            if (bt[5:0] == 6'd0) bop <= ACT;
            if (bt[5:0] == 6'd4 || bt[5:0] == 6'd5 || bt[5:0] == 6'd6 || bt[5:0] == 6'd8 || bt[5:0] == 6'd9 ||
                bt[5:0] == 6'd12 || bt[5:0] == 6'd19 || bt[5:0] == 6'd20) begin
                bop <= RD; btv <= 1'b1; ba13 <= {3'b100, 7'd1, tw}; tw <= tw + 3'd1;
            end
            // The same word again. A gate that does not close after the read before it lets a strobe of this write through.
            if (bt[5:0] == 6'd14) begin bop <= WR; ba13 <= {3'b000, 7'd1, 3'd0}; bdin <= tpat(3'd0); end
            if (bt[5:0] == 6'd26) begin bop <= PRE; ba13 <= 13'h0400; end
            if (bt[5:0] == 6'd40) begin bs <= B_TC; bt <= 21'd0; end
        end
        B_TC: begin
            case (bt[1:0])
            2'd0: begin tv0 <= |tok0; tv1 <= |tok1; ts0 <= first(tok0); ts1 <= first(tok1); end
            2'd1: begin
                run0 <= tv0 ? nrun0 : 7'd0; run1 <= tv1 ? nrun1 : 7'd0; ls0 <= ts0; ls1 <= ts1;
                if (tv0 && nrun0 > best0) begin best0 <= nrun0; end0 <= gp; bs0 <= ts0; end
                if (tv1 && nrun1 > best1) begin best1 <= nrun1; end1 <= gp; bs1 <= ts1; end
            end
            default: begin
                bt <= 21'd0; gp <= gp + 7'd1; bs <= (gp == GP_LAST) ? B_TE : B_TL;
            end
            endcase
        end
        B_TE: begin                     // one latency done: keep it if it is the best so far
            if (bestm > topq) begin
                topq <= bestm; top0 <= best0; top1 <= best1; top_rc <= {ctr1, ctr0}; top_slot <= {bs1, bs0}; top_rl <= rl;
            end
            run0 <= 7'd0; run1 <= 7'd0; best0 <= 7'd0; best1 <= 7'd0; gp <= GP_FIRST; bt <= 21'd0;
            rl <= rl + 2'd1;
            bs <= (rl == 2'd3) ? B_TF : B_TL;
        end
        B_TF: begin
            {slot1, slot0} <= top_slot; rl <= top_rl; rc_val <= top_rc;
            if (bt == 21'd0) rc_load <= 1'b1;
            if (topq == 7'd0) begin berr <= 16'hFFFF; bs <= B_END; end       // no position is right for both lanes
            else if (bt == 21'd56) begin bs <= B_WR; bt <= 21'd0; end
        end
        B_WR: begin                     // self test writes, 8 pclk each
            bc <= bc + 3'd1; bba <= bn[2:0]; ba13 <= brow;
            bdin <= bpat(bn[7:0], bn[8]); bbe <= bn[8] ? bmask(bn[7:0]) : 2'b11;
            if (bc == 3'd0) bop <= ACT;
            if (bc == 3'd1) begin bop <= WR; ba13 <= {3'b001, bcol}; end
            if (bc == 3'd7) begin bn <= bn + 9'd1; if (&bn) begin bs <= B_RD; bc <= 3'd0; end end
        end
        B_RD: begin                     // ACT n, ACT n+1, READ n, READ n+1
            bc <= {1'b0, bc[1:0] + 2'd1}; bba <= bn[2:0]; ba13 <= bc[1] ? {3'b101, bcol} : brow;
            bop <= bc[1] ? RD : ACT; btv <= bc[1];
            bn[0] <= ~bn[0];
            if (bc[1:0] == 2'd3) begin bn <= bn + 9'd1; if (&bn[7:0]) begin bs <= B_DR; bt <= 21'd0; end end
        end
        B_DR: if (bt[4]) bs <= B_END;
        B_END: begin
            bt <= 21'd0;
`ifdef DDR3_STRESS
            if (!s_done) begin
                if (bto) s_to[s_ph] <= s_to[s_ph] + 8'd1;
                if (bto || berr != 16'd0) s_fail[s_ph] <= s_fail[s_ph] + 8'd1;
                if (!bto && {1'b0, topq} < s_min) s_min <= {1'b0, topq};
                s_bad <= s_bad | bbad;
                s_n <= s_n + 8'd1;
                if (s_n == LOOPS - 8'd1) begin s_n <= 8'd0; s_ph <= s_ph + 2'd1; if (&s_ph) s_done <= 1'b1; end
                bs <= B_RST;
            end
`else
            // The second VRAM byte is in time only with rl 0 or 1: look for a clock phase that gives it before taking a later one.
            if (!bto && berr == 16'd0 && 1'b1) begin init_done <= 1'b1; bs <= B_RUN; end
            else begin
                attempts <= (&attempts) ? attempts : attempts + 10'd1;
                {stop_ph, wr_early} <= {stop_ph, wr_early} - 3'd1;
                bs <= B_RST;
            end
`endif
        end
        default: ;                      // B_RUN
        endcase
    end
end


// ---------------------------------------------------------------- run: scheduler
localparam [1:0] CA = 2'd0, CB = 2'd1, CL = 2'd2;
reg [2:0]  q_pend = 3'd0;               // a request of the PPU, the CPU, the loader is waiting
reg [21:0] q_a0 = 22'd0, q_a1 = 22'd0, q_a2 = 22'd0;
reg  [7:0] q_d0 = 8'd0,  q_d1 = 8'd0,  q_d2 = 8'd0;
reg [1:0]  q_w = 2'd0;                  // PPU, CPU: the request is a write
reg        q_lr = 1'b0;                 // the loader toggle this request belongs to
reg lv_oeA = 1'b0, lv_weA = 1'b0, lv_oeB = 1'b0, lv_weB = 1'b0;
reg ld_done = 1'b0;                     // the loader write is on its way (in the pclk domain)

reg       es = 1'b0;                    // the column command comes next
reg [3:0] cnt = 4'd0;                   // no ACT or REF before this has run out
reg [1:0] cl = 2'd0;
reg       cwe = 1'b0, ca0 = 1'b0;
reg [2:0] cbk = 3'd0;
reg [9:0] ccol = 10'd0;
reg [15:0] cdin = 16'd0;
reg [1:0] cbe = 2'd0;
reg [2:0] rop = NOP;                    // the command of the next pclk
reg [2:0] rba = 3'd0;
reg [12:0] ra = 13'd0;
reg [15:0] rdin = 16'd0;
reg [1:0] rbe = 2'd0;
reg [1:0] rcl = 2'd0;
reg       rta0 = 1'b0;
reg [3:0] owed = 4'd0;
reg [9:0] rtim = 10'd0;
reg [3:0] rfc = 4'd0;                   // a refresh is running

assign rtag_v = rop == RD;
assign rtag = {rta0, 1'b0, rcl};
wire [21:0] pa = q_pend[0] ? q_a0 : q_pend[1] ? q_a1 : q_a2;
wire [7:0]  pd = q_pend[0] ? q_d0 : q_pend[1] ? q_d1 : q_d2;
wire [1:0]  pcl = q_pend[0] ? CA : q_pend[1] ? CB : CL;
wire        pwe = q_pend[0] ? q_w[0] : q_pend[1] ? q_w[1] : 1'b1;
wire [2:0]  pbk = (pa[21:18] == 4'b1111) ? 3'd2 : pa[21] ? 3'd1 : 3'd0;
wire        ref_force = owed >= 4'd7;
wire        ref_go = owed != 4'd0 && (q_pend == 3'd0 || ref_force);
wire        tick = rtim == 10'd670;

always @* begin
    if (!init_done) begin
        op = bop; ba = bba; a = ba13; din = bdin; be = bbe; tag_v = btv; tag = {1'b0, ba13[2:0]};
    end else begin
        op = rop; ba = rba; a = ra; din = rdin; be = rbe; tag_v = 1'b0; tag = 4'd0;
    end
end

always @(posedge pclk) begin
    // requests, 3 pclk after the clk edge: anything that rises since the last look
    if (mph == 2'd2) begin
        lv_oeA <= oeA; lv_weA <= weA; lv_oeB <= oeB; lv_weB <= weB;
    end
    rop <= NOP;
    if (cnt != 4'd0) cnt <= cnt - 4'd1;
    // Nothing is on its way while a refresh runs: put the read FIFO pointers back to 0, as the SNES build does
    if (rfc != 4'd0) rfc <= rfc - 4'd1;
    flush <= init_done && (rfc == 4'd4 || rfc == 4'd3);
    if (!init_done) begin
        rfc <= 4'd0; q_pend <= 3'd0; es <= 1'b0; cnt <= 4'd0; owed <= 4'd0; rtim <= 10'd0; ld_done <= ld_req;
    end else begin
        rtim <= tick ? 10'd0 : rtim + 10'd1;
        if (tick && !(rop == REF) && owed != 4'd15) owed <= owed + 4'd1;
        else if (!tick && rop == REF) owed <= owed - 4'd1;
        if (es) begin
            es <= 1'b0;
            rop <= cwe ? WR : RD; rba <= cbk; ra <= {!cwe, 2'b01, ccol}; rdin <= cdin; rbe <= cbe; rcl <= cl; rta0 <= ca0;
            if (cl == CL) ld_done <= q_lr;
        end else if (cnt == 4'd0) begin
            if (ref_go) begin
                rop <= REF; cnt <= 4'd9; rfc <= 4'd10;
            end else if (q_pend != 3'd0) begin
                rop <= ACT; rba <= pbk; ra <= {2'b00, pa[21:11]};
                es <= 1'b1; cnt <= 4'd7;
                cl <= pcl; cwe <= pwe; ca0 <= pa[0]; cbk <= pbk; ccol <= pa[10:1];
                cdin <= {pd, pd}; cbe <= {pa[0], ~pa[0]};
                q_pend[pcl] <= 1'b0;
            end
        end
        if (mph == 2'd2) begin
            if ((oeA & ~lv_oeA) | (weA & ~lv_weA)) begin q_pend[0] <= 1'b1; q_a0 <= addrA; q_d0 <= dinA; q_w[0] <= weA; end
            if ((oeB & ~lv_oeB) | (weB & ~lv_weB)) begin q_pend[1] <= 1'b1; q_a1 <= addrB; q_d1 <= dinB; q_w[1] <= weB; end
            if (ld_req != ld_done && !q_pend[2] && !(es && cl == CL)) begin q_pend[2] <= 1'b1; q_a2 <= ld_addr; q_d2 <= ld_din; q_lr <= ld_req; end
        end
    end
    // read data
    if (init_done && rvr) begin
        if (rgr[1:0] == CA) doutA <= rgr[3] ? d1 : d0;
        if (rgr[1:0] == CB) doutB <= rgr[3] ? d1 : d0;
    end
    if (mph == 2'd1) ld_req_ack <= ld_done;
end

// ---------------------------------------------------------------- statistics
// pclk from the look at a request to the data in doutA / doutB; the core takes it at a clk edge, 3 pclk later at the earliest.
reg [5:0] age_a = 6'd0, age_b = 6'd0, max_a = 6'd0, max_b = 6'd0;
reg [7:0] late_a = 8'd0, late_b = 8'd0;
reg [15:0] nreq_a = 16'd0, nreq_b = 16'd0;
reg [2:0] qp_q = 3'd0;
always @(posedge pclk) begin
    qp_q <= q_pend;
    age_a <= (q_pend[0] && !qp_q[0]) ? 6'd1 : (&age_a) ? age_a : age_a + 6'd1;
    age_b <= (q_pend[1] && !qp_q[1]) ? 6'd1 : (&age_b) ? age_b : age_b + 6'd1;
    if (!init_done) begin max_a <= 6'd0; max_b <= 6'd0; late_a <= 8'd0; late_b <= 8'd0; nreq_a <= 16'd0; nreq_b <= 16'd0; end
    else begin
        if (q_pend[0] && !qp_q[0] && !(&nreq_a)) nreq_a <= nreq_a + 16'd1;
        if (q_pend[1] && !qp_q[1] && !(&nreq_b)) nreq_b <= nreq_b + 16'd1;
        if (rvr && rgr[1:0] == CA) begin if (age_a > max_a) max_a <= age_a; if (age_a > 6'd26 && !(&late_a)) late_a <= late_a + 8'd1; end
        if (rvr && rgr[1:0] == CB) begin if (age_b > max_b) max_b <= age_b; if (age_b > 6'd42 && !(&late_b)) late_b <= late_b + 8'd1; end
    end
end
assign dbg_done = init_done;
// 8 rows of 16 bits. 0: init done, write early, stop phase, attempts, errors in the self test; 1: bits that were wrong;
// 2: training result; 3: write leveling; 4: PPU late, longest PPU wait; 5: CPU late, longest CPU wait; 6, 7: PPU and CPU requests.
reg [7:0] stk = 8'd0;
always @(posedge pclk) begin
    if (phy_ready) stk[0] <= 1'b1;
    if (bto) stk[1] <= 1'b1;
    if (bs == B_TW) stk[2] <= 1'b1;
    if (bs == B_TS) stk[3] <= 1'b1;
    if (bs == B_TE) stk[4] <= 1'b1;
    if (bs == B_TF) stk[5] <= 1'b1;
    if (bs == B_WR) stk[6] <= 1'b1;
    if (bs == B_RD || bs == B_DR) stk[7] <= 1'b1;
end
always @(posedge pclk) dbg_rows <= {
    init_done, wr_early, stop_ph, attempts[3:0], berr[7:0],
    bbad,
    top_rl, top_slot, 1'b0, topq,
    wstep,
    late_a, 2'd0, max_a,
    late_b, 2'd0, max_b,
    bs, phy_ready, bto, ctl_resetn, ddr_resetn, 8'd0, 8'd0, stk };

// busy, in the mclk domain
reg [1:0] rdy_s = 2'd0;
always @(posedge mclk) rdy_s <= {rdy_s[0], init_done};
assign busy = ~rdy_s[1];
endmodule
