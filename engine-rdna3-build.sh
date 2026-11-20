#!/usr/bin/env bash
# Local helper (not part of the repo's own build): compile this fork's HIP engine for the RX 7900 XTX only.
#
# It lives in Strata-rdna3 and writes only build-rdna3/ and engine-rdna3/ here (or build-rdna3-<arch>/ and
# engine-rdna3-<arch>/ when ARCH is set, so the build you are serving from keeps its place). It never touches
# ../Strata-Tina-7900xtx's build-hip/ (RX 6800 XT, gfx1030) or build-hip-gfx1100/ and engine-gfx1100/
# (that folder's own gfx1100 build of upstream 0.1.59.1).
#
# What it builds: engine-rdna3/strata (the engine) and engine-rdna3/strata-device (the device probe and
# selftest used to check the card before a server starts).
#
# ROCm: the Nix ROCm this PC already builds the 6800 XT and 7900 XTX engines with (7.2.3: hipcc,
# hipBLAS, hipBLASLt 1.2.70203). Override with ROCM_PATH=/your/rocm. rocWMMA headers are NOT in that
# ROCm, so they come from third_party/rocwmma (fetched at the fork's pinned commit 1ab208f4,
# tag rocm-7.1.1); without them the STRATA_SELECT_WMMA=1 QSA selection path compiles out.
#
# RCCL: this fork's HIP build compiles src/core/peer_experts.cpp, which includes <rccl/rccl.h>, and
# this ROCm has no RCCL at all. Only the declarations are needed to compile: the library is loaded with
# dlopen("librccl.so.1") inside PeerTransport::open(), and that happens only for
# STRATA_PEER_TRANSPORT=rccl (src/core/peer_transport.inc). The configs on this PC use
# STRATA_PEER_TRANSPORT=host, so no RCCL library is ever loaded here. The step below keeps the real
# header from ROCm/rccl at the tag for this ROCm (rocm-7.2.3, rccl 2.27.7) and fills in the version
# fields CMake would have filled (NCCL_MAJOR/MINOR/PATCH/VERSION); nothing in Strata calls
# ncclGetVersion, so those fields are not read.
#
# Run:  ./engine-rdna3-build.sh          JOBS=12 ./engine-rdna3-build.sh
#       ARCH=znver5 ./engine-rdna3-build.sh     the Zen 5 build of this PC (see the ARCH note below)
set -euo pipefail
cd "$(dirname "$0")"

# --- toolchain from PATH (Nix store paths move between rebuilds, so nothing here is hardcoded) ---
CMAKE=${CMAKE:-$(command -v cmake    || echo "")}
NINJA=${NINJA:-$(command -v ninja    || echo "")}
CC=${CC:-$(command -v gcc           || echo "")}
CXX=${CXX:-$(command -v g++         || echo "")}
ROCM=${ROCM_PATH:-/nix/store/71wfqnjnj5nqzjpb396x6qd498qwckjy-rocm-root}   # ROCm 7.2.3 on this PC
JOBS=${JOBS:-12}                                                            # 32 cores here, and a card is often already serving
# ARCH=znver5 names this CPU for ggml-cpu (see STRATA_CPU_ARCH in CMakeLists.txt): ggml's own ISA switches
# (-mavx2 -mavx512f -mavx512cd -mavx512vl -mavx512dq -mavx512bw -mavx512vbmi -mavx512vnni -mavx512bf16) are passed
# instead of ggml's `-march=native`, which the Nix cc-wrapper drops with a one-line warning per file, leaving ggml's
# scalar _generic dots in the engine.  A -mtune for the same name was measured here and dropped (no gain on the i-quant
# dots).  Empty (the default) keeps the build exactly as it was.
ARCH=${ARCH:-}
BUILD=build-rdna3${ARCH:+-$ARCH}
OUT=engine-rdna3${ARCH:+-$ARCH}

for pair in "cmake=$CMAKE" "ninja=$NINJA" "gcc=$CC" "g++=$CXX"; do
  [ -n "${pair#*=}" ] || { echo "missing ${pair%%=*} on PATH (nix-shell -p cmake ninja gcc)"; exit 1; }
done
[ -x "$ROCM/llvm/bin/clang++" ] || { echo "no $ROCM/llvm/bin/clang++ - point ROCM_PATH at your ROCm"; exit 1; }
# --- headers this ROCm does not carry, fetched once into third_party/ ---
if [ ! -f third_party/rocwmma/library/include/rocwmma/rocwmma.hpp ]; then
  echo "fetching rocWMMA headers at the fork's pinned commit 1ab208f4 (tag rocm-7.1.1)"
  mkdir -p third_party
  curl -sSL -o third_party/rocwmma-1ab208f.zip https://codeload.github.com/ROCm/rocWMMA/zip/1ab208f49945c38626b79e3f0c284d65ac44a781
  ( cd third_party && unzip -q -o rocwmma-1ab208f.zip && rm -rf rocwmma && mv rocWMMA-1ab208f49945c38626b79e3f0c284d65ac44a781 rocwmma )
fi
if [ ! -f third_party/rccl-include/rccl/rccl.h ]; then
  echo "fetching the RCCL declarations from ROCm/rccl rocm-7.2.3 (rccl 2.27.7) - compile-time only, see the note above"
  mkdir -p third_party/rccl-include/rccl
  curl -sSL -o third_party/rccl-include/rccl.h.in https://raw.githubusercontent.com/ROCm/rccl/rocm-7.2.3/src/nccl.h.in
  sed -e 's/${NCCL_MAJOR}/2/' -e 's/${NCCL_MINOR}/27/' -e 's/${NCCL_PATCH}/7/' \
      -e 's/NCCL_SUFFIX "${NCCL_SUFFIX}"/NCCL_SUFFIX ""/' -e 's/${NCCL_VERSION}/22707/' \
      third_party/rccl-include/rccl.h.in > third_party/rccl-include/rccl/rccl.h
fi
[ -f third_party/rocwmma/library/include/rocwmma/rocwmma.hpp ] || { echo "no third_party/rocwmma - the fetch above failed"; exit 1; }
[ -f third_party/rccl-include/rccl/rccl.h ] || { echo "no third_party/rccl-include - the fetch above failed"; exit 1; }

export HIP_PLATFORM=amd HIP_COMPILER=clang HIP_RUNTIME=rocclr ROCM_PATH=$ROCM HIP_PATH=$ROCM
export PATH="$(dirname "$CMAKE"):$(dirname "$NINJA"):$ROCM/bin:$ROCM/llvm/bin:$PATH"
export LD_LIBRARY_PATH=$ROCM/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}

echo "cmake  : $CMAKE"
echo "hipclang: $ROCM/llvm/bin/clang++"
echo "rocWMMA: third_party/rocwmma/library/include"
echo "arch   : gfx1100 only (the RX 6800 XT stays on the other checkout's gfx1030 build)"
echo "cpu    : ${ARCH:-ggml native detection (-march=native)} (Strata AVX-512 kernels keep their per-file flags either way)"

# STRATA_MMQ_KQUANTS=ON matters for the Q4 (k-quant) packs (7-13% on two-GPU Q4 prefill); IQ3_XXS is unaffected,
# it is on here so one binary serves every pack this PC might load.
# CMAKE_PREFIX_PATH lets CMake find libhsa-runtime64: without it the engine builds with STRATA_NO_HSA and
# STRATA_REFILL_SDMA=1 silently stays on hipMemcpyAsync.
# reuse the pinned llama.cpp checkout an older build dir already fetched rather than cloning it again
FETCH_ARGS=()
if [ -d build-rdna3/_deps/strata_llamacpp-src ]; then
  FETCH_ARGS=(-DFETCHCONTENT_SOURCE_DIR_STRATA_LLAMACPP=$PWD/build-rdna3/_deps/strata_llamacpp-src)
fi
"$CMAKE" -S . -B "$BUILD" -G Ninja \
  ${FETCH_ARGS[@]+"${FETCH_ARGS[@]}"} \
  -DSTRATA_CPU_ARCH=$ARCH \
  -DCMAKE_BUILD_TYPE=Release \
  -DSTRATA_ENABLE_HIP=ON -DSTRATA_ENABLE_CUDA=OFF -DSTRATA_BUILD_TESTS=OFF \
  -DSTRATA_PREFILL_MMQ=ON -DSTRATA_Q6K_EXPERTS=ON -DSTRATA_MMQ_KQUANTS=ON \
  -DCMAKE_HIP_ARCHITECTURES=gfx1100 \
  -DSTRATA_ROCWMMA_INCLUDE_DIR=$PWD/third_party/rocwmma/library/include \
  -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_MAKE_PROGRAM="$NINJA" \
  -DCMAKE_HIP_COMPILER=$ROCM/llvm/bin/clang++ \
  -DCMAKE_HIP_COMPILER_ROCM_ROOT=$ROCM \
  -DCMAKE_PREFIX_PATH=$ROCM \
  "-DCMAKE_CXX_FLAGS=-I$PWD/third_party/rccl-include" \
  "-DCMAKE_HIP_FLAGS=--rocm-path=$ROCM --rocm-device-lib-path=$ROCM/amdgcn/bitcode -I$PWD/third_party/rccl-include"

"$CMAKE" --build "$BUILD" --target strata strata-device -j"$JOBS"

mkdir -p "$OUT"
cp -f "$BUILD/strata" "$BUILD/strata-device" "$OUT/"
cat > "$OUT/BUILD.json" <<EOF
{
  "source": "local-hip-manual (Strata-rdna3 fork)",
  "backend": "hip",
  "version": "$(grep -oP 'project\(strata VERSION \K[0-9.]+' CMakeLists.txt | head -1)",
  "archs": ["gfx1100"],
  "cpu_arch": "${ARCH:-ggml native (-march=native, dropped by the Nix cc-wrapper)}",
  "rocwmma": "third_party/rocwmma @ 1ab208f4 (rocm-7.1.1 headers)",
  "lib_dirs": ["$ROCM/lib"],
  "src": "$(git rev-parse --short=16 HEAD 2>/dev/null || echo unknown)",
  "built": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
echo
echo "built: $OUT/strata, $OUT/strata-device ($(du -h "$OUT/strata" | cut -f1))"
echo "check the card with: HIP_VISIBLE_DEVICES=0 $OUT/strata-device --list-devices"
