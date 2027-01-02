#!/usr/bin/env bash
# Modlight pod start. Runs as the container command in the engine's stock image (RunPod
# lets the entrypoint be replaced), so Modlight needs no image of its own.
#
# Starts the dead-man switch first, then the engine. The engine's output goes to a log the watchdog
# serves to Modlight, because RunPod keeps no container output once a pod has stopped. If the
# engine exits, the watchdog stops the pod after a short grace period, in which Modlight reads why.
set -uo pipefail

log() { printf '[modlight] %s\n' "$*" >&2; }

# GPU code the engine image lacks for this card (llama.cpp on A100, H100, H200, B200) is compiled
# on first use, which took two minutes on an H200. Keep it on the kept disk, so a resumed pod on
# the same machine skips that; the default cache is small and lives in the container.
export CUDA_CACHE_MAXSIZE=4294967296
volume="${MODLIGHT_VOLUME_PATH:-/workspace}"
if [[ -d "$volume" && -w "$volume" ]]; then
  export CUDA_CACHE_PATH="$volume/.cache/nv-compute"
  mkdir -p "$CUDA_CACHE_PATH"
fi

# Strata's image brings its own Python instead of a system one.
py="$(command -v python3 || echo "${MODLIGHT_STRATA_DIR:-/opt/strata}/terminal/python/bin/python3")"
echo "$MODLIGHT_WATCHDOG_B64" | base64 -d > /tmp/modlight-watchdog.py
"$py" /tmp/modlight-watchdog.py &
log "watchdog started"

if [[ "${MODLIGHT_ENGINE:-vllm}" == "strata" ]]; then
  # Strata: its own start script downloads the model, prepares it once (about as much disk again)
  # and serves it. Everything is an environment variable. It keeps its files under /data.
  export API_KEY="$MODLIGHT_API_KEY" PORT=8000 FAMILY="$MODLIGHT_STRATA_FAMILY" MODEL="$MODLIGHT_QUANT"
  export CONTEXT="$MODLIGHT_MAX_LEN" PARALLEL="${MODLIGHT_PARALLEL:-1}" DRAFTING="${MODLIGHT_STRATA_DRAFTING:-mtp}" VISION=off
  # Strata gives a model ten minutes to load and has no setting for it. On a kept disk, which is a
  # network drive, that can be too short (H100 in AP-JP-1, 2027-01-02). It stops its engine then, and
  # started again it goes on with what is already in memory. Any other failure ends the start. A
  # script of its own, so that the watchdog sees one process throughout.
  cat > /tmp/modlight-strata.sh <<'STRATA'
log=/tmp/modlight-engine.log
for try in 1 2 3; do
  "${MODLIGHT_STRATA_DIR:-/opt/strata}/entrypoint.sh" "$@"
  code=$?
  [[ "$code" == 6 && "$try" -lt 3 ]] || break
  sleep 2  # the log is written by a process of its own
  [[ "$(grep -c "did not finish loading in time" "$log")" -ge "$try" ]] || break
  echo "[modlight] Strata ran out of time while loading, starting it again ($((try + 1)) of 3)"
done
exit "$code"
STRATA
  args=(/tmp/modlight-strata.sh run)
  # The pod's RunPod key is for the watchdog alone.
  engine=(env -u RUNPOD_API_KEY bash)
  engine_name="Strata"
  model_label="$FAMILY:$MODEL"
elif [[ "${MODLIGHT_ENGINE:-vllm}" == "basalt" ]]; then
  # Basalt publishes no image, so its pinned release is unpacked into a stock
  # image that has the CUDA 13 libraries and Python. Every step writes to the engine log.
  cat > /tmp/modlight-basalt.sh <<'BASALT'
set -euo pipefail
home="${MODLIGHT_BASALT_DIR:-/opt/basalt}" data="${MODLIGHT_BASALT_DATA:-/data}"
export HOME="$data/basalt-home" HF_HOME="$data/hf" HF_HUB_DISABLE_PROGRESS_BARS=1 PYTHONUNBUFFERED=1
export UV_PYTHON_PREFERENCE=only-system UV_PYTHON_DOWNLOADS=never UV_CACHE_DIR="$data/uv"
mkdir -p "$home" "$HOME" "$data/models"
echo "[basalt] downloading the engine"
curl -fsSL --retry 5 -o /tmp/basalt.tar.gz "$MODLIGHT_BASALT_URL"
echo "$MODLIGHT_BASALT_SHA256  /tmp/basalt.tar.gz" | sha256sum -c -
tar xzf /tmp/basalt.tar.gz -C "$home" --strip-components=1
python3 -m pip install --quiet --root-user-action=ignore --break-system-packages "uv==$MODLIGHT_UV_VERSION"
(cd "$home" && uv sync --frozen --no-dev --quiet)
"$home/bin/basalt" doctor || echo "[basalt] doctor reported a problem"
echo "[basalt] downloading $MODLIGHT_BASALT_FILE"
(while sleep 15; do echo "[basalt] $(du -sm "$data/models" | cut -f1) MB on disk"; done) & ticker=$!
trap 'kill "$ticker" 2>/dev/null || true' EXIT
uv tool run --from "huggingface-hub==$MODLIGHT_HF_VERSION" hf download "$MODLIGHT_BASALT_REPO" "$MODLIGHT_BASALT_FILE" \
  --revision "$MODLIGHT_BASALT_REVISION" --local-dir "$data/models"
kill "$ticker"
python3 - "$data/models/$MODLIGHT_BASALT_FILE" > "$data/basalt_config.json" <<'PY'
import json, os, sys
print(json.dumps({"version": 2,
  "models": [{"model": sys.argv[1], "alias": os.environ["MODLIGHT_SERVED_NAME"], "gpu": 0, "kv": "int8", "ple-io": "ram",
              "max-context": int(os.environ["MODLIGHT_MAX_LEN"]), "max-running": int(os.environ.get("MODLIGHT_PARALLEL", "1"))}],
  # RunPod's proxy passes its own host name on; every request needs the key.
  "server": {"host": "0.0.0.0", "port": 8000, "allowed-host": ["*"]}}))
PY
(umask 077; printf '%s\n' "$MODLIGHT_API_KEY" > /tmp/modlight-basalt.key)
"$home/bin/basalt" config check "$data/basalt_config.json"
echo "[basalt] starting the server"
exec env -u HF_TOKEN "$home/bin/basalt" serve --config "$data/basalt_config.json" --api-key-file /tmp/modlight-basalt.key
BASALT
  args=(/tmp/modlight-basalt.sh)
  engine=(env -u RUNPOD_API_KEY bash)
  engine_name="Basalt"
  model_label="$MODLIGHT_BASALT_REPO/$MODLIGHT_BASALT_FILE"
elif [[ "${MODLIGHT_ENGINE:-vllm}" == "llamacpp" ]]; then
  # llama.cpp for GGUF: downloads the chosen quantisation itself (-hf repo:quant, shards included).
  server=/app/llama-server
  [[ -x "$server" ]] || server="$(command -v llama-server)"
  parallel="${MODLIGHT_PARALLEL:-1}"
  args=(
    -hf "$MODLIGHT_MODEL:$MODLIGHT_QUANT"
    --host 0.0.0.0
    --port 8000
    --api-key "$MODLIGHT_API_KEY"
    --alias "$MODLIGHT_SERVED_NAME"
    -ngl all
    --jinja
    -np "$parallel"
    --no-mmproj
    --metrics
  )
  # The context is shared by the parallel slots, so each request gets the full window.
  [[ -n "${MODLIGHT_MAX_LEN:-}" ]] && args+=(-c "$((MODLIGHT_MAX_LEN * parallel))")
  # Several cards: layers are split across them.
  [[ "${MODLIGHT_TP:-1}" -gt 1 ]] && args+=(-sm layer)
  engine=("$server")
  engine_name="llama.cpp"
  model_label="$MODLIGHT_MODEL:$MODLIGHT_QUANT"
else
  args=(
    "$MODLIGHT_MODEL"
    --host 0.0.0.0
    --port 8000
    --api-key "$MODLIGHT_API_KEY"
    --served-model-name "$MODLIGHT_SERVED_NAME"
    --gpu-memory-utilization "${MODLIGHT_GPU_UTILIZATION:-0.94}"
  )
  [[ -n "${MODLIGHT_MAX_LEN:-}" ]] && args+=(--max-model-len "$MODLIGHT_MAX_LEN")
  # Hybrid-attention models need one recurrent cache block per concurrent sequence; vLLM's default
  # of 256 does not fit beside large weights and the engine refuses to start.
  [[ -n "${MODLIGHT_MAX_SEQS:-}" ]] && args+=(--max-num-seqs "$MODLIGHT_MAX_SEQS")
  # Several cards: split the model across them.
  [[ "${MODLIGHT_TP:-1}" -gt 1 ]] && args+=(--tensor-parallel-size "$MODLIGHT_TP")
  [[ -n "${MODLIGHT_TOOL_PARSER:-}" ]] && args+=(--enable-auto-tool-choice --tool-call-parser "$MODLIGHT_TOOL_PARSER")
  [[ -n "${MODLIGHT_REASONING_PARSER:-}" ]] && args+=(--reasoning-parser "$MODLIGHT_REASONING_PARSER")
  # An image-and-text model whose repository lacks the image processor (common in quantised
  # re-uploads) makes vLLM fail with "Can't load image processor". Serve its text part instead.
  text_only="${MODLIGHT_TEXT_ONLY:-$(python3 /tmp/modlight-watchdog.py text-only-check "$MODLIGHT_MODEL" 2>/dev/null || echo 0)}"
  if [[ "$text_only" == "1" ]]; then
    args+=(--language-model-only)
    log "no image processor in $MODLIGHT_MODEL: serving text only"
  fi
  engine=(vllm serve)
  engine_name="vLLM"
  model_label="$MODLIGHT_MODEL"
fi

engine_log=/tmp/modlight-engine.log

# The watchdog stops the pod after its grace period; keep the container alive until then.
ended() {
  echo "$1" > /tmp/modlight-engine.exit
  sleep 900
}

# Some hosts start a pod without handing over the card (community A100 SXM, 2027-01-02: "system not
# yet initialized"). vLLM exits then, but llama.cpp goes on, downloads the model and computes on the
# processor while the pod bills. So CUDA is asked first, for about a minute, because a host may
# still be getting ready. Every try is a process of its own: CUDA keeps a failed cuInit.
# Only an error from CUDA itself ends the start. Without libcuda.so.1, or when asking fails in any
# other way, the engine starts and sees for itself. One usable card is enough; whether several are
# there is for the engine to say.
gpu_check() {
  "$py" -I - 2>/dev/null <<'PY'
import ctypes, os, signal
signal.alarm(60)  # a cuInit that hangs is no answer
try:
    cuda = ctypes.CDLL(os.environ.get("MODLIGHT_CUDA_LIBRARY", "libcuda.so.1"))  # overridable for tests only
except OSError:
    print("skipped, no libcuda.so.1")
    raise SystemExit
def check(call, code):
    if code:
        text = ctypes.c_char_p()
        cuda.cuGetErrorString(code, ctypes.byref(text))
        print(f"bad {call}: {(text.value or b'unknown error').decode()} ({code})")
        raise SystemExit
count = ctypes.c_int(0)
check("cuInit", cuda.cuInit(0))
check("cuDeviceGetCount", cuda.cuDeviceGetCount(ctypes.byref(count)))
print(f"ok {count.value}" if count.value else "bad cuDeviceGetCount: 0 cards")
PY
}
for try in 1 2 3 4 5 6 7; do
  gpu="$(gpu_check)"
  [[ "$gpu" == bad* ]] || break
  [[ "$try" == 1 ]] && log "the card is not usable yet, trying again for a minute" 2>&1 | tee -a "$engine_log" >&2
  [[ "$try" == 7 ]] || sleep 10
done
if [[ "$gpu" == bad* ]]; then
  log "no CUDA-capable device usable on this host, engine not started (${gpu#bad })" 2>&1 | tee -a "$engine_log" >&2
  ended 1
  exit 1
fi

log "GPU check: ${gpu:-no answer}" 2>&1 | tee -a "$engine_log" >&2
# Memory another tenant's process still holds is missing here; Basalt and Strata then quietly move
# part of the model to RAM and are slower.
nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | while IFS=', ' read -r used total; do
  [[ "$used" =~ ^[0-9]+$ && "$used" -gt 2048 ]] && log "the card is already in use: $used of $total MiB taken before the engine starts"
done 2>&1 | tee -a "$engine_log" >&2

log "starting $engine_name for $model_label as $MODLIGHT_SERVED_NAME" 2>&1 | tee -a "$engine_log" >&2
# shellcheck disable=SC2086 # extra args are intentionally word-split
"${engine[@]}" "${args[@]}" ${MODLIGHT_EXTRA_ARGS:-} > >(tee -a "$engine_log") 2>&1 &
echo $! > /tmp/modlight-engine.pid
wait "$(cat /tmp/modlight-engine.pid)"
code=$?
# Strata's server writes to files of its own; its last lines say why it ended.
if [[ "${MODLIGHT_ENGINE:-}" == "strata" ]]; then
  for file in "${MODLIGHT_STRATA_DATA:-/data}"/install/*.log; do
    [[ -f "$file" ]] && { echo "--- $file"; tail -n 60 "$file"; } >> "$engine_log"
  done
fi
if [[ "${MODLIGHT_ENGINE:-}" == "basalt" ]]; then
  for file in "${MODLIGHT_BASALT_DATA:-/data}"/basalt-home/.cache/basalt/*/engine.log; do
    [[ -f "$file" ]] && { echo "--- $file"; tail -n 60 "$file"; } >> "$engine_log"
  done
fi
log "engine exited with $code" 2>&1 | tee -a "$engine_log" >&2
ended "$code"
