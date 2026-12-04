# Strata Idle-GPU NVML Release Patch (RTD3 `D3cold`)

Strata (`~/.local/share/strata/terminal/<version>/serve/`) initializes NVML (`nvmlInit_v2`) in its telemetry sampler and holds `/dev/nvidia*` file descriptors open even after an LLM is unloaded. On hybrid laptops with NVIDIA RTD3 `D3cold`, those open FDs keep the RTX 4060 stuck in `active / D0` (`Video Memory: Active`) and prevent the top-bar `neko.system-monitor` dGPU ring from auto-hiding.

Because Strata self-updates into versioned directories (currently `0.1.70`), reapply the three small edits below after any upstream update that does not yet release NVML on unload:

## 1. `serve/telemetry.py`
- In `_Nvml`:
  - Add `self._lock = threading.Lock()`, `self._inited = False`, `self._cached_name = None`, and `self._index = index`.
  - Split initialization into `resume()` (`nvmlInit_v2` + `nvmlDeviceGetHandleByIndex_v2`) and `_shutdown_locked()` / `suspend()` / `close()` / `__del__()` (`nvmlShutdown()` + clear `self.dev = None`).
  - Keep `ok()` returning `self.lib is not None and (self.dev is not None or self._cached_name is not None)` and cache `self._cached_name` so unloaded UI labels stay intact without waking the GPU.
  - Ensure `read()` calls `self.resume()` when active and short-circuits cleanly if suspended.
- In `Telemetry`:
  - Accept optional `gpu_active=None` callback in `__init__`.
  - Add `suspend_gpu(self)` to call `g.suspend()` across `self.gpus`.
  - In `__init__` and `_sample()`, check `if self.gpu_active is not None and not self.gpu_active(): self.suspend_gpu()` instead of polling NVML while idle.
- In ephemeral `gpu_reader(...)` helpers (e.g., `free_vram_mib`), wrap usage in `try ... finally: g.close()`.

## 2. `serve/server.py`
- Wrap ephemeral `gpu_reader(...)` calls (such as `gpu_vram_mib()`) in `try ... finally: g.close()`.
- Add `_gpu_loaded(self) -> bool` returning whether the main engine or vision worker is currently loaded/alive.
- Pass `gpu_active=self._gpu_loaded` when constructing `Telemetry(...)`.
- Call `self.telemetry.suspend_gpu()` in `unload()` (both after unloading the engine/vision worker and in the `not self.engine.alive()` branch).

## 3. `serve/inkling_kind.py`
- Wrap ephemeral `gpu_reader(...)` calls in `try ... finally: g.close()`.

## Verification

After unloading the active model in Strata (with `strata serve` still running):

```bash
# 1. Confirm zero open NVIDIA file descriptors
lsof /dev/nvidia* 2>/dev/null || echo "0 FDs"

# 2. Confirm RTX 4060 returned to D3cold (do not run nvidia-smi while suspended)
cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status /sys/bus/pci/devices/0000:01:00.0/power_state
cat /proc/driver/nvidia/gpus/0000:01:00.0/power
```

Expected: `0 FDs`, `suspended` / `D3cold`, `Video Memory: Off`, and the 5th GPU ring automatically hides in `neko-shell`.
