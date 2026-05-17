#!/usr/bin/env bash
set -eo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

CONDA_ENV_NAME="${CONDA_ENV_NAME:-realsense-arm}"
RIGHT_SERIAL_NO="${RIGHT_SERIAL_NO:-260322277878}"
LEFT_SERIAL_NO="${LEFT_SERIAL_NO:-260322272494}"
CAMERA_START_DELAY_SEC="${CAMERA_START_DELAY_SEC:-1}"
ALLOW_MULTIPLE_PUBLISHERS="${ALLOW_MULTIPLE_PUBLISHERS:-false}"
RGB_TRANSPORT="${RGB_TRANSPORT:-h265_udp}"
DEPTH_TRANSPORT="${DEPTH_TRANSPORT:-none}"
RGB_JPEG_QUALITY="${RGB_JPEG_QUALITY:-80}"
DEPTH_PNG_COMPRESSION="${DEPTH_PNG_COMPRESSION:-3}"
H265_HOST="${H265_HOST:-10.0.1.2}"
RIGHT_H265_PORT="${RIGHT_H265_PORT:-5600}"
LEFT_H265_PORT="${LEFT_H265_PORT:-5602}"
H265_BITRATE_KBPS="${H265_BITRATE_KBPS:-2500}"
H265_KEYFRAME_INTERVAL="${H265_KEYFRAME_INTERVAL:-30}"
H265_ENCODER="${H265_ENCODER:-x265enc}"
H265_BACKEND="${H265_BACKEND:-auto}"

if [[ -z "$RIGHT_SERIAL_NO" && -z "$LEFT_SERIAL_NO" ]]; then
  echo "[start_publishers_dual] 请至少设置一个序列号：RIGHT_SERIAL_NO 或 LEFT_SERIAL_NO"
  echo "例如: RIGHT_SERIAL_NO=123 LEFT_SERIAL_NO=456 bash scripts/start_publishers_dual.sh"
  exit 1
fi

if command -v conda >/dev/null 2>&1; then
  # shellcheck disable=SC1091
  source "$(conda info --base)/etc/profile.d/conda.sh"
  conda activate "$CONDA_ENV_NAME" || true
elif [ -f "$HOME/miniconda3/etc/profile.d/conda.sh" ]; then
  # shellcheck disable=SC1091
  source "$HOME/miniconda3/etc/profile.d/conda.sh"
  conda activate "$CONDA_ENV_NAME" || true
fi

# shellcheck disable=SC1091
source /opt/ros/humble/setup.bash

PYTHON_BIN="/usr/bin/python3"
if [ -n "${CONDA_PREFIX:-}" ] && [ -x "${CONDA_PREFIX}/bin/python" ]; then
  PYTHON_BIN="${CONDA_PREFIX}/bin/python"
fi

if [[ "$ALLOW_MULTIPLE_PUBLISHERS" != "true" ]] && pgrep -af "realsense_camera.py" >/dev/null 2>&1; then
  echo "[start_publishers_dual] 检测到已有 realsense_camera.py 发布进程，避免重复占用相机，已退出。"
  echo "[start_publishers_dual] 若是 systemd 自启服务占用，请先执行：sudo systemctl stop realsense_publisher_delayed.service"
  echo "[start_publishers_dual] 确认进程：pgrep -af realsense_camera.py"
  exit 1
fi

PIDS=()
cleanup() {
  for p in "${PIDS[@]:-}"; do
    kill "$p" 2>/dev/null || true
  done
}
trap cleanup EXIT INT TERM

run_camera() {
  local serial="$1"
  local prefix="$2"
  local node_name="$3"
  local h265_port="$4"

  local rgb_topic="$prefix/rgb/image_compressed"
  local rgb_raw_topic="$prefix/rgb/image_raw"
  local depth_topic="$prefix/depth/image_raw"
  local depth_compressed_topic="$prefix/depth/image_compressed"
  local serial_arg=()
  if [[ -n "$serial" ]]; then
    serial_arg=(-p "serial_no:='$serial'")
  fi

  "$PYTHON_BIN" "$PROJECT_DIR/realsense_camera.py" --ros-args \
    -r __node:="$node_name" \
    "${serial_arg[@]}" \
    -p show_preview:=false \
    -p width:=640 -p height:=480 -p fps:=30 \
    -p rgb_transport:="$RGB_TRANSPORT" \
    -p depth_transport:="$DEPTH_TRANSPORT" \
    -p rgb_jpeg_quality:="$RGB_JPEG_QUALITY" \
    -p depth_png_compression:="$DEPTH_PNG_COMPRESSION" \
    -p h265_host:="$H265_HOST" \
    -p h265_port:="$h265_port" \
    -p h265_bitrate_kbps:="$H265_BITRATE_KBPS" \
    -p h265_keyframe_interval:="$H265_KEYFRAME_INTERVAL" \
    -p h265_encoder:="$H265_ENCODER" \
    -p h265_backend:="$H265_BACKEND" \
    -p rgb_topic:="$rgb_raw_topic" \
    -p rgb_compressed_topic:="$rgb_topic" \
    -p depth_topic:="$depth_topic" \
    -p depth_compressed_topic:="$depth_compressed_topic"
}

if [[ -n "$RIGHT_SERIAL_NO" ]]; then
  run_camera "$RIGHT_SERIAL_NO" "right" "d405_right_publisher" "$RIGHT_H265_PORT" &
  PIDS+=("$!")
  echo "[start_publishers_dual] right camera started, pid=${PIDS[-1]}"
fi

if [[ -n "$LEFT_SERIAL_NO" ]]; then
  if [[ "${#PIDS[@]}" -gt 0 && "$CAMERA_START_DELAY_SEC" != "0" ]]; then
    sleep "$CAMERA_START_DELAY_SEC"
  fi
  run_camera "$LEFT_SERIAL_NO" "left" "d405_left_publisher" "$LEFT_H265_PORT" &
  PIDS+=("$!")
  echo "[start_publishers_dual] left camera started, pid=${PIDS[-1]}"
fi

wait
