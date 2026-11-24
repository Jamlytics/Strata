#!/bin/sh
# Strata run script - the RDNA3 fork (Strata-rdna3) on this PC's RX 7900 XTX, IQ3_XXS.
#
# Started with: sh run-iq3_xxs-huge-7900xtx-rdna3.sh [port]   (a port here beats the 8082 in the config)
# Stop with:    Ctrl-C in this window
#
# Serves the IQ3_XXS pack (Strata-data/packs/iq3_xxs, experts in the hugetlb arena) with the fork's engine
# engine-rdna3/strata - built in this folder by ./engine-rdna3-build.sh on 2026-11-19 (engine 0.1.49.1 at
# 8b01b0c8, CMAKE_HIP_ARCHITECTURES=gfx1100, rocWMMA headers from third_party/rocwmma at 1ab208f4).
# The model is the GGUF pair in Strata-data/models/IQ3_XXS and the draft tree in Strata-data/mtp/rt.
# Nothing here touches ../Strata-Tina-7900xtx: its build-hip/ (RX 6800 XT, gfx1030) and its
# build-hip-gfx1100/ + engine-gfx1100/ (upstream 0.1.59.1) are a separate checkout and stay as they are.
#
# Needs the kernel's 2 MiB pool: this PC reserves it at boot (nixos/hosts/wannabeonyx.nix carries
# "default_hugepagesz=2M hugepages=32768" in boot.kernelParams). This script does NOT change the pool -
# writing 4096 into nr_hugepages at every start shrinks the boot reserve to 8 GiB and the arena falls back
# to 4 KiB pages ("MAP_HUGETLB unavailable (needed 20464 2 MiB pages, vm.nr_hugepages=4096)").
# As this was written, /proc/meminfo read HugePages_Total 4096, not 32768: check it before comparing runs.

PORT="${1:-8080}"
HOST="192.168.3.21"          # the other script binds 192.168.3.21 (LAN); keep 127.0.0.1 unless you want that
CONFIG="${CONFIG:-strata-iq3_xxs-hip-7900xtx-rdna3-zen5.json}"   # CONFIG=... picks another build, e.g. CONFIG=strata-iq3_xxs-hip-7900xtx-rdna3-zen5.json
if [ ! -f "$CONFIG" ]; then
  echo "no $CONFIG in $PWD - the run script looks for its config next to itself."
  echo "configs in this folder:"; ls strata-*.json 2>/dev/null | sed 's/^/  /'
  echo "a Zen 5 copy is made with:  sed 's|engine-rdna3/strata|engine-rdna3-znver5/strata|' strata-iq3_xxs-hip-7900xtx-rdna3.json > strata-iq3_xxs-hip-7900xtx-rdna3-zen5.json"
  exit 1
fi
NEED_PAGES=20464          # free 2 MiB pages this model wants (IQ3_S wants 23983)

mkdir -p logs

# One server at a time: the other checkout's engine runs this same model on this same card, and both
# arenas are the same bytes of RAM plus the 26.8 GiB PLE table that --ple-io ram holds in host memory.
OTHER=$(pgrep -af "engine-rdna3[^ ]*/strata --serve|engine-gfx1100/strata --serve|engine/strata --serve" 2>/dev/null | grep -v "^$$ ")
if [ -n "$OTHER" ]; then
  echo "another Strata engine is already running:"
  echo "$OTHER" | sed 's/^/  /'
  echo "stop it first (Ctrl-C in its window, or strata launch --stop there) - the card and the arena are not big enough for two."
  exit 1
fi

# Allocate memory
sync
echo 3 | sudo tee /proc/sys/vm/drop_caches
echo 1 | sudo tee /proc/sys/vm/compact_memory
echo $NEED_PAGES | sudo tee /proc/sys/vm/nr_hugepages

# Check memory
grep -E 'HugePages_(Total|Free|Rsvd)' /proc/meminfo
awk '/HugePages_Total/{print $2, "pages =", $2*2/1024, "GiB"}' /proc/meminfo

# Only a note: MAP_HUGETLB is all-or-nothing, so a pool this server is short of serves on 4 KiB pages.
grep -E 'HugePages_(Total|Free)' /proc/meminfo | tr '\n' ' '
echo " <- the 2 MiB pool as this server starts (this model wants about $NEED_PAGES free)"
FREE_PAGES=$(awk '/HugePages_Free/{print $2}' /proc/meminfo)
if [ "${FREE_PAGES:-0}" -lt "$NEED_PAGES" ]; then
  echo "note: the pool is short of $NEED_PAGES free 2 MiB pages, so the expert arena maps on 4 KiB pages."
  echo "      Raise it with: echo 32768 | sudo tee /sys/kernel/mm/hugepages/hugepages-2048kB/nr_hugepages"
fi

# The engine page-locks the 26.8 GiB PLE table when the memlock limit allows it
# (nixos: security.pam.loginLimits memlock unlimited; check with ulimit -l).
MEMLOCK=$(ulimit -l)
if [ "$MEMLOCK" != "unlimited" ]; then
  echo "note: memlock is $MEMLOCK KiB, so the PLE table stays unlocked (locking it was measured up to 6% faster in decode)."
fi

# The ROCm libraries come from the config's lib_dirs; this only helps if you start the engine by hand.
export LD_LIBRARY_PATH="/nix/store/71wfqnjnj5nqzjpb396x6qd498qwckjy-rocm-root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

echo "engine: $(grep -o '\"exe\": \"[^\"]*\"' "$CONFIG" | sed 's/.*: "//;s/"//')"
exec .venv/bin/python -m serve.server --engine strata --config "$CONFIG" --port "$PORT" --host "$HOST"

# Free Memory
echo 0 | sudo tee /proc/sys/vm/nr_hugepages
