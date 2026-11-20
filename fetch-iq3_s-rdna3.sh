#!/bin/sh
# Strata fetch script - IQ3_S (GSQ-RCO) for the RDNA3 fork (Strata-rdna3) on this PC's RX 7900 XTX.
#
#    sh fetch-iq3_s-rdna3.sh              get what is missing, verify it, build the pack
#    sh fetch-iq3_s-rdna3.sh --plan       only say what would be done (nothing is written)
#
# It fetches IQ3_S's first shard into Strata-data/models/IQ3_S and cuts the native pack
# Strata-data/packs/iq3_s with tools/iq_pack.py, the same way this PC's packs/iq3_xxs was cut (no
# --experts-bin: the engine reads the expert blobs straight out of the GGUF through native_experts.txt;
# no --compat-bf16: the GSQ-RCO files already store the small projections in the form the engine reads).
# It writes nothing outside models/IQ3_S and packs/iq3_s, and it starts no server.
#
# Sizes and SHA-256s are setup.py's own pins for ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF at revision
# ed59f92082b1e93c0e96d60a8b11aab089b52f09, checked against the repository's file list
# (tools/hf_pin_fetch.py gave the same ten lines).
#
# Disk: shard 1 is 54.8 GB and the pack adds a 1.5 GB dense.bin, so about 56 GB is needed. This PC had
# 168 GB free on / when this was written (df -h: 932G used 764G, 82%). The script refuses if the free
# space is under 60 GB.
#
# The second shard (the 28.8 GB n-gram table) is byte-for-byte the file every quant of this model shares:
# setup.py pins the same size (28,800,138,432) and the same SHA-256 (316b46f3a2...e113) for the IQ3_S,
# IQ3_XXS, IQ2_XS and Q2_0 copies, and this PC's models/IQ3_XXS already holds it with a verified .done
# mark. So it is hard-linked, not downloaded a second time: one inode, two names, 28.8 GB of download and
# 28.8 GB of disk saved. Deleting the link (rm on the IQ3_S name) leaves models/IQ3_XXS untouched; a later
# setup.py run sees the .done mark and does not fetch it either.

REPO=/home/tina/git/Strata-rdna3
DATA=/home/tina/git/Strata-data
HF=https://huggingface.co                    # HF_ENDPOINT-like mirror: change this one line
SRC=ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF
PIN=ed59f92082b1e93c0e96d60a8b11aab089b52f09
DIR="$DATA/models/IQ3_S"
PACK="$DATA/packs/iq3_s"

F1=Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf
S1=54817524224
H1=4c1eb2ceb4915e1192f4f386021897bde56a97f40a0bb78bb86465e0f7d2aca3
F2=Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00002-of-00002.gguf
S2=28800138432
H2=316b46f3a2dbd68c900f43136ab9449f9dcc3725dfd8c794847c204bc161e113

PLAN=0
[ "$1" = "--plan" ] && PLAN=1

size_of() { [ -f "$1" ] && stat -c %s "$1" 2>/dev/null || echo 0; }
have_done() { [ -f "$1.done" ]; }

echo "IQ3_S for the RDNA3 fork"
echo "  model dir : $DIR"
echo "  pack dir  : $PACK"
echo "  source    : $SRC at $PIN"
[ "$PLAN" = 1 ] && echo "  (--plan: nothing is written)"

# ---------------------------------------------------------------- shard 2: link it, do not download it
if [ -f "$DIR/$F2" ] && [ "$(size_of "$DIR/$F2")" = "$S2" ]; then
  echo "shard 2: already there ($(size_of "$DIR/$F2") bytes)"
elif [ -f "$DATA/models/IQ3_XXS/Qwen3.8-Flash-Next-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf" ] &&
     [ "$(size_of "$DATA/models/IQ3_XXS/Qwen3.8-Flash-Next-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf")" = "$S2" ]; then
  echo "shard 2: hard-linking models/IQ3_XXS/...IQ3_XXS-00002-of-00002.gguf to $F2 (same pinned bytes)"
  if [ "$PLAN" = 0 ]; then
    mkdir -p "$DIR"
    ln "$DATA/models/IQ3_XXS/Qwen3.8-Flash-Next-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf" "$DIR/$F2"
    printf 'sha256 %s\n' "$H2" > "$DIR/$F2.done"
    stat -c '  same inode as the IQ3_XXS copy: %i, %h links, %s bytes' "$DIR/$F2"
  fi
else
  echo "shard 2: downloading it ($S2 bytes)"
  if [ "$PLAN" = 0 ]; then
    mkdir -p "$DIR"
    curl -fL --retry 5 -C - -o "$DIR/$F2.part" "$HF/$SRC/resolve/$PIN/IQ3_S/$F2"
    mv "$DIR/$F2.part" "$DIR/$F2"
    printf 'sha256 %s\n' "$H2" > "$DIR/$F2.done"
  fi
fi

# ---------------------------------------------------------------- shard 1: 54.8 GB, resumable
if [ -f "$DIR/$F1" ] && have_done "$DIR/$F1" && [ "$(size_of "$DIR/$F1")" = "$S1" ]; then
  echo "shard 1: already there, with its .done mark ($(size_of "$DIR/$F1") bytes)"
else
  FREE=$(df -k --output=avail "$DIR" 2>/dev/null | tail -1 | tr -d ' ')
  [ -z "$FREE" ] && FREE=$(df -k "$DIR" | tail -1 | awk '{print $4}')
  echo "shard 1: free space on $DIR is $((FREE / 1048576)) GB"
  if [ "$FREE" -lt 62914560 ]; then     # 60 GB
    echo "refusing: shard 1 is 54.8 GB and the pack adds about 1.5 GB. Free space first, then run this again."
    exit 1
  fi
  if [ "$PLAN" = 0 ]; then
    mkdir -p "$DIR"
    echo "downloading $F1 ($S1 bytes) - curl resumes, so re-running this script picks up where it stopped"
    curl -fL --retry 5 -C - --progress-bar -o "$DIR/$F1.part" "$HF/$SRC/resolve/$PIN/IQ3_S/$F1"
    GOT=$(size_of "$DIR/$F1.part")
    if [ "$GOT" != "$S1" ]; then
      echo "stopped: $F1.part is $GOT bytes, the pin says $S1. Run the script again to resume; the .part file is kept."
      exit 1
    fi
    echo "checking the SHA-256 (reads the whole 54.8 GB, about a minute)"
    REAL=$(sha256sum "$DIR/$F1.part" | awk '{print $1}')
    if [ "$REAL" != "$H1" ]; then
      echo "stopped: SHA-256 mismatch. got $REAL, expected $H1. $F1.part is kept for you to inspect or delete."
      exit 1
    fi
    mv "$DIR/$F1.part" "$DIR/$F1"
    printf 'sha256 %s\n' "$H1" > "$DIR/$F1.done"
    echo "shard 1: ok ($REAL)"
  fi
fi

# The venv's numpy needs libstdc++ and libz from the store; this PC has no plain /usr/lib for them
# (tools/iq_pack.py fails with "ImportError: libstdc++.so.6" when they are not on the path).
for want in libstdc++.so.6 libz.so.1; do
  d=$(ls /nix/store/*/lib/"$want" 2>/dev/null | head -1)
  [ -n "$d" ] && LD_LIBRARY_PATH="$(dirname "$d")${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
done
export LD_LIBRARY_PATH

# ---------------------------------------------------------------- the pack
if [ -d "$PACK" ] && [ -f "$PACK/native_experts.txt" ] && [ -f "$PACK/index.txt" ]; then
  echo "pack: $PACK already looks finished ($(wc -l < "$PACK/native_experts.txt") lines in native_experts.txt)"
elif [ "$PLAN" = 0 ]; then
  echo "cutting the pack with tools/iq_pack.py (reads shard 1 once, writes dense.bin and the index)"
  cd "$REPO" && .venv/bin/python tools/iq_pack.py --gguf "$DIR/$F1" --out "$PACK" || exit 1
  # iq_pack writes the tokenizer only if the pack has none; this model's tokenizer is its own shard 1's
  [ -f "$PACK/tokenizer/vocab.json" ] || .venv/bin/python tools/strata_tokenizer.py --gguf "$DIR/$F1" --out "$PACK"
else
  echo "pack: would be cut into $PACK"
fi

echo
echo "done. Check the pack against this PC's IQ3_XXS one:"
echo "  ls -l $PACK            (index.txt, native_experts.txt, dense.bin, conversions.json, tokenizer/)"
echo "  head -1 $PACK/native_experts.txt      (the expert total: about 50.3 GB for IQ3_S, 42.9 GB for IQ3_XXS)"
echo "  cat $PACK/conversions.json            (no conversions expected, as in packs/iq3_xxs)"
echo "Then serve it:  sh run-iq3_s-huge-7900xtx-rdna3.sh      (port 8082; stop the IQ3_XXS server first)"
