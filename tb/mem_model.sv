`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name     : mem_model
// Description     : Mock memory (behavioral, hanya untuk simulasi).
//
//   - Byte-addressed (BYTES byte), satu transaksi = satu elemen DW bit, little-endian
//   - Alamat harus rata ke DW/8 byte (alamat tidak rata -> $error)
//   - Request diterima pada clock edge saat req_i & gnt_o
//   - Read: r_valid/r_data muncul LAT cycle setelah edge request diterima
//           (LAT = 1: data tersedia di cycle tepat setelah request diterima),
//           selalu in-order (urutan sama dengan request)
//
//   Mode default = BRAM (GNT_PCT = 100, MIN_LAT = MAX_LAT = 1):
//     gnt_o = req_i (kombinasional, selalu siap), read latency tetap 1 cycle.
//     Untuk BRAM dengan output register (DOB_REG = 1): MIN_LAT = MAX_LAT = 2.
//
//   Mode stress (GNT_PCT < 100 dan/atau MAX_LAT > MIN_LAT):
//     gnt_o = req_i & ready, ready diacak per cycle (peluang GNT_PCT %) untuk
//     memodelkan memori yang sibuk; latency read acak MIN_LAT..MAX_LAT.
//   - Write: langsung ditulis saat diterima, tanpa respons
//   - Backdoor: write_elem() / read_elem(), atau array mem[] (byte) langsung
//   - Statistik: n_rd, n_wr
//////////////////////////////////////////////////////////////////////////////////

module mem_model #(
    parameter int unsigned AW      = 32,
    parameter int unsigned DW      = 16,
    parameter int unsigned BYTES   = 1 << 17,
    parameter int unsigned GNT_PCT = 100,
    parameter int unsigned MIN_LAT = 1,
    parameter int unsigned MAX_LAT = 1
)(
    input  logic            clk_i,
    input  logic            rst_ni,

    input  logic            req_i,
    input  logic            we_i,
    input  logic [AW-1:0]   addr_i,
    input  logic [DW-1:0]   wdata_i,
    output logic            gnt_o,          // kombinasional dari req_i

    output logic            rvalid_o,
    output logic [DW-1:0]   rdata_o
);

    localparam int unsigned EB = DW / 8;

    logic [7:0] mem [BYTES];
    logic       ready_q;

    // BRAM: selalu siap. Stress: siap secara acak.
    assign gnt_o = (GNT_PCT >= 100) ? req_i : (req_i && ready_q);

    // Backdoor akses elemen (little-endian)
    function automatic void write_elem(input longint unsigned addr, input logic [DW-1:0] data);
        for (int b = 0; b < EB; b++) mem[addr + b] = data[8*b +: 8];
    endfunction

    function automatic logic [DW-1:0] read_elem(input longint unsigned addr);
        logic [DW-1:0] data;
        for (int b = 0; b < EB; b++) data[8*b +: 8] = mem[addr + b];
        return data;
    endfunction

    typedef struct {
        longint unsigned due;
        logic [DW-1:0]   data;
    } resp_t;

    resp_t           resp_q[$];
    longint unsigned cycle    = 0;
    longint unsigned last_due = 0;
    int unsigned     n_rd     = 0;
    int unsigned     n_wr     = 0;

    initial begin
        if (MIN_LAT < 1 || MAX_LAT < MIN_LAT) $fatal(1, "mem_model: latency tidak valid");
    end

    always @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            ready_q  <= 1'b0;
            rvalid_o <= 1'b0;
            rdata_o  <= 'x;
            resp_q.delete();
        end else begin
            cycle++;

            // ---- Terima request (nilai sebelum edge) ----
            if (req_i && gnt_o) begin
                if (addr_i + EB > BYTES) begin
                    $error("[%0t] mem_model: alamat di luar range 0x%0h", $time, addr_i);
                end else if (addr_i % EB != 0) begin
                    $error("[%0t] mem_model: alamat tidak rata 0x%0h", $time, addr_i);
                end else if (we_i) begin
                    write_elem(addr_i, wdata_i);
                    n_wr++;
                end else begin
                    automatic resp_t r;
                    automatic longint unsigned lat = $urandom_range(MAX_LAT, MIN_LAT);
                    // due = edge tempat r_valid di-set (LAT = 1 -> edge yang sama
                    // dengan penerimaan request, terlihat di cycle berikutnya)
                    r.due    = (cycle + lat - 1 > last_due) ? cycle + lat - 1 : last_due + 1;
                    r.data   = read_elem(addr_i);
                    last_due = r.due;
                    resp_q.push_back(r);
                    n_rd++;
                end
            end

            // ---- Respons baca in-order ----
            if (resp_q.size() > 0 && resp_q[0].due <= cycle) begin
                rvalid_o <= 1'b1;
                rdata_o  <= resp_q[0].data;
                void'(resp_q.pop_front());
            end else begin
                rvalid_o <= 1'b0;
                rdata_o  <= 'x;
            end

            // ---- ready untuk cycle berikutnya ----
            ready_q <= ($urandom_range(99, 0) < GNT_PCT);
        end
    end

endmodule
