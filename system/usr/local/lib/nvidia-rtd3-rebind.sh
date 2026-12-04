#!/bin/bash
set -euo pipefail

gpu="0000:01:00.0"
audio="0000:01:00.1"
power_file="/proc/driver/nvidia/gpus/$gpu/power"

# Linux 7.3+ starts kthreads in empty nullfs, causing NVIDIA's async module-init
# probe kthread to fail filp_open(/sys/bus/pci/devices/.../config) and mark RTD3
# "Not supported". Rebinding synchronously from process context restores fine-grained RTD3.
# Becomes a no-op once upstream fixes the driver.
if [[ -r $power_file ]] && ! grep -q "Runtime D3 status:.*Enabled" "$power_file"; then
  if [[ -w /sys/bus/pci/drivers/nvidia/unbind && -w /sys/bus/pci/drivers/nvidia/bind ]]; then
    printf '%s' "$gpu" > /sys/bus/pci/drivers/nvidia/unbind
    printf '%s' "$gpu" > /sys/bus/pci/drivers/nvidia/bind
  fi
fi

for dev in "$gpu" "$audio"; do
  [[ -w /sys/bus/pci/devices/$dev/power/control ]] && printf 'auto' > "/sys/bus/pci/devices/$dev/power/control"
done
