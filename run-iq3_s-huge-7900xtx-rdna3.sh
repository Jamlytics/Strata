#!/bin/sh
# Strata run script - the RDNA3 fork (Strata-rdna3) on this PC's RX 7900 XTX, IQ3_S.
#
# Started with: sh run-iq3_s-huge-7900xtx-rdna3.sh [port]     (a port here beats the 8082 in the config)
# Stop with:    Ctrl-C in this window
#
# Serves the IQ3_S pack (Strata-data/packs/iq3_s) with the fork's engine engine-rdna3/strata (engine 0.1.49.1
# at 8b01b0c8, CMAKE_HIP_ARCHITECTURES=gfx1100). CONFIG=strata-iq3_s-hip-7900xtx-rdna3-zen5.json picks the
# -march=znver5 build instead. Model files: Strata-data/models/IQ3_S (shard 2 is the hard-linked n-gram
# table, the same inode as models/IQ3_XXS's copy). Draft tree: Strata-data/mtp/rt, the same read-only tree
# the IQ3_XXS server uses.
#
# Get the model first:  sh fetch-iq3_s-rdna3.sh      (54.8 GB download + the pack; --plan shows what it would do)
#
# One model at a time. This card holds one engine and IQ3_S wants a 50.3 GB expert arena (IQ3_XXS: 42.9 GB)
# out of this PC's 124 GB, so the IQ3_XXS server must be stopped here first; the script checks and refuses.
# Nothing this script does changes the IQ3_XXS config, its pack or its model files.
#
# Needs the kernel's 2 MiB pool: this PC reserves it at boot (nixos/hosts/wannabeonyx.nix carries
# "default_hugepagesz=2M hugepages=32768" in boot.kernelParams). This script only RAISES the pool when it is
# below what the model wants - writing a smaller number than the boot reserve shrinks it and the arena falls
# back to 4 KiB pages ("MAP_HUGETLB unavailable (needed 20464 2 MiB pages, vm.nr_hugepages=4096)").
# Check /proc/meminfo before comparing runs: as this was written it read HugePages_Total 20464, Free 0.

PORT="${1:-8080}"
HOST="${HOST:-}"                 # empty: the config's host, 127.0.0.1 (this PC only). HOST=192.168.3.21 serves the LAN
CONFIG="${CONFIG:-strata-iq3_s-hip-7900xtx-rdna3.json}"
if [ ! -f "$CONFIG" ]; then
  echo "no $CONFIG in $PWD - the run script looks for its config next to itself."
  echo "configs in this folder:"; ls strata-*.json 2>/dev/null | sed 's/^/  /'
  echo "a Zen 5 copy is made with:  sed 's|engine-rdna3/strata|engine-rdna3-znver5/strata|' strata-iq3_s-hip-7900xtx-rdna3.json > strata-iq3_s-hip-7900xtx-rdna3-zen5.json"
  exit 1
fi
NEED_PAGES=23983                 # free 2 MiB pages the IQ3_S arena wants (50.3 GB / 2 MiB); IQ3_XXS wants 20464

mkdir -p logs

# What the model needs on disk, checked before the memory work so a missing download is not a mystery failure
get_arg() {   # get_arg --pack  ->  the path that follows the flag in the config's args list
  v=$(grep -oE "\"$1\",[[:space:]]*\"[^\"]+\"" "$CONFIG" | tail -1 | sed 's/.*,[[:space:]]*"//; s/"$//')
  [ -z "$v" ] && v=$(grep -A1 "\"$1\"" "$CONFIG" | tail -1 | tr -d ' ",')
  echo "$v"
}
CFG_PACK=$(get_arg --pack)
CFG_NATIVE=$(get_arg --native)
CFG_PLE=$(get_arg --ple-gguf)
MISSING=""
for f in "$CFG_PACK/index.txt" "$CFG_PACK/native_experts.txt" "$CFG_PACK/tokenizer/vocab.json" "$CFG_NATIVE" "$CFG_PLE"; do
  [ -n "$f" ] && [ ! -f "$f" ] && MISSING="$MISSING
  $f"
done
if [ -n "$MISSING" ]; then
  echo "IQ3_S is not on this PC yet, these files are missing:"
  echo "$MISSING"
  echo "get them with:  sh fetch-iq3_s-rdna3.sh      (or --plan to see what it would do)"
  exit 1
fi

# One server at a time: the IQ3_XXS engine, or the other checkout's, is on this same card with its own arena.
OTHER=$(pgrep -af "engine-rdna3[^ ]*/strata --serve|engine-gfx1100/strata --serve|engine/strata --serve" 2>/dev/null | grep -v "^$$ ")
if [ -n "$OTHER" ]; then
  echo "another Strata engine is already running:"
  echo "$OTHER" | sed 's/^/  /'
  echo "stop it first (Ctrl-C in its window, or strata launch --stop there) - the card and the RAM are not big enough for two."
  exit 1
fi

# Allocate memory. Only raise the pool; never write a number below what it already holds.
sync
echo 3 | sudo tee /proc/sys/vm/drop_caches
echo 1 | sudo tee /proc/sys/vm/compact_memory
TOTAL=$(awk '/HugePages_Total/{print $2}' /proc/meminfo)
if [ "${TOTAL:-0}" -lt "$NEED_PAGES" ]; then
  echo $NEED_PAGES | sudo tee /proc/sys/vm/nr_hugepages
else
  echo "2 MiB pool already holds $TOTAL pages, no change"
fi

# Check memory
grep -E 'HugePages_(Total|Free|Rsvd)' /proc/meminfo
awk '/HugePages_Total/{print $2, "pages =", $2*2/1024, "GiB"}' /proc/meminfo
free -g | awk 'NR==2{print "RAM:", $2, "GiB total,", $7, "GiB available"}'

# Only a note: MAP_HUGETLB is all-or-nothing, so a pool this server is short of serves on 4 KiB pages.
FREE_PAGES=$(awk '/HugePages_Free/{print $2}' /proc/meminfo)
if [ "${FREE_PAGES:-0}" -lt "$NEED_PAGES" ]; then
  echo "note: the pool has ${FREE_PAGES:-0} free 2 MiB pages, this model wants about $NEED_PAGES, so the expert arena maps on 4 KiB pages."
  echo "      Raise it with: echo 32768 | sudo tee /sys/kernel/mm/hugepages/hugepages-2048kB/nr_hugepages"
fi

# The engine page-locks the host arenas it needs (the expert arena, and the 26.8 GiB PLE table when --ple-io ram)
# when the memlock limit allows it (nixos: security.pam.loginLimits memlock unlimited; check with ulimit -l).
MEMLOCK=$(ulimit -l)
if [ "$MEMLOCK" != "unlimited" ]; then
  echo "note: memlock is $MEMLOCK KiB, so the arenas stay unlocked (locking was measured up to 6% faster in decode)."
fi

# The ROCm libraries come from the config's lib_dirs; this only helps if you start the engine by hand.
export LD_LIBRARY_PATH="/nix/store/71wfqnjnj5nqzjpb396x6qd498qwckjy-rocm-root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

echo "engine: $(grep -o '\"exe\": \"[^\"]*\"' "$CONFIG" | sed 's/.*: "//;s/"//')"
echo "port:   $PORT  host: ${HOST:-the config's, 127.0.0.1}"
echo "log:    $(grep -o '\"log\": \"[^\"]*\"' "$CONFIG" | sed 's/.*: "//;s/"//')"
if [ -n "$HOST" ]; then
  exec .venv/bin/python -m serve.server --engine strata --config "$CONFIG" --port "$PORT" --host "$HOST"
else
  exec .venv/bin/python -m serve.server --engine strata --config "$CONFIG" --port "$PORT"
fi

# Free Memory (only reached if the line above is removed: exec replaces this shell)
echo 0 | sudo tee /proc/sys/vm/nr_hugepages
