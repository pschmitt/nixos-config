#!/usr/bin/env bash
# Monit program check for the GPUs: one status line per card for the check's
# message, then Nagios-style performance data after a "|", which Monarch
# charts (utilisation and memory in %, temperature, power).
#
# Exit codes: 0 ok, 1 a card is at or above 85 °C, 2 nvidia-smi failed.

if ! STATS=$(nvidia-smi \
  --query-gpu=index,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw \
  --format=csv,noheader,nounits 2>&1)
then
  echo "nvidia-smi failed: ${STATS}"
  exit 2
fi

awk -F', *' '
  {
    mem = $4 > 0 ? 100 * $3 / $4 : 0
    status = status (NR > 1 ? " · " : "") \
      sprintf("GPU%d %d%% %.1f/%.0f GiB %d°C %.0f W", $1, $2, $3 / 1024, $4 / 1024, $5, $6)
    perf = perf sprintf(" gpu%d_util=%d%%;;;0;100 gpu%d_mem=%.1f%%;;;0;100 gpu%d_temp=%dC;80;85 gpu%d_power=%.0fW", \
      $1, $2, $1, mem, $1, $5, $1, $6)
    if ($5 >= 85) hot = 1
  }
  END {
    printf "%s |%s\n", status, perf
    exit hot
  }
' <<< "$STATS"
