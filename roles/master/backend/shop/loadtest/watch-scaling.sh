#!/usr/bin/env bash
# Live view of the shop autoscaling during a load test. Refreshes every few seconds.
#
#   ./watch-scaling.sh               refresh every 5 s
#   ./watch-scaling.sh 10            refresh every 10 s
#   ./watch-scaling.sh 5 scale.csv   also append one CSV row per app per tick
#
# Shows: each HPA (CPU now vs target, replicas now/desired/max), every pod with
# its node + CPU + memory, the 4Gi memory budget for backend+frontend combined
# (by limits and by real usage), and the last scaling events.
set -uo pipefail

NS=online-shop
INTERVAL="${1:-5}"
CSV="${2:-}"
BUDGET_MI=4096
APPS=(online-shop-backend online-shop-frontend)

if [[ -n "$CSV" && ! -f "$CSV" ]]; then
  echo "time,app,replicas,desired,cpu_pct,target_pct,cpu_m,mem_mi" > "$CSV"
fi

# "250m" -> 250 ; "1" -> 1000
to_milli() { awk -v v="$1" 'BEGIN{ if (v ~ /m$/) { sub(/m$/,"",v); print v+0 } else if (v=="" ) print 0; else print v*1000 }'; }
# "500Mi" / "1Gi" / "524288Ki" / "512M" -> MiB
to_mi() {
  awk -v v="$1" 'BEGIN{
    if (v ~ /Ki$/) { sub(/Ki$/,"",v); print v/1024 }
    else if (v ~ /Mi$/) { sub(/Mi$/,"",v); print v+0 }
    else if (v ~ /Gi$/) { sub(/Gi$/,"",v); print v*1024 }
    else if (v ~ /K$/) { sub(/K$/,"",v); print v*1000/1048576 }
    else if (v ~ /M$/) { sub(/M$/,"",v); print v*1000000/1048576 }
    else if (v ~ /G$/) { sub(/G$/,"",v); print v*1000000000/1048576 }
    else if (v=="") print 0; else print v/1048576 }'
}
bar() { # bar <value> <max> <width>
  awk -v v="$1" -v m="$2" -v w="$3" 'BEGIN{ n=(m>0)?int(v/m*w+0.5):0; if(n>w)n=w; s=""; for(i=0;i<n;i++)s=s"#"; for(;i<w;i++)s=s"."; printf "[%s]", s }'
}

while true; do
  NOW="$(date '+%H:%M:%S')"
  TOP="$(kubectl top pods -n "$NS" --no-headers 2>/dev/null)"
  OUT=""
  OUT+="online-shop autoscaling   $NOW   (every ${INTERVAL}s, Ctrl-C to quit)\n\n"
  OUT+="$(printf '%-22s %-16s %-10s %-10s %s' HPA 'CPU now/target' REPLICAS DESIRED/MAX '')\n"

  TOTAL_LIMIT_MI=0
  TOTAL_USE_MI=0
  PODS_BLOCK=""
  for APP in "${APPS[@]}"; do
    read -r CUR TGT REPL DES MAX < <(kubectl get hpa "$APP" -n "$NS" -o \
      jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization} {.spec.metrics[0].resource.target.averageUtilization} {.status.currentReplicas} {.status.desiredReplicas} {.spec.maxReplicas}' 2>/dev/null)
    CUR="${CUR:-?}"
    OUT+="$(printf '%-22s %-16s %-10s %-10s %s' "$APP" "${CUR}% / ${TGT}%" "$REPL" "$DES/$MAX" "$(bar "${REPL:-0}" "${MAX:-6}" 6)")\n"

    APP_CPU=0
    APP_MEM=0
    while read -r POD NODE PHASE LIMIT; do
      [[ -z "$POD" ]] && continue
      read -r _ CPU MEM <<<"$(grep "^$POD " <<<"$TOP")"
      CPU_M=$(to_milli "${CPU:-0m}")
      MEM_MI=$(to_mi "${MEM:-0Mi}")
      LIM_MI=$(to_mi "$LIMIT")
      APP_CPU=$(awk -v a="$APP_CPU" -v b="$CPU_M" 'BEGIN{print a+b}')
      APP_MEM=$(awk -v a="$APP_MEM" -v b="$MEM_MI" 'BEGIN{print a+b}')
      if [[ "$PHASE" == "Running" ]]; then
        TOTAL_LIMIT_MI=$(awk -v a="$TOTAL_LIMIT_MI" -v b="$LIM_MI" 'BEGIN{print a+b}')
      fi
      TOTAL_USE_MI=$(awk -v a="$TOTAL_USE_MI" -v b="$MEM_MI" 'BEGIN{print a+b}')
      PODS_BLOCK+="$(printf '  %-44s %-9s %-9s cpu %6sm %s  mem %5.0fMi %s' "$POD" "$NODE" "$PHASE" "$CPU_M" "$(bar "$CPU_M" 1000 10)" "$MEM_MI" "$(bar "$MEM_MI" 500 10)")\n"
    done < <(kubectl get pods -n "$NS" -l app="$APP" --no-headers -o \
      custom-columns='N:.metadata.name,NODE:.spec.nodeName,P:.status.phase,L:.spec.containers[0].resources.limits.memory' 2>/dev/null)

    if [[ -n "$CSV" ]]; then
      echo "$(date -Iseconds),$APP,$REPL,$DES,$CUR,$TGT,$APP_CPU,$APP_MEM" >> "$CSV"
    fi
  done

  OUT+="\nPODS (bars: share of the 1000m CPU / 500Mi memory limit)\n$PODS_BLOCK"
  OUT+="\nMEMORY BUDGET backend+frontend (cap ${BUDGET_MI}Mi)\n"
  OUT+="$(printf '  limits of running pods  %6.0fMi %s' "$TOTAL_LIMIT_MI" "$(bar "$TOTAL_LIMIT_MI" $BUDGET_MI 30)")\n"
  OUT+="$(printf '  actual usage            %6.0fMi %s' "$TOTAL_USE_MI" "$(bar "$TOTAL_USE_MI" $BUDGET_MI 30)")\n"

  K6="$(kubectl get pods -n "$NS" -l job-name=online-shop-loadtest --no-headers -o custom-columns='N:.metadata.name,P:.status.phase' 2>/dev/null)"
  OUT+="\nk6: ${K6:-not running}\n"

  OUT+="\nLAST SCALING EVENTS\n"
  OUT+="$(kubectl get events -n "$NS" --field-selector reason=SuccessfulRescale \
    --sort-by=.lastTimestamp --no-headers -o custom-columns='T:.lastTimestamp,OBJ:.involvedObject.name,MSG:.message' 2>/dev/null | tail -6 | sed 's/^/  /')\n"

  clear
  printf '%b' "$OUT"
  sleep "$INTERVAL"
done
