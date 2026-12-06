#!/usr/bin/env python3
"""
Uji akurasi fixed point Q8.8 pada systolic_array_top (DUT disimulasikan, bukan model saja).

Format:
    input  A, W : Q8.8  (16-bit signed, 1 LSB = 2^-8 = 0.00390625)
    produk      : Q16.16, akumulasi 36-bit (Q20.16)
    output C    : SHIFT = 8 -> round (half-up) + saturate -> Q8.8

Untuk setiap kasus:
    1. bangkitkan A, W float (distribusi tertentu), kuantisasi ke Q8.8
    2. jalankan simulasi DUT (xsim / Questa) lewat mode file testbench
    3. bandingkan C dari DUT terhadap:
         a. model bit-exact Python            -> harus 0 mismatch
         b. A_q @ W_q exact (float64)          -> error pembulatan output saja (<= 0.5 LSB)
         c. A @ W float asli (sebelum kuantisasi) -> error total (kuantisasi input + output)
       error dinyatakan dalam LSB Q8.8 (2^-8). Elemen yang tersaturasi dihitung terpisah.

Grafik (butuh matplotlib) disimpan di tb/q88_out/ (format default jpeg):
    q88_hist.jpeg      histogram error pembulatan output dan error total
    q88_per_case.jpeg  rms dan max error total per kasus
    q88_scatter.jpeg   C DUT vs A@W float (kasus normal dan kasus saturasi)
    q88_heatmap.jpeg   peta error total per elemen C (satu kasus 64x16x16)

usage:
    python3 tb/q88_test.py                 # semua kasus, simulator xsim, + grafik
    python3 tb/q88_test.py --sim questa
    python3 tb/q88_test.py --seed 7 --hist
    python3 tb/q88_test.py --no-plot       # tanpa grafik
    python3 tb/q88_test.py --plot-dir hasil --fmt png
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile

import numpy as np

FRAC = 8                     # Q8.8
LSB = 2.0 ** -FRAC
QMIN, QMAX = -32768, 32767

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RTL = ["systolic_array_pkg.sv", "delay.sv", "delay_var.sv", "pe.sv", "systolic_core.sv", "output_stage.sv",
       "systolic_array.sv", "fifo.sv", "buffer_in.sv", "buffer_out.sv", "agu.sv",
       "controller.sv", "reg_file.sv", "systolic_array_top.sv"]
TB = ["tb/mem_model.sv", "tb/tb_systolic_array_top.sv"]

#        nama                       M   K   N  distribusi   parameter
CASES = [
    ("uniform +-1, 4x4x4",          4,  4,  4, "uniform",   1.0),
    ("uniform +-1, 64x16x16",      64, 16, 16, "uniform",   1.0),
    ("normal s=1, 64x16x16",       64, 16, 16, "normal",    1.0),
    ("normal s=0.25, 64x16x16",    64, 16, 16, "normal",    0.25),
    ("uniform +-4, 64x16x16",      64, 16, 16, "uniform",   4.0),
    ("uniform +-1, K=1",           64,  1, 16, "uniform",   1.0),
    ("uniform +-1, K=4",           64,  4, 16, "uniform",   1.0),
    ("uniform +-1, 3x5 (K=3)",      3,  3,  5, "uniform",   1.0),
    ("saturasi: uniform +-16",     32, 16, 16, "uniform",  16.0),
]


# ----------------------------------------------------------------------------
# Fixed point
# ----------------------------------------------------------------------------
def to_q88(x):
    """float -> Q8.8 (round to nearest, saturate), hasil int64."""
    return np.clip(np.round(x * (1 << FRAC)), QMIN, QMAX).astype(np.int64)


def model_bit_exact(aq, wq, shift=FRAC):
    """Sama persis dengan output_stage: (acc + 2^(sh-1)) >>> sh, lalu saturate."""
    acc = aq @ wq                                   # int64, cukup untuk 36-bit
    if shift > 0:
        acc = (acc + (1 << (shift - 1))) >> shift   # >> pada int64 = aritmetik (floor)
    return np.clip(acc, QMIN, QMAX)


def gen(dist, p, shape, rng):
    if dist == "uniform":
        return rng.uniform(-p, p, shape)
    if dist == "normal":
        return rng.normal(0.0, p, shape)
    raise ValueError(dist)


def write_hex(path, mat):
    with open(path, "w") as f:
        for v in mat.reshape(-1):
            f.write(f"{int(v) & 0xFFFF:04x}\n")


def read_hex(path, shape):
    vals = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line:
                v = int(line, 16)
                vals.append(v - 0x10000 if v & 0x8000 else v)
    return np.array(vals, dtype=np.int64).reshape(shape)


# ----------------------------------------------------------------------------
# Simulator (compile sekali, jalankan per kasus)
# ----------------------------------------------------------------------------
class Sim:
    def __init__(self, kind, work):
        self.kind, self.work = kind, work
        rtl = [os.path.join(ROOT, f) for f in RTL + TB]
        if kind == "xsim":
            self._run(["xvlog", "-sv"] + rtl)
            self._run(["xelab", "-debug", "off", "tb_systolic_array_top", "-s", "sim"])
        else:
            self._run(["vlib", "work"])
            self._run(["vlog", "-quiet", "-sv", "-svinputport=compat"] + rtl)

    def _run(self, cmd):
        r = subprocess.run(cmd, cwd=self.work, capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"perintah gagal: {' '.join(cmd[:3])} ...\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
        return r.stdout

    def run(self, plusargs):
        if self.kind == "xsim":
            cmd = ["xsim", "sim", "-R"]
            for p in plusargs:
                cmd += ["-testplusarg", p]
        else:
            cmd = ["vsim", "-c", "-quiet"] + ["+" + p for p in plusargs] + \
                  ["tb_systolic_array_top", "-do", "run -all; quit -f"]
        out = self._run(cmd)
        if "-> PASS" not in out:
            sys.exit("simulasi gagal:\n" + out[-3000:])
        return out


# ----------------------------------------------------------------------------
# Statistik
# ----------------------------------------------------------------------------
def stats(err_lsb):
    if err_lsb.size == 0:
        return (float("nan"),) * 3
    return (np.max(np.abs(err_lsb)), np.mean(err_lsb), np.sqrt(np.mean(err_lsb ** 2)))


def histogram(err_lsb, title):
    print(f"  histogram {title} (LSB):")
    lo, hi = np.floor(err_lsb.min() * 2) / 2, np.ceil(err_lsb.max() * 2) / 2
    step = max(0.5, np.ceil((hi - lo) / 16 * 2) / 2)    # maks ~16 bin, lebar kelipatan 0.5 LSB
    edges = np.arange(lo, hi + step, step)
    if len(edges) < 2:
        edges = np.array([lo, lo + step])
    cnt, edges = np.histogram(err_lsb, bins=edges)
    for c, lo, hi in zip(cnt, edges[:-1], edges[1:]):
        bar = "#" * int(round(50 * c / max(cnt.max(), 1)))
        print(f"    [{lo:+5.1f}, {hi:+5.1f}) {c:6d} {bar}")


# ----------------------------------------------------------------------------
# Grafik
# ----------------------------------------------------------------------------
# Warna (palet tervalidasi CVD): satu seri = biru; divergen biru <-> abu <-> merah
C_BLUE, C_ORANGE, C_RED = "#257de0", "#f47230", "#ec4647"
C_MID, C_TEXT, C_TEXT2, C_GRID = "#efefef", "#191919", "#666666", "#e3e3e3"
HEATMAP_CASE = "normal s=1, 64x16x16"


def _style(plt):
    plt.rcParams.update({
        "figure.dpi": 150, "savefig.dpi": 150, "font.size": 9,
        "axes.edgecolor": C_GRID, "axes.labelcolor": C_TEXT2, "axes.titlesize": 10,
        "axes.titleweight": "bold", "axes.titlecolor": C_TEXT,
        "axes.spines.top": False, "axes.spines.right": False,
        "axes.grid": True, "grid.color": C_GRID, "grid.linewidth": 0.6,
        "xtick.color": C_TEXT2, "ytick.color": C_TEXT2, "axes.axisbelow": True,
    })


def make_plots(results, e_out, e_tot, out_dir, fmt, seed):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        from matplotlib.colors import LinearSegmentedColormap
    except ImportError:
        print("\nmatplotlib tidak terpasang, grafik dilewati "
              "(sudo apt install python3-matplotlib  atau  pip install matplotlib)")
        return
    _style(plt)
    os.makedirs(out_dir, exist_ok=True)
    saved = []
    sub = f"Q8.8 (1 LSB = 2^-8), SHIFT = 8, seed = {seed}"

    def save(fig, name):
        path = os.path.join(out_dir, f"{name}.{fmt}")
        fig.savefig(path, bbox_inches="tight", facecolor="white")
        plt.close(fig)
        saved.append(path)

    # 1. Histogram error
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(10, 3.6))
    ax1.hist(e_out, bins=np.linspace(-0.5, 0.5, 21), color=C_BLUE,
             edgecolor="white", linewidth=1)
    ax1.set_title("Error pembulatan output (DUT vs A_q·W_q exact)", loc="left")
    ax1.set_xlabel("error (LSB)")
    ax1.set_ylabel("jumlah elemen")
    ax1.set_ylim(0, ax1.get_ylim()[1] * 1.3)          # ruang untuk teks statistik
    ax1.text(0.02, 0.97, f"max |e| = {np.max(np.abs(e_out)):.3f} LSB\n"
             f"rms = {np.sqrt(np.mean(e_out ** 2)):.3f} LSB (teori 0.289)",
             transform=ax1.transAxes, va="top", color=C_TEXT, fontsize=8)
    lim = np.ceil(np.percentile(np.abs(e_tot), 99.5))
    ax2.hist(np.clip(e_tot, -lim, lim), bins=np.linspace(-lim, lim, 41), color=C_BLUE,
             edgecolor="white", linewidth=1)
    ax2.set_title("Error total (DUT vs A·W float asli)", loc="left")
    ax2.set_xlabel(f"error (LSB), dipotong di ±{lim:.0f}")
    ax2.set_ylim(0, ax2.get_ylim()[1] * 1.3)
    ax2.text(0.02, 0.97, f"max |e| = {np.max(np.abs(e_tot)):.2f} LSB\n"
             f"rms = {np.sqrt(np.mean(e_tot ** 2)):.2f} LSB",
             transform=ax2.transAxes, va="top", color=C_TEXT, fontsize=8)
    fig.suptitle(f"Distribusi error, semua kasus ({e_out.size} elemen tidak tersaturasi) - {sub}",
                 x=0.01, ha="left", fontsize=9, color=C_TEXT2)
    fig.tight_layout()
    save(fig, "q88_hist")

    # 2. Error per kasus (dua panel, satu ukuran per panel)
    names = [r["name"] for r in results][::-1]
    rms = [r["t_rms"] for r in results][::-1]
    mx = [r["t_max"] for r in results][::-1]
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(10, 0.42 * len(names) + 1.2), sharey=True)
    for ax, vals, title in ((ax1, rms, "RMS error total"), (ax2, mx, "Max |error| total")):
        ax.barh(names, vals, height=0.6, color=C_BLUE)
        ax.set_title(title + " (LSB)", loc="left")
        ax.grid(axis="y", visible=False)
        for y, v in enumerate(vals):
            ax.text(v, y, f" {v:.2f}", va="center", color=C_TEXT, fontsize=8)
        ax.set_xlim(0, max(vals) * 1.18)
    ax1.axvline(1 / np.sqrt(12), color=C_TEXT2, linewidth=1, linestyle="--")
    ax1.text(1 / np.sqrt(12), -0.75, " garis putus: pembulatan output saja (rms 0.289)",
             color=C_TEXT2, fontsize=7, va="center")
    ax1.set_ylim(-1.1, len(names) - 0.4)
    fig.suptitle(f"Error total per kasus (elemen tersaturasi tidak dihitung) - {sub}",
                 x=0.01, ha="left", fontsize=9, color=C_TEXT2)
    fig.tight_layout()
    save(fig, "q88_per_case")

    # 3. Scatter DUT vs float
    picks = [r for r in results if r["name"] == HEATMAP_CASE] + \
            [r for r in results if r["n_sat"] > 0][:1]
    if picks:
        fig, axes = plt.subplots(1, len(picks), figsize=(5 * len(picks), 4.4), squeeze=False)
        for ax, r in zip(axes[0], picks):
            x, y = r["ref_f"].ravel(), r["c_dut"].ravel() * LSB
            lo, hi = min(x.min(), y.min()), max(x.max(), y.max())
            ax.plot([lo, hi], [lo, hi], color=C_TEXT2, linewidth=1, linestyle="--", zorder=1)
            ax.scatter(x, y, s=10, color=C_BLUE, edgecolors="white", linewidths=0.4, zorder=2)
            if r["n_sat"]:
                for v in (QMAX * LSB, QMIN * LSB):
                    ax.axhline(v, color=C_RED, linewidth=1, linestyle=":")
                ax.text(lo, QMAX * LSB, " batas Q8.8 (+127.996 / -128)", color=C_TEXT2,
                        fontsize=7, va="bottom")
            ax.set_title(f"{r['name']}  ({r['n_sat']} tersaturasi)", loc="left")
            ax.set_xlabel("A·W float asli")
            ax.set_ylabel("C dari DUT (Q8.8 -> real)")
        fig.suptitle(f"Hasil DUT vs referensi float (garis putus = ideal y = x) - {sub}",
                     x=0.01, ha="left", fontsize=9, color=C_TEXT2)
        fig.tight_layout()
        save(fig, "q88_scatter")

    # 4. Heatmap error per elemen
    hm = [r for r in results if r["name"] == HEATMAP_CASE]
    if hm:
        r = hm[0]
        err = r["c_dut"] - r["ref_f"] / LSB
        v = np.max(np.abs(err))
        cmap = LinearSegmentedColormap.from_list("div", [C_BLUE, C_MID, C_RED])
        fig, ax = plt.subplots(figsize=(4.6, 9))
        im = ax.imshow(err, cmap=cmap, vmin=-v, vmax=v, aspect="auto", interpolation="nearest")
        ax.grid(False)
        ax.set_title(f"Error total per elemen C\n{r['name']}", loc="left")
        ax.set_xlabel("kolom n")
        ax.set_ylabel("baris m")
        cb = fig.colorbar(im, ax=ax, fraction=0.06, pad=0.03)
        cb.set_label("error (LSB): biru = DUT lebih kecil, merah = lebih besar", color=C_TEXT2)
        cb.outline.set_visible(False)
        fig.tight_layout()
        save(fig, "q88_heatmap")

    print("\nGrafik:")
    for pth in saved:
        print(f"  {pth}")


def main():
    ap = argparse.ArgumentParser(description="Uji akurasi Q8.8 systolic array")
    ap.add_argument("--sim", choices=["xsim", "questa"], default="xsim")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--hist", action="store_true", help="tampilkan histogram error per kasus")
    ap.add_argument("--keep", action="store_true", help="simpan folder kerja (file hex)")
    ap.add_argument("--no-plot", action="store_true", help="tanpa grafik")
    ap.add_argument("--plot-dir", default=os.path.join(ROOT, "tb", "q88_out"),
                    help="folder output grafik (default tb/q88_out)")
    ap.add_argument("--fmt", default="jpeg", choices=["jpeg", "png", "pdf", "svg"],
                    help="format gambar (default jpeg)")
    args = ap.parse_args()

    rng = np.random.default_rng(args.seed)
    work = tempfile.mkdtemp(prefix="q88_")
    try:
        print(f"Compile ({args.sim}) ...")
        sim = Sim(args.sim, work)

        print(f"\nQ8.8: 1 LSB = 2^-{FRAC} = {LSB}, SHIFT = {FRAC}, seed = {args.seed}")
        print("Error dalam LSB Q8.8. 'out' = DUT vs A_q@W_q exact (pembulatan output saja), "
              "'total' = DUT vs A@W float asli.\n")
        hdr = (f"{'kasus':<26} {'bitexact':>8} {'sat':>5} | {'out max':>7} {'out rms':>7} | "
               f"{'tot max':>7} {'tot mean':>8} {'tot rms':>7} | {'max |C|':>8}")
        print(hdr)
        print("-" * len(hdr))

        all_out, all_tot, total_mis, results = [], [], 0, []
        for name, M, K, N, dist, p in CASES:
            a = gen(dist, p, (M, K), rng)
            w = gen(dist, p, (K, N), rng)
            aq, wq = to_q88(a), to_q88(w)

            fa, fw, fc = (os.path.join(work, f) for f in ("a.hex", "w.hex", "c.hex"))
            write_hex(fa, aq)
            write_hex(fw, wq)
            sim.run([f"M={M}", f"K={K}", f"N={N}", f"SHIFT={FRAC}",
                     f"AFILE={fa}", f"WFILE={fw}", f"CFILE={fc}"])
            c_dut = read_hex(fc, (M, N))

            # a. bit-exact
            mis = int(np.sum(c_dut != model_bit_exact(aq, wq)))
            total_mis += mis

            # b/c. error terhadap nilai ideal
            ref_q = (aq.astype(np.float64) * LSB) @ (wq.astype(np.float64) * LSB)
            ref_f = a @ w
            c_real = c_dut * LSB
            sat = (ref_q / LSB > QMAX + 0.5) | (ref_q / LSB < QMIN - 0.5)
            ok = ~sat
            e_out = ((c_real - ref_q) / LSB)[ok]
            e_tot = ((c_real - ref_f) / LSB)[ok]
            all_out.append(e_out)
            all_tot.append(e_tot)

            o_max, _, o_rms = stats(e_out)
            t_max, t_mean, t_rms = stats(e_tot)
            results.append(dict(name=name, n_sat=int(sat.sum()), t_max=t_max, t_rms=t_rms,
                                ref_f=ref_f, c_dut=c_dut))
            print(f"{name:<26} {mis:>8d} {int(sat.sum()):>5d} | {o_max:7.3f} {o_rms:7.3f} | "
                  f"{t_max:7.3f} {t_mean:+8.3f} {t_rms:7.3f} | {np.max(np.abs(ref_f)):8.2f}")
            if args.hist and e_tot.size:
                histogram(e_tot, "total")

        e_out, e_tot = np.concatenate(all_out), np.concatenate(all_tot)
        print("-" * len(hdr))
        print(f"Semua kasus ({e_out.size} elemen tidak tersaturasi):")
        print(f"  bit-exact mismatch DUT vs model Python : {total_mis}")
        print(f"  error pembulatan output  : max {np.max(np.abs(e_out)):.3f} LSB, "
              f"rms {stats(e_out)[2]:.3f} LSB  (teori: max 0.5, rms 1/sqrt(12) = 0.289)")
        print(f"  error total vs float     : max {np.max(np.abs(e_tot)):.3f} LSB, "
              f"rms {stats(e_tot)[2]:.3f} LSB")
        if args.hist:
            histogram(e_out, "pembulatan output, semua kasus")
        if not args.no_plot:
            make_plots(results, e_out, e_tot, args.plot_dir, args.fmt, args.seed)
        print("\nPASS" if total_mis == 0 and np.max(np.abs(e_out)) <= 0.5 else "\nFAIL")
        if args.keep:
            print(f"folder kerja: {work}")
    finally:
        if not args.keep:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
