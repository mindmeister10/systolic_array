#!/usr/bin/env bash
# Run tb_delay_var (Questa) untuk beberapa MAX_DELAY. Setiap run menguji semua
# delay_i runtime 0..MAX_DELAY.
#   usage: tb/run_tb_delay_var.sh [MAX_DELAY ...]      default: 0..15
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DELAYS=("${@:-$(seq -s " " 0 15)}")
DELAYS=(${DELAYS[@]})

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
vlib work >/dev/null
vlog -quiet -sv "$ROOT/systolic_array_pkg.sv" "$ROOT/delay_var.sv" "$ROOT/tb/tb_delay_var.sv" || exit 1

fail=0
for d in "${DELAYS[@]}"; do
    out="$(vsim -c -gMAX_DELAY="$d" tb_delay_var -do "run -all; quit -f" 2>&1)"
    if grep -q -- "-> PASS" <<<"$out"; then
        echo "MAX_DELAY=$d : PASS"
    else
        echo "MAX_DELAY=$d : FAIL"
        grep -E "\*\* (Error|Fatal)" <<<"$out" | head -3 | sed 's/^/    /'
        fail=1
    fi
done
exit $fail
