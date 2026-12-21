#!/usr/bin/env bash
# ======================================================================================================================
# tool_wrappers.sh - way 12: small wrapper commands the OpenPiton "sims" build needs on a plain Ubuntu runner
# ======================================================================================================================
# IN SIMPLE WORDS  sims (OpenPiton's build driver) calls two things we must adjust without editing OpenPiton:
#                    make   it runs "make -j -C obj_dir ..." with NO job limit: on a 7 GB runner the C++ compile of the
#                           whole chip can run out of memory. The wrapper turns a bare "-j" into "-j<JOBS>".
#                    riscv64-unknown-elf-gcc / -objcopy / ...  the boot ROM Makefiles (chipset/rv64_platform/bootrom/
#                           baremetal and linux) hard-code this prefix. If no such compiler is on the PATH, the wrappers
#                           call the xPack riscv-none-elf-* tools instead (the compiler the comparison's binary job uses).
#                           The gcc wrapper appends -march=rv64imac_zicsr_zifencei -mabi=lp64 -mcmodel=medany: the
#                           baremetal Makefile gives no -march (xPack's default target is not rv64), the linux one gives
#                           rv64imac, which in gcc >= 12 lacks the CSR instructions (zicsr) the boot ROMs use. The last
#                           -march on a gcc command line wins.
# INPUTS   tool_wrappers.sh <wrapper_dir> <jobs>
# OUTPUTS  <wrapper_dir>/make and, when needed, <wrapper_dir>/riscv64-unknown-elf-{gcc,objcopy,objdump,as,ld,ar};
#          stdout: one line per wrapper. Put <wrapper_dir> FIRST on the PATH.
# EXAMPLE  bash config/tool_wrappers.sh work/bin 4 && export PATH="$PWD/work/bin:$PATH"
# NOT RUN.
# ======================================================================================================================
set -euo pipefail
WRAP="${1:?usage: tool_wrappers.sh <wrapper_dir> <jobs>}"
JOBS="${2:?usage: tool_wrappers.sh <wrapper_dir> <jobs>}"
mkdir -p "$WRAP"
WRAP="$(cd "$WRAP" && pwd)"

# ---- make: bound "make -j" ----
REAL_MAKE="$(PATH="$(echo "$PATH" | tr ':' '\n' | grep -vxF "$WRAP" | paste -sd: -)" command -v make)" \
  || { echo "ERROR: make not found" >&2; exit 1; }
cat > "$WRAP/make" <<EOF
#!/usr/bin/env bash
# written by tool_wrappers.sh: a bare -j (unbounded jobs) becomes -j$JOBS, everything else is passed unchanged
args=()
for a in "\$@"; do if [ "\$a" = "-j" ]; then args+=("-j$JOBS"); else args+=("\$a"); fi; done
exec "$REAL_MAKE" "\${args[@]}"
EOF
chmod +x "$WRAP/make"
echo "wrapper make -> $REAL_MAKE (bare -j becomes -j$JOBS)"

# ---- RISC-V compiler names expected by the boot ROM Makefiles ----
if PATH="$(echo "$PATH" | tr ':' '\n' | grep -vxF "$WRAP" | paste -sd: -)" command -v riscv64-unknown-elf-gcc > /dev/null; then
  echo "riscv64-unknown-elf-gcc found on the PATH: used as it is (no wrapper)"
elif command -v riscv-none-elf-gcc > /dev/null; then
  for t in objcopy objdump as ld ar; do
    printf '#!/usr/bin/env bash\nexec riscv-none-elf-%s "$@"\n' "$t" > "$WRAP/riscv64-unknown-elf-$t"
    chmod +x "$WRAP/riscv64-unknown-elf-$t"
  done
  printf '#!/usr/bin/env bash\n# written by tool_wrappers.sh: xPack gcc for the OpenPiton boot ROMs (rv64, lp64, medany)\nexec riscv-none-elf-gcc "$@" -march=rv64imac_zicsr_zifencei -mabi=lp64 -mcmodel=medany\n' > "$WRAP/riscv64-unknown-elf-gcc"
  chmod +x "$WRAP/riscv64-unknown-elf-gcc"
  echo "wrappers riscv64-unknown-elf-{gcc,objcopy,objdump,as,ld,ar} -> riscv-none-elf-* ($(command -v riscv-none-elf-gcc))"
else
  echo "ERROR: neither riscv64-unknown-elf-gcc nor riscv-none-elf-gcc (xPack) is on the PATH: sims builds the boot ROMs with it" >&2
  exit 1
fi
