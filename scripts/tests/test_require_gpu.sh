#!/bin/bash
# Tests for scripts/box/require-gpu (the GPU check before llama-server starts).
# Run: /bin/bash scripts/tests/test_require_gpu.sh

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
repo_root=$(CDPATH= cd -- "$here/../.." && pwd) || exit 1
. "$here/lib.sh"
trap cleanup_fakes EXIT

CHECK="$repo_root/scripts/box/require-gpu"

# Fake llama-server: shows a GPU from call number $GPU_FROM_CALL on (0 = never).
# Like the real one, it exits 0 either way. Fake sleep: logs, returns at once.
gpu_setup() {
  setup_fakes || exit 1
  SERVER="$FAKE_DIR/llama-server"
  export GPU_FROM_CALL="$1"
  cat > "$SERVER" <<'FAKE'
#!/bin/bash
printf '%s\n' "llama-server $*" >> "$FAKE_LOG"
n=$(grep -c '^llama-server' "$FAKE_LOG")
if [ "$GPU_FROM_CALL" -gt 0 ] && [ "$n" -ge "$GPU_FROM_CALL" ]; then
  printf 'Available devices:\n  CUDA0: NVIDIA GeForce RTX 4090 (24079 MiB, 771 MiB free)\n'
else
  echo "E ggml_cuda_init: failed to initialize CUDA: no CUDA-capable device is detected" >&2
  printf 'Available devices:\n  (none)\n'
fi
FAKE
  printf '#!/bin/bash\nprintf "%%s\\n" "sleep $*" >> "$FAKE_LOG"\n' > "$FAKE_BIN/sleep"
  chmod 755 "$SERVER" "$FAKE_BIN/sleep"
}

calls() {
  grep -c "^$1" "$FAKE_LOG"
}

test_gpu_present() {
  gpu_setup 1
  run_cmd "$CHECK" "$SERVER"
  assert_eq 0 "$RC" "gpu: exit 0"
  assert_contains "$OUT" "RTX 4090" "gpu: names the GPU"
  assert_contains "$(cat "$FAKE_LOG")" "llama-server --list-devices" "gpu: only lists devices"
  assert_eq 0 "$(calls sleep)" "gpu: no waiting"
}

# The regression: the real llama-server exits 0 with no GPU.
test_no_gpu_fails() {
  gpu_setup 0
  run_cmd "$CHECK" "$SERVER"
  assert_eq 1 "$RC" "no gpu: exit 1"
  assert_contains "$ERR" "no usable NVIDIA GPU" "no gpu: says why"
  assert_contains "$ERR" "failed to initialize CUDA" "no gpu: shows llama-server's own error"
  assert_eq 10 "$(calls llama-server)" "no gpu: gives up after 10 tries"
}

test_waits_for_driver() {
  gpu_setup 3
  run_cmd "$CHECK" "$SERVER"
  assert_eq 0 "$RC" "late driver: exit 0"
  assert_eq 2 "$(calls sleep)" "late driver: waited twice"
}

test_usage_errors() {
  gpu_setup 1
  run_cmd "$CHECK"
  assert_eq 2 "$RC" "no argument: exit 2"
  run_cmd "$CHECK" "$FAKE_DIR/missing"
  assert_eq 2 "$RC" "missing binary: exit 2"
  assert_contains "$ERR" "usage:" "missing binary: prints usage"
}

run_tests \
  test_gpu_present \
  test_no_gpu_fails \
  test_waits_for_driver \
  test_usage_errors
