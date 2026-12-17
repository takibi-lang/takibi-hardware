#!/bin/sh
# One frame of the i9's HDMI output from the UVC capture device (#47):
#
#   hdmi_capture.sh OUT.ppm
#
# The device (HDMI_DEVICE, default /dev-host/video0; a MACROSILICON UVC
# dongle) gives YUYV at HDMI_SIZE (default 640x480; 1920x1080 for #48's
# 1080p30, at 5 or 10 frames/s). Its first frames after the signal locks are
# black, so HDMI_FRAMES (default 90) frames are read and the last is kept,
# converted to RGB (binary PPM). The caller must hold the host's fpga-i9
# lease (Takibi's scripts/fpga_i9.sh takes it) and says so with
# FPGA_I9_LEASE_HELD=1: the picture is only meaningful while nobody else
# loads the board.
set -eu
out=${1:?usage: hdmi_capture.sh OUT.ppm}
dev=${HDMI_DEVICE:-/dev-host/video0}
frames=${HDMI_FRAMES:-90}
size=${HDMI_SIZE:-640x480}
case $size in
  *x*) ;;
  *) echo "FAIL hdmi-capture: HDMI_SIZE must be WIDTHxHEIGHT, not $size" >&2; exit 1 ;;
esac
[ "${FPGA_I9_LEASE_HELD:-}" = 1 ] || {
  echo "FAIL hdmi-capture: hold the fpga-i9 lease (Takibi's fpga_i9.sh) and set FPGA_I9_LEASE_HELD=1" >&2
  exit 1
}
[ -e "$dev" ] || { echo "FAIL hdmi-capture: no capture device $dev" >&2; exit 1; }
v4l2-ctl -d "$dev" --set-fmt-video=width=${size%x*},height=${size#*x},pixelformat=YUYV >/dev/null
ffmpeg -loglevel error -nostdin -f v4l2 -input_format yuyv422 -video_size "$size" \
  -i "$dev" -frames:v "$frames" -update 1 -pix_fmt rgb24 -y "$out"
echo "hdmi-capture: $out (last of $frames frames at $size from $dev)"
