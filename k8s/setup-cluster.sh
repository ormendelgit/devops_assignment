#!/usr/bin/env bash
# Creates a local Kubernetes cluster (kind) and deploys everything.
#
#   DOCKERHUB_USER=myuser ./setup-cluster.sh       # use the images Jenkins pushed
#   LOCAL_IMAGES=1        ./setup-cluster.sh       # build the image locally instead
#
# Needs: docker, kind, kubectl
set -euo pipefail
cd "$(dirname "$0")"

CLUSTER_NAME=${CLUSTER_NAME:-assignment}
KEDA_VERSION=${KEDA_VERSION:-2.21.2}
METRICS_SERVER_VERSION=${METRICS_SERVER_VERSION:-v0.9.2}
DOCKERHUB_USER=${DOCKERHUB_USER:-local}

echo "==> 1. Create the kind cluster"
if ! kind get clusters | grep -qx "$CLUSTER_NAME"; then
  kind create cluster --name "$CLUSTER_NAME" --config kind-cluster.yaml
fi
kubectl config use-context "kind-$CLUSTER_NAME"

if [[ "${LOCAL_IMAGES:-0}" == "1" ]]; then
  echo "==> Build the app image locally and load it into kind"
  docker build -t "$DOCKERHUB_USER/flask-docker-app:latest" ../app
  kind load docker-image "$DOCKERHUB_USER/flask-docker-app:latest" --name "$CLUSTER_NAME"
fi

echo "==> 2. Install metrics-server (needed by the KEDA CPU trigger)"
kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSION}/components.yaml"
# kind's kubelets use self-signed certs
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' || true

echo "==> 3. Install KEDA ${KEDA_VERSION}"
kubectl apply --server-side -f "https://github.com/kedacore/keda/releases/download/v${KEDA_VERSION}/keda-${KEDA_VERSION}.yaml"
kubectl -n keda rollout status deployment/keda-operator --timeout=300s
kubectl -n keda rollout status deployment/keda-operator-metrics-apiserver --timeout=300s
kubectl -n keda rollout status deployment/keda-admission-webhooks --timeout=300s

echo "==> 4. Deploy RabbitMQ, the Flask app, the worker and the KEDA scalers"
kubectl apply -f 00-namespace.yaml
for f in 01-rabbitmq.yaml 02-flask-app.yaml 03-worker.yaml 04-keda.yaml; do
  sed "s|DOCKERHUB_USER|${DOCKERHUB_USER}|g" "$f" | kubectl apply -f -
done

kubectl -n demo rollout status deployment/rabbitmq --timeout=300s
kubectl -n demo rollout status deployment/flask-app --timeout=300s

echo
kubectl -n demo get pods,scaledobjects,hpa
echo
echo "Done. Now run ./demo-scale.sh to watch KEDA scale up and down."
