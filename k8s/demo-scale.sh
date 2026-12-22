#!/usr/bin/env bash
# Demo of KEDA scaling:
#   1. publishes messages to RabbitMQ  -> queue-worker scales 0 -> N, flask-app scales up
#   2. generates CPU load on flask-app -> flask-app scales up by CPU
#   3. when the queue is empty / load stops -> everything scales back down
set -euo pipefail
MESSAGES=${MESSAGES:-300}

kubectl -n demo get deployment flask-app >/dev/null 2>&1 || {
  echo "ERROR: flask-app is not deployed - run ./setup-cluster.sh first" >&2; exit 1; }
kubectl -n demo rollout status deployment/flask-app --timeout=120s

echo "==> Port-forward the Flask service to localhost:5000"
kubectl -n demo port-forward svc/flask-app 5000:80 >/tmp/port-forward.log 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true; kubectl -n demo delete pod load-generator --ignore-not-found >/dev/null' EXIT
for i in $(seq 1 20); do
  curl -s -o /dev/null http://localhost:5000/health && break
  sleep 1
done

echo "==> Publish $MESSAGES messages to the 'tasks' queue"
curl -sS --fail "http://localhost:5000/publish?count=$MESSAGES" || {
  echo "ERROR: publish failed. Port-forward log:" >&2; cat /tmp/port-forward.log >&2; exit 1; }
echo

echo "==> Start CPU load on the Flask app (from inside the cluster)"
kubectl -n demo run load-generator --image=busybox:1.37 --restart=Never -- \
  /bin/sh -c 'while true; do wget -q -O- "http://flask-app/cpu?ms=300" >/dev/null; done' >/dev/null

echo "==> Watching for 3 minutes (Ctrl+C to stop). Load stops after 90s."
for i in $(seq 1 36); do
  if [[ $i -eq 18 ]]; then
    echo "--- stopping CPU load ---"
    kubectl -n demo delete pod load-generator --ignore-not-found --wait=false >/dev/null
  fi
  clear 2>/dev/null || true
  echo "t=$((i*5))s"
  kubectl -n demo get deploy flask-app queue-worker
  echo
  kubectl -n demo get hpa
  echo
  QUEUE=$(kubectl -n demo exec deploy/rabbitmq -- rabbitmqctl list_queues -q name messages 2>/dev/null | awk '$1=="tasks"{print $2}')
  echo "messages waiting in 'tasks' queue: ${QUEUE:-?}"
  sleep 5
done

