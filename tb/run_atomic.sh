#!/usr/bin/env bash
set -euo pipefail

project_dir=$(cd "$(dirname "$0")/.." && pwd)
export PATH="$PATH:/opt/riscv/bin"

work=$(mktemp -d /tmp/iac-atomic.XXXXXX)
ln -s "$project_dir" "$work/project"
project="$work/project"
mkdir -p "$work/run"
cp "$project/tb/sine.mem" "$work/run/sine.mem"

# Homebrew (Apple Silicon) installs gtest outside the default search paths
# copy and pate from doit.sh
extra_cflags="-std=c++17"
extra_ldflags=""
if [ -d /opt/homebrew/include/gtest ]; then
    extra_cflags="-I/opt/homebrew/include -std=c++17"
    extra_ldflags="-L/opt/homebrew/lib"
fi

# RTL may be organised into subfolders: search every folder under rtl/
inc_dirs=()
while IFS= read -r dir; do
    inc_dirs+=(-y "$dir")
done < <(find "$project/rtl/" -type d)

build() {
    local module="$1" source="$2" name="$3"
    local top_sv
    top_sv=$(find "$project/rtl/" -name "$module.sv" | head -n1)
    [ -n "$top_sv" ] || { echo "Could not find $module.sv under rtl/"; return 1; }
    verilator -Wall -Wno-fatal --trace --cc \
        "$top_sv" --top-module "$module" \
        "${inc_dirs[@]}" --exe "$project/tb/tests/$source" \
        --prefix Vdut --Mdir "$work/$name" \
        -CFLAGS "$extra_cflags" \
        -LDFLAGS "$extra_ldflags -lgtest -lgtest_main -lpthread" \
        --build -j 2 -o Vtest > "$work/$name-build.log" 2>&1 \
        || { cat "$work/$name-build.log"; return 1; }
}

riscv64-unknown-elf-as -march=rv32ia -mabi=ilp32 \
    -o "$work/atomic.o" "$project/tb/asm/atomic.S"
riscv64-unknown-elf-ld -melf32lriscv -e main -Ttext=0xBFC00000 \
    -o "$work/atomic.elf" "$work/atomic.o"
riscv64-unknown-elf-objcopy -O binary -j .text \
    "$work/atomic.elf" "$work/atomic.bin"

if [ "$(wc -c < "$work/atomic.bin")" -gt 4096 ]; then
    echo "Atomic program exceeds instruction memory"
    exit 1
fi
od -v -An -t x1 "$work/atomic.bin" > "$work/run/program.hex"

build atomic_unit atomic_unit_tb.cpp unit
(cd "$work/run" && "$work/unit/Vtest")

build top top-atomic_cpu_tb.cpp cpu
(cd "$work/run" && "$work/cpu/Vtest")

echo "Build logs and waveforms: $work"
