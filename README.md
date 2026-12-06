# TUGAS VLSI - DSP | Ahmad Ramadhan | 13222110

Akselerator perkalian matriks berbasis systolic array 16×16 (weight-stationary) yang bisa dikonfigurasi.

```
C[M×N] = round_sat( A[M×K] · W[K×N] >>> SHIFT )      K, N ∈ 1..16,  M ∈ 1..64,  data 16-bit signed
```

## Struktur

| File | Blok |
|---|---|
| `systolic_array_top.sv` | top level |
| `reg_file.sv` | register konfigurasi + status |
| `controller.sv` | FSM: LOAD → LOAD_W → STREAM → DRAIN → STORE |
| `agu.sv` | address generation unit (read W/A, write C) |
| `fifo.sv` | FIFO `addr_local` (tujuan lokal tiap read yang outstanding) |
| `buffer_in.sv` | Buffer A (bank = k, idx = m) dan Buffer W (bank = n, idx = k) |
| `buffer_out.sv` | Buffer C (bank = n, idx = m) |
| `systolic_array.sv` | input skew → `systolic_core` → `output_stage` |
| `systolic_core.sv`, `pe.sv` | grid PE |
| `output_stage.sv` | round/sat + deskew (semua kolom keluar bersamaan) |
| `delay.sv` | delay line (skew / deskew) |
| `tb/mem_model.sv` | mock memory byte-addressed. Default seperti BRAM (gnt = req, read latency 1); mode stress: gnt dan latency acak |

## Format memori

Byte address, little-endian. Bus data 16-bit: satu transaksi = satu elemen, alamat harus kelipatan 2.
Elemen `X[r][c]` ada di `ADDR_X + r*LD_X + c*2`. Base/stride yang tidak rata → start ditolak (`STATUS.err`).

## Register map (byte address, 32-bit)

| Addr | Nama | Keterangan |
|---|---|---|
| 0x00 | CTRL | [0] start (W1) |
| 0x04 | STATUS | [0] busy, [1] done, [2] err (konfigurasi tidak valid) |
| 0x08 / 0x0C / 0x10 | CFG_M / CFG_K / CFG_N | dimensi |
| 0x14 | SHIFT | shift kanan output (dengan rounding), 0..31 |
| 0x18 / 0x1C / 0x20 | ADDR_A / ADDR_W / ADDR_C | base address (byte, kelipatan 2) |
| 0x24 / 0x28 / 0x2C | LD_A / LD_W / LD_C | stride baris (byte, kelipatan 2), untuk tiling |
| 0x30 | CYCLES | jumlah cycle run terakhir |

## Simulasi

Questa:
```
tb/run_tb_top.sh                                        # memori BRAM (gnt = req, latency 1)
tb/run_tb_top.sh -gMIN_LAT=2 -gMAX_LAT=2                # BRAM dengan output register
tb/run_tb_top.sh -gGNT_PCT=70 -gMIN_LAT=1 -gMAX_LAT=12  # stress: gnt & latency acak
tb/run_tb_delay.sh                                      # unit test delay, DELAY 0..15
```

Vivado xsim (batch):
```
tb/run_tb_top_xsim.sh                                   # memori BRAM
tb/run_tb_top_xsim.sh GNT_PCT=70 MIN_LAT=1 MAX_LAT=12   # stress
```

Urutan test: pertama test waveform 2x2, 4x4, 3x5 (data berurutan 1, 2, 3, …, matriks A/W/C dicetak),
lalu test besar (directed, invalid, random) yang cukup dilihat ringkasannya di terminal.
`+SMALL` hanya menjalankan test waveform. Di waveform, tambahkan signal tb `test_name` (radix ASCII)
dan `test_id` untuk melihat test yang sedang berjalan.
```
tb/run_tb_top_xsim.sh +SMALL                            # hanya 2x2, 4x4, 3x5
```

Satu konfigurasi M, K, N tertentu (plusarg, bisa digabung dengan parameter memori):
```
tb/run_tb_top.sh      +M=5 +K=3 +N=7                  # Questa
tb/run_tb_top_xsim.sh +M=5 +K=3 +N=7 +SHIFT=4 +PRINT  # xsim, +PRINT menampilkan matriks A, W, C
```
Opsi: `+M=` `+K=` `+N=` (default 16), `+SHIFT=` (default 0), `+VMIN=` `+VMAX=` (rentang data acak), `+PRINT`.

Uji akurasi fixed point Q8.8 (Python + numpy, DUT disimulasikan lewat mode file testbench):
```
python3 tb/q88_test.py                 # xsim; --sim questa, --hist (histogram error), --seed N
```
Input A, W dikuantisasi ke Q8.8, dijalankan dengan SHIFT = 8, lalu C dibandingkan dengan
model bit-exact (harus 0 mismatch), dengan A_q·W_q exact (error pembulatan, maks 0.5 LSB),
dan dengan A·W float asli (error total). Error dinyatakan dalam LSB = 2^-8.

Vivado GUI:
1. Design Sources: semua `*.sv` di root (tipe file SystemVerilog).
2. Simulation Sources: `tb/mem_model.sv`, `tb/tb_systolic_array_top.sv`; set `tb_systolic_array_top` sebagai top.
3. Settings → Simulation → `xsim.simulate.runtime` = `all` (default hanya 1000 ns), lalu Run Simulation.
   Parameter memori bisa diubah lewat `xsim.elaborate.xelab.more_options`, misalnya `--generic_top GNT_PCT=70`.
   Plusarg lewat `xsim.simulate.xsim.more_options`, misalnya `-testplusarg M=5 -testplusarg K=3 -testplusarg N=7`.
