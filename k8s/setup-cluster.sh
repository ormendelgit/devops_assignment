#!/usr/bin/env bash
# Installs metrics-server + KEDA and deploys everything.
#
#   Existing cluster (e.g. kubeadm on EC2), uses the current kubectl context:
#     USE_KIND=0 DOCKERHUB_USER=myuser ./setup-cluster.sh
#
#   Local kind cluster:
#     DOCKERHUB_USER=myuser ./setup-cluster.sh      # images Jenkins pushed
#     LOCAL_IMAGES=1        ./setup-cluster.sh      # build the image locally instead
#
# Needs: kubectl (+ docker and kind when USE_KIND=1)
set -euo pipefail
cd "$(dirname "$0")"

USE_KIND=${USE_KIND:-1}
CLUSTER_NAME=${CLUSTER_NAME:-assignment}
KEDA_VERSION=${KEDA_VERSION:-2.21.2}
METRICS_SERVER_VERSION=${METRICS_SERVER_VERSION:-v0.9.2}
DOCKERHUB_USER=${DOCKERHUB_USER:-local}

if [[ "$USE_KIND" == "1" ]]; then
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
else
  echo "==> 1. Using the existing cluster: $(kubectl config current-context)"
  if [[ "$DOCKERHUB_USER" == "local" ]]; then
    echo "ERROR: set DOCKERHUB_USER - the nodes pull the image from Docker Hub" >&2
    exit 1
  fi
  kubectl get nodes
fi

echo "==> 2. Install metrics-server (needed by the KEDA CPU trigger)"
if kubectl -n kube-system get deployment metrics-server >/dev/null 2>&1; then
  echo "metrics-server already installed, skipping"
else
  kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSION}/components.yaml"
  # kind and kubeadm kubelets use self-signed serving certs
  kubectl -n kube-system patch deployment metrics-server --type=json \
    -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
fi
kubectl -n kube-system rollout status deployment/metrics-server --timeout=180s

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