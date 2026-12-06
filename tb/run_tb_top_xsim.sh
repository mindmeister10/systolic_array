#!/usr/bin/env bash
# Compile + run tb_systolic_array_top dengan Vivado xsim.
#   usage: tb/run_tb_top_xsim.sh [override parameter ...]
#   satu konfigurasi : tb/run_tb_top_xsim.sh +M=5 +K=3 +N=7 [+SHIFT=4] [+PRINT]
#   default memori BRAM; stress: tb/run_tb_top_xsim.sh GNT_PCT=70 MIN_LAT=1 MAX_LAT=12
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RTL=(
    systolic_array_pkg.sv delay.sv delay_var.sv pe.sv systolic_core.sv output_stage.sv systolic_array.sv
    fifo.sv buffer_in.sv buffer_out.sv agu.sv controller.sv reg_file.sv systolic_array_top.sv
)
GENERICS=()
PLUSARGS=()
for g in "$@"; do
    case "$g" in
        +*) PLUSARGS+=(-testplusarg "${g#+}") ;;     # +M=5 -> -testplusarg M=5
        *)  GENERICS+=(--generic_top "$g") ;;        # GNT_PCT=70
    esac
done

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
xvlog -sv "${RTL[@]/#/$ROOT/}" "$ROOT/tb/mem_model.sv" "$ROOT/tb/tb_systolic_array_top.sv" > xvlog.log \
    || { grep -E "ERROR" xvlog.log; exit 1; }
xelab -debug off "${GENERICS[@]}" tb_systolic_array_top -s sim > xelab.log \
    || { grep -E "ERROR" xelab.log; exit 1; }
xsim sim -R "${PLUSARGS[@]}" | grep -vE "^(INFO|Time resolution|source|# run|# exit|exit|\*\*\*\*|  \*\*|Vivado|Copyright|Start of session|xsim)" 
