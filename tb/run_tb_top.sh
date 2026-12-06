#!/usr/bin/env bash
# Compile + run tb_systolic_array_top (Questa).
#   usage: tb/run_tb_top.sh [vsim -g overrides ...]
#   satu konfigurasi : tb/run_tb_top.sh +M=5 +K=3 +N=7 [+SHIFT=4] [+PRINT]
#   default memori BRAM; stress: tb/run_tb_top.sh -gGNT_PCT=70 -gMIN_LAT=1 -gMAX_LAT=12
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RTL=(
    systolic_array_pkg.sv delay.sv delay_var.sv pe.sv systolic_core.sv output_stage.sv systolic_array.sv
    fifo.sv buffer_in.sv buffer_out.sv agu.sv controller.sv reg_file.sv systolic_array_top.sv
)
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
vlib work >/dev/null
vlog -quiet -sv -svinputport=compat "${RTL[@]/#/$ROOT/}" "$ROOT/tb/mem_model.sv" "$ROOT/tb/tb_systolic_array_top.sv"
vsim -c -quiet "$@" tb_systolic_array_top -do "run -all; quit -f" | grep -vE '^# (//|Loading|vsim|Start time|End time)' | sed 's/^# //'
