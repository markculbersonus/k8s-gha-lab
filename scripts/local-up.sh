#!/usr/bin/env bash
# Run the whole lab locally: kind cluster -> build -> load -> deploy -> smoke test.
# Needs: Docker, kind, kubectl.
set -euo pipefail
cd "$(dirname "$0")/.."
CLUSTER=lab
TAG=${1:-local}

kind get clusters | grep -qx "$CLUSTER" || kind create cluster --name "$CLUSTER"
kubectl config use-context "kind-$CLUSTER" >/dev/null

docker build -t "hello-lab:$TAG" app
kind load docker-image "hello-lab:$TAG" --name "$CLUSTER"

sed "s/IMAGE_TAG/$TAG/g" k8s/deployment.yaml | kubectl apply -f -
kubectl rollout status deployment/hello-lab --timeout=90s

kubectl run smoke --rm -i --restart=Never --image=curlimages/curl -- curl -sf http://hello-lab
echo; echo "Deployed hello-lab:$TAG. Try: kubectl get pods -l app=hello-lab"
