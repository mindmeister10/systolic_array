`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name     : tb_systolic_array_top
// Description     : Self-checking testbench untuk systolic_array_top + mem_model.
//
//   Setiap test:
//     1. isi A, W di memori (backdoor), isi area C (+ padding stride) dengan sentinel
//     2. program register lewat reg bus, tulis CTRL.start, poll STATUS
//     3. bandingkan C dengan golden model (matmul + round/sat)
//     4. pastikan padding (kolom >= N dan baris setelah M) tidak tertimpa
//     5. cek jumlah transaksi memori: read = K*N + M*K, write = M*N
//
//   Alamat byte: elemen [r][c] = base + r*ld*EB + c*EB. Di tabel test, ld ditulis
//   dalam elemen agar mudah dibaca; register LD_* diprogram dalam byte (ld*EB).
//
//   Menjalankan satu konfigurasi saja (plusarg):
//     +M=<1..64> +K=<1..16> +N=<1..16>   [+SHIFT=<0..31>] [+VMIN=<n> +VMAX=<n>] [+PRINT]
//     yang tidak diberikan: M/K/N = 16, SHIFT = 0, data acak -128..127
//     +PRINT menampilkan matriks A, W, dan C (hasil DUT) di log
//
//   Urutan test default:
//     1. Test waveform: 2x2, 4x4, 3x5 (data berurutan kecil, matriks dicetak) -> untuk
//        screenshot waveform. Signal tb `test_name` (radix ASCII) dan `test_id` menandai
//        test yang sedang berjalan.
//     2. Test besar (directed, invalid, random) -> ringkasan PASS/FAIL di terminal.
//   +SMALL : hanya jalankan test waveform (simulasi singkat, waveform lebih kecil)
//
//   Mode file (dipakai tb/q88_test.py), digabung dengan +M= +K= +N= +SHIFT=:
//     +AFILE=<a.hex> +WFILE=<w.hex> : input A (M*K) dan W (K*N), row-major, 1 elemen hex 16-bit per baris
//     +CFILE=<c.hex>                : hasil C (M*N) dari memori ditulis dengan format yang sama
//
//   Default memori = BRAM (gnt = req, read latency 1).
//   Mode stress (Questa): -gGNT_PCT=70 -gMIN_LAT=1 -gMAX_LAT=12
//   (MAX_LAT > FIFO_DEPTH agar FIFO addr_local ikut penuh)
//////////////////////////////////////////////////////////////////////////////////

module tb_systolic_array_top;
    import systolic_array_pkg::*;

    parameter int unsigned GNT_PCT = 100;  // default: memori BRAM
    parameter int unsigned MIN_LAT = 1;
    parameter int unsigned MAX_LAT = 1;
    parameter int unsigned N_RAND  = 40;

    localparam time         CLK_PER  = 10ns;
    localparam int unsigned BYTES    = 1 << 17;
    localparam logic [15:0] SENTINEL = 16'hDEAD;
    localparam int unsigned BASE_A   = 'h02000;
    localparam int unsigned BASE_W   = 'h06002;    // sengaja tidak rata 4 byte (cukup rata 2)
    localparam int unsigned BASE_C   = 'h0A000;

    // ------------------------------------------------------------------
    // DUT + memory
    // ------------------------------------------------------------------
    logic               clk = 1'b0;
    logic               rst_n;

    logic               reg_req, reg_we, reg_ack;
    logic [REG_AW-1:0]  reg_addr;
    logic [31:0]        reg_wdata, reg_rdata;

    logic               mem_req, mem_we, mem_gnt, mem_rvalid;
    logic [AW-1:0]      mem_addr;
    data_t              mem_wdata, mem_rdata;
    logic               busy;

    always #(CLK_PER/2) clk = ~clk;

    systolic_array_top dut (
        .clk_i        (clk),
        .rst_ni       (rst_n),
        .reg_req_i    (reg_req),
        .reg_we_i     (reg_we),
        .reg_addr_i   (reg_addr),
        .reg_wdata_i  (reg_wdata),
        .reg_ack_o    (reg_ack),
        .reg_rdata_o  (reg_rdata),
        .mem_req_o    (mem_req),
        .mem_we_o     (mem_we),
        .mem_addr_o   (mem_addr),
        .mem_wdata_o  (mem_wdata),
        .mem_gnt_i    (mem_gnt),
        .mem_rvalid_i (mem_rvalid),
        .mem_rdata_i  (mem_rdata),
        .busy_o       (busy)
    );

    mem_model #(
        .AW      (AW),
        .DW      (DW),
        .BYTES   (BYTES),
        .GNT_PCT (GNT_PCT),
        .MIN_LAT (MIN_LAT),
        .MAX_LAT (MAX_LAT)
    ) u_mem (
        .clk_i    (clk),
        .rst_ni   (rst_n),
        .req_i    (mem_req),
        .we_i     (mem_we),
        .addr_i   (mem_addr),
        .wdata_i  (mem_wdata),
        .gnt_o    (mem_gnt),
        .rvalid_o (mem_rvalid),
        .rdata_o  (mem_rdata)
    );

    // ------------------------------------------------------------------
    // Reg bus
    // ------------------------------------------------------------------
    task automatic reg_write(input logic [REG_AW-1:0] addr, input logic [31:0] data);
        @(posedge clk); #1;
        reg_req = 1'b1; reg_we = 1'b1; reg_addr = addr; reg_wdata = data;
        @(posedge clk); #1;
        reg_req = 1'b0; reg_we = 1'b0;
    endtask

    task automatic reg_read(input logic [REG_AW-1:0] addr, output logic [31:0] data);
        @(posedge clk); #1;
        reg_req = 1'b1; reg_we = 1'b0; reg_addr = addr;
        @(posedge clk); #1;
        reg_req = 1'b0;
        data = reg_rdata;           // ack + data valid satu cycle setelah request
    endtask

    // Alamat byte elemen [r][c] (ld dalam elemen)
    function automatic int unsigned ea(input int unsigned base, input int r, input int c, input int ld);
        return base + (r*ld + c) * EB;
    endfunction

    // Bilangan acak signed di [lo, hi]
    function automatic longint rand_val(input int lo, input int hi);
        longint span, r;
        span = longint'(hi) - longint'(lo) + 1;
        r    = longint'($urandom) % span;
        return r + lo;
    endfunction

    // ------------------------------------------------------------------
    // Golden model
    // ------------------------------------------------------------------
    function automatic logic [15:0] golden_round_sat(input longint acc, input int shift);
        longint y;
        y = acc;
        if (shift > 0) y = y + (longint'(1) <<< (shift - 1));
        y = y >>> shift;
        if (y >  32767) y =  32767;
        if (y < -32768) y = -32768;
        return y[15:0];
    endfunction

    // ------------------------------------------------------------------
    // Scoreboard
    // ------------------------------------------------------------------
    int unsigned n_tests  = 0;
    int unsigned n_failed = 0;
    bit          print_mat = 0;     // +PRINT

    // Penanda test di waveform (tampilkan test_name dengan radix ASCII)
    logic [8*24-1:0] test_name = '0;
    int              test_id   = 0;

    // Mode file
    bit          use_file = 0;
    logic [15:0] a_file [MAX_M*MAX_SIZE];
    logic [15:0] w_file [MAX_SIZE*MAX_SIZE];

    // string -> packed ASCII, rata kanan (xsim tidak mengizinkan assign string ke packed)
    function automatic logic [8*24-1:0] str2bits(input string s);
        logic [8*24-1:0] b;
        b = '0;
        for (int i = 0; i < s.len() && i < 24; i++) b = {b[8*23-1:0], s.getc(i)};
        return b;
    endfunction

    task automatic run_case(input string name,
                            input int M, input int K, input int N,
                            input int shift,
                            input int lda, input int ldw, input int ldc,
                            input int vmin = -128, input int vmax = 127,
                            input bit seq = 0);   // seq = 1: data berurutan 1,2,3,... (mudah dibaca di waveform)
        // Catatan: array ukuran tetap + loop for biasa (bukan array dinamis / foreach
        // multi-dimensi / initializer di deklarasi) agar hasilnya sama di Questa dan xsim.
        longint      A [MAX_M+1][MAX_SIZE+1];
        longint      W [MAX_SIZE+1][MAX_SIZE+1];
        logic [31:0] st, cycles;
        int          errors;
        int          timeout;
        int unsigned rd0, wr0;

        errors = 0;
        test_id++;
        test_name = str2bits(name);
        if (seq) $display("[%0t] mulai %s", $time, name);
        rd0    = u_mem.n_rd;
        wr0    = u_mem.n_wr;
        n_tests++;

        // 1) Data ke memori (backdoor)
        for (int m = 0; m < M; m++) begin
            for (int k = 0; k < K; k++) begin
                if (use_file)  A[m][k] = longint'($signed(a_file[m*K + k]));
                else           A[m][k] = seq ? m*K + k + 1 : rand_val(vmin, vmax);
                u_mem.write_elem(ea(BASE_A, m, k, lda), A[m][k][15:0]);
            end
        end
        for (int k = 0; k < K; k++) begin
            for (int n = 0; n < N; n++) begin
                if (use_file)  W[k][n] = longint'($signed(w_file[k*N + n]));
                else           W[k][n] = seq ? k*N + n + 1 : rand_val(vmin, vmax);
                u_mem.write_elem(ea(BASE_W, k, n, ldw), W[k][n][15:0]);
            end
        end
        for (int m = 0; m <= M; m++)                 // +1 baris penjaga
            for (int c = 0; c < ldc; c++)
                u_mem.write_elem(ea(BASE_C, m, c, ldc), SENTINEL);

        // 2) Program dan jalankan
        reg_write(REG_CFG_M,  M);
        reg_write(REG_CFG_K,  K);
        reg_write(REG_CFG_N,  N);
        reg_write(REG_SHIFT,  shift);
        reg_write(REG_ADDR_A, BASE_A);
        reg_write(REG_ADDR_W, BASE_W);
        reg_write(REG_ADDR_C, BASE_C);
        reg_write(REG_LD_A,   lda * EB);
        reg_write(REG_LD_W,   ldw * EB);
        reg_write(REG_LD_C,   ldc * EB);
        reg_write(REG_CTRL,   32'h1);

        timeout = 0;
        do begin
            reg_read(REG_STATUS, st);
            timeout++;
        end while (!st[1] && !st[2] && timeout < 20000);
        reg_read(REG_CYCLES, cycles);

        if (timeout >= 20000) begin
            $error("[%s] timeout, STATUS=%h", name, st);
            errors++;
        end
        if (st[2]) begin
            $error("[%s] STATUS.err = 1", name);
            errors++;
        end

        // 3) Cek hasil
        for (int m = 0; m < M; m++) begin
            for (int n = 0; n < N; n++) begin
                longint acc;
                logic [15:0] exp, got;
                acc = 0;
                for (int k = 0; k < K; k++) acc = acc + A[m][k] * W[k][n];
                exp = golden_round_sat(acc, shift);
                got = u_mem.read_elem(ea(BASE_C, m, n, ldc));
                if (got !== exp) begin
                    errors++;
                    if (errors <= 10)
                        $error("[%s] C[%0d][%0d] = %0d (0x%h), expected %0d (0x%h)",
                               name, m, n, $signed(got), got, $signed(exp), exp);
                end
            end
            // 4) Padding tidak boleh tertimpa
            for (int c = N; c < ldc; c++) begin
                if (u_mem.read_elem(ea(BASE_C, m, c, ldc)) !== SENTINEL) begin
                    errors++;
                    if (errors <= 10) $error("[%s] padding C[%0d][%0d] tertimpa", name, m, c);
                end
            end
        end
        for (int c = 0; c < ldc; c++) begin
            if (u_mem.read_elem(ea(BASE_C, M, c, ldc)) !== SENTINEL) begin
                errors++;
                if (errors <= 10) $error("[%s] baris setelah M tertimpa (kolom %0d)", name, c);
            end
        end

        if (print_mat || seq) begin
            string line;
            $display("A (%0dx%0d):", M, K);
            for (int m = 0; m < M; m++) begin
                line = "";
                for (int k = 0; k < K; k++) line = {line, $sformatf("%7d", A[m][k])};
                $display("%s", line);
            end
            $display("W (%0dx%0d):", K, N);
            for (int k = 0; k < K; k++) begin
                line = "";
                for (int n = 0; n < N; n++) line = {line, $sformatf("%7d", W[k][n])};
                $display("%s", line);
            end
            $display("C (%0dx%0d), hasil DUT dari memori:", M, N);
            for (int m = 0; m < M; m++) begin
                line = "";
                for (int n = 0; n < N; n++)
                    line = {line, $sformatf("%7d", $signed(u_mem.read_elem(ea(BASE_C, m, n, ldc))))};
                $display("%s", line);
            end
        end

        // 5) Jumlah transaksi memori
        if (u_mem.n_rd - rd0 != K*N + M*K) begin
            errors++;
            $error("[%s] jumlah read %0d, expected %0d", name, u_mem.n_rd - rd0, K*N + M*K);
        end
        if (u_mem.n_wr - wr0 != M*N) begin
            errors++;
            $error("[%s] jumlah write %0d, expected %0d", name, u_mem.n_wr - wr0, M*N);
        end

        if (errors) n_failed++;
        if (seq) $display("[%0t] selesai %s", $time, name);
        $display("%-26s M=%2d K=%2d N=%2d shift=%2d ld=(%2d,%2d,%2d) cycles=%5d : %s",
                 name, M, K, N, shift, lda, ldw, ldc, cycles, errors ? "FAIL" : "PASS");
    endtask

    // Konfigurasi tidak valid -> STATUS.err, tidak ada akses memori
    task automatic run_invalid(input string name, input int M, input int K, input int N,
                               input int addr_c = BASE_C, input int ld_a = 16 * EB);
        logic [31:0] st;
        int unsigned rd0, wr0;
        rd0 = u_mem.n_rd;
        wr0 = u_mem.n_wr;
        n_tests++;
        test_id++;
        test_name = str2bits(name);
        reg_write(REG_CFG_M,  M);
        reg_write(REG_CFG_K,  K);
        reg_write(REG_CFG_N,  N);
        reg_write(REG_ADDR_C, addr_c);
        reg_write(REG_LD_A,   ld_a);
        reg_write(REG_CTRL,   32'h1);
        repeat (5) @(posedge clk);
        reg_read(REG_STATUS, st);
        if (st[2] !== 1'b1 || st[1] !== 1'b0 || st[0] !== 1'b0
            || u_mem.n_rd != rd0 || u_mem.n_wr != wr0) begin
            n_failed++;
            $error("[%s] STATUS=%h, read=%0d write=%0d", name, st, u_mem.n_rd - rd0, u_mem.n_wr - wr0);
            $display("%-26s M=%2d K=%2d N=%2d : FAIL", name, M, K, N);
        end else begin
            $display("%-26s M=%2d K=%2d N=%2d : PASS (err terdeteksi)", name, M, K, N);
        end
    endtask

    // ------------------------------------------------------------------
    // Test sequence
    // ------------------------------------------------------------------
    initial begin
        reg_req = 0; reg_we = 0; reg_addr = '0; reg_wdata = '0;
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        #1 rst_n = 1'b1;

        $display("==== tb_systolic_array_top : GNT_PCT=%0d LAT=%0d..%0d ====", GNT_PCT, MIN_LAT, MAX_LAT);

        print_mat = $test$plusargs("PRINT");

        // Mode satu konfigurasi: +M= +K= +N= (lihat header)
        if ($test$plusargs("M=") || $test$plusargs("K=") || $test$plusargs("N=")) begin
            int M, K, N, sh, vmin, vmax;
            string afile, wfile, cfile;
            M = MAX_SIZE; K = MAX_SIZE; N = MAX_SIZE; sh = 0; vmin = -128; vmax = 127;
            void'($value$plusargs("M=%d", M));
            void'($value$plusargs("K=%d", K));
            void'($value$plusargs("N=%d", N));
            void'($value$plusargs("SHIFT=%d", sh));
            void'($value$plusargs("VMIN=%d", vmin));
            void'($value$plusargs("VMAX=%d", vmax));
            if ($value$plusargs("AFILE=%s", afile) && $value$plusargs("WFILE=%s", wfile)) begin
                $readmemh(afile, a_file, 0, M*K - 1);
                $readmemh(wfile, w_file, 0, K*N - 1);
                use_file = 1;
            end
            if (M < 1 || M > MAX_M || K < 1 || K > MAX_SIZE || N < 1 || N > MAX_SIZE)
                run_invalid($sformatf("custom (tidak valid)"), M, K, N);
            else
                run_case("custom", M, K, N, sh, K, N, N, vmin, vmax);
            if ($value$plusargs("CFILE=%s", cfile)) begin
                int fd;
                fd = $fopen(cfile, "w");
                if (fd == 0) $fatal(1, "tidak bisa membuka %s", cfile);
                for (int m = 0; m < M; m++)
                    for (int n = 0; n < N; n++)
                        $fdisplay(fd, "%h", u_mem.read_elem(ea(BASE_C, m, n, N)));
                $fclose(fd);
            end
            $display("==== %0d tests, %0d failed -> %s ====",
                     n_tests, n_failed, (n_failed == 0) ? "PASS" : "FAIL");
            $finish;
        end

        // ---- 1. Test waveform (kecil, data berurutan, matriks dicetak) ----
        $display("---- Test waveform ----");
        //        name                         M   K   N  sh  lda ldw ldc  vmin vmax seq
        run_case("wave 2x2",                   2,  2,  2,  0,   2,  2,  2,    0,   0,  1);
        run_case("wave 4x4",                   4,  4,  4,  0,   4,  4,  4,    0,   0,  1);
        run_case("wave 3x5",                   3,  3,  5,  0,   3,  5,  5,    0,   0,  1);

        if ($test$plusargs("SMALL")) begin
            $display("==== %0d tests, %0d failed -> %s ====",
                     n_tests, n_failed, (n_failed == 0) ? "PASS" : "FAIL");
            $finish;
        end

        // ---- 2. Test besar (hasil di terminal) ----
        $display("---- Test directed ----");
        //        name                         M   K   N  sh  lda ldw ldc
        run_case("full 16x16x16",             16, 16, 16,  0,  16, 16, 16);
        run_case("square 4x4x4",               4,  4,  4,  0,   4,  4,  4);
        run_case("1x1x1",                      1,  1,  1,  0,   1,  1,  1);
        run_case("non-square K<N",             5,  3,  7,  0,   3,  7,  7);
        run_case("non-square K>N",            20, 16,  2,  0,  16,  2,  2);
        run_case("tall M=64",                 64,  7, 16,  0,   7, 16, 16);
        run_case("stride/padding",            10,  5,  9,  0,  12, 11, 13);
        run_case("rounding shift=4",          12,  9, 11,  4,   9, 11, 11);
        run_case("shift=15, full range",      16, 16, 16, 15,  16, 16, 16, -32768, 32767);
        run_case("saturation",                 8, 16,  8,  0,  16,  8,  8, -32768, 32767);
        run_case("after big run: small",       3,  2,  5,  0,   2,  5,  5);

        $display("---- Test konfigurasi tidak valid ----");
        run_invalid("invalid K=0",            4,  0,  4);
        run_invalid("invalid N=17",           4,  4, 17);
        run_invalid("invalid M=65",          65,  4,  4);
        run_invalid("base C tidak rata",      4,  4,  4, BASE_C + 1);
        run_invalid("stride A tidak rata",    4,  4,  4, BASE_C, 9);

        $display("---- Test random (%0d) ----", N_RAND);
        for (int t = 0; t < N_RAND; t++) begin
            int M, K, N;
            M = $urandom_range(MAX_M, 1);
            K = $urandom_range(MAX_SIZE, 1);
            N = $urandom_range(MAX_SIZE, 1);
            run_case($sformatf("random #%0d", t), M, K, N, $urandom_range(12, 0),
                     K + $urandom_range(3, 0), N + $urandom_range(3, 0), N + $urandom_range(3, 0),
                     -2048, 2047);
        end

        $display("==== %0d tests, %0d failed -> %s ====",
                 n_tests, n_failed, (n_failed == 0) ? "PASS" : "FAIL");
        $finish;
    end

    initial begin
        #(CLK_PER * 5_000_000);
        $fatal(1, "Global timeout");
    end

endmodule
