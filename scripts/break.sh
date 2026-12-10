#!/usr/bin/env bash
# Introduce one Kubernetes failure at a time into the local lab, then diagnose it.
#   scripts/break.sh 1   CrashLoopBackOff (bad container command)
#   scripts/break.sh 2   ImagePullBackOff (image tag that doesn't exist)
#   scripts/break.sh 4   Readiness probe on the wrong path (0/1 Ready)
#   scripts/break.sh reset
# Scenario 3 (failing unit test) lives in CI: see the break/3-failing-test branch.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  1) kubectl patch deploy hello-lab --type=json \
       -p='[{"op":"add","path":"/spec/template/spec/containers/0/command","value":["python","ap.py"]}]' ;;
  2) kubectl set image deploy/hello-lab web=hello-lab:v2-final ;;
  4) kubectl patch deploy hello-lab --type=json \
       -p='[{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/path","value":"/health"}]' ;;
  reset)
     # replace (not apply) so fields added by patch are removed
     TAG=${2:-local}
     sed "s/IMAGE_TAG/$TAG/g" k8s/deployment.yaml | kubectl replace -f -
     kubectl rollout status deployment/hello-lab --timeout=90s ;;
  *) echo "usage: $0 1|2|4|reset [tag]"; exit 1 ;;
esac
