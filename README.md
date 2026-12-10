# k8s-gha-lab

[![CI/CD - hello-lab](https://github.com/markculbersonus/k8s-gha-lab/actions/workflows/ci-cd.yml/badge.svg?branch=main)](https://github.com/markculbersonus/k8s-gha-lab/actions/workflows/ci-cd.yml)

A small, end-to-end CI/CD lab: a Python web app is tested, packaged as a Docker image, and deployed
to a real Kubernetes cluster by GitHub Actions on every push. Then it gets broken on purpose, four
different ways, to practice Kubernetes troubleshooting.

![Architecture](docs/architecture.svg)

## Why this exists

Most CI/CD demos stop at "the build passed." This one goes further: every run stands up a
throwaway Kubernetes cluster (kind) inside the GitHub-hosted runner, deploys to it, gates on
`kubectl rollout status`, runs a smoke test, and collects diagnostics automatically when anything
fails. The `break/*` branches turn it into a repeatable troubleshooting exercise.

## What's in the repo

| Path | What it is |
|---|---|
| `app/` | Flask app (`/` returns name + version, `/healthz` for probes), pytest tests, Dockerfile |
| `k8s/deployment.yaml` | Deployment (2 replicas, readiness + liveness probes, CPU/memory requests and limits) and a ClusterIP Service |
| `.github/workflows/ci-cd.yml` | The pipeline |
| `scripts/local-up.sh` | Runs the same flow on your own machine with kind |
| `scripts/break.sh` | Injects Kubernetes failures into the local cluster |
| `jenkins/Jenkinsfile` | The same pipeline as a declarative Jenkinsfile (Groovy), for comparison |
| `docs/architecture.svg` | The diagram above |
| `screenshots/` | Real terminal output from a hands-on troubleshooting session |

## The pipeline

| Job / step | Purpose |
|---|---|
| **Unit tests** | `actions/setup-python` with pip cache, then `pytest` |
| **Build image** | `docker build -t hello-lab:<run_number>`, so every image traces back to a run |
| **Create kind cluster** | `helm/kind-action` creates a disposable Kubernetes cluster in the runner |
| **Load image** | `kind load docker-image`, no registry or credentials needed |
| **Deploy** | `kubectl apply`, then `kubectl rollout status --timeout=90s` as the quality gate |
| **Smoke test** | A one-off curl pod calls the Service from inside the cluster |
| **Debug info** | `if: failure()`: pods, `describe`, `logs --previous`, sorted events, in collapsible log groups |

Other details: `needs:` orders the jobs, `concurrency` cancels superseded runs per branch,
`permissions: contents: read` keeps the token least-privilege, and `workflow_dispatch` allows
manual runs.

## Run it locally

Requirements: Docker, [kind](https://kind.sigs.k8s.io/), kubectl.

```bash
scripts/local-up.sh            # create cluster, build, load, deploy, smoke test
kubectl get pods -l app=hello-lab
kubectl port-forward svc/hello-lab 8081:80   # then: curl localhost:8081
```

Tear down with `kind delete cluster --name lab`.

## Break/fix scenarios

**In CI:** each `break/*` branch carries one defect. Open its failed run in the Actions tab, read the
**Debug info** step, find the cause, then fix it on the branch and watch the run go green.

**Locally:** `scripts/break.sh 1|2|4`, diagnose with kubectl, then `scripts/break.sh reset`.

| # | Branch | Symptom | Where the clue is |
|---|---|---|---|
| 1 | `break/1-crashloop` | `CrashLoopBackOff`, rollout times out | <details><summary>answer</summary>Container command is `python ap.py`. `kubectl logs --previous` shows `can't open file '/app/ap.py'`.</details> |
| 2 | `break/2-bad-image-tag` | `ErrImagePull` / `ImagePullBackOff` | <details><summary>answer</summary>Image `hello-lab:v2-final` was never built. The pull failure is in the `kubectl describe pod` Events.</details> |
| 3 | `break/3-failing-test` | Unit tests job fails, deploy job skipped | <details><summary>answer</summary>`app.py` returns `hello-lap`. pytest shows the failing assertion. The broken build never reaches the cluster.</details> |
| 4 | `break/4-bad-readiness` | Pods `Running` but `0/1` Ready, rollout times out | <details><summary>answer</summary>Readiness probe points at `/health`, but the app serves `/healthz`. Events show `Readiness probe failed: HTTP probe failed with statuscode: 404`.</details> |

In scenarios 1, 2 and 4 the old pods keep serving traffic the whole time. The rolling update
won't retire healthy pods until the new ones pass readiness.

## Troubleshooting walkthrough (real output)

Scenario 1 (`CrashLoopBackOff`), diagnosed by hand on a local kind cluster.

**1. Spot the problem.** The new pod is in `CrashLoopBackOff` with 12 restarts. The two pods from the previous ReplicaSet are still `1/1 Running`, so the rolling update kept the service up.

![kubectl get pods showing CrashLoopBackOff](screenshots/01-get-pods-crashloopbackoff.png)

**2. Describe the pod.** `Command: python ap.py` (typo for `app.py`), `Last State: Terminated, Exit Code: 2`, and repeated `BackOff` events. Exit code 2 is Python failing to open the script, so this is a config error, not a resource or probe problem.

![kubectl describe pod showing the bad command and exit code 2](screenshots/02-describe-pod-command-exitcode.png)

**3. Confirm with the event timeline.** Events sorted by time show the container starting, failing and backing off over and over.

![kubectl get events sorted by timestamp showing BackOff](screenshots/03-get-events-backoff.png)

**4. Fix and verify.** After restoring the correct command, the broken ReplicaSet is gone and only the two healthy pods remain, with 0 restarts.

![kubectl get pods after the fix showing 2 healthy pods](screenshots/04-get-pods-after-fix.png)

## Troubleshooting ladder

1. `kubectl get pods`: what state is each pod in (Pending, CrashLoopBackOff, ImagePullBackOff, 0/1 Ready)?
2. `kubectl describe pod <name>`: the **Events** section (pull errors, probe failures, OOMKilled, scheduling).
3. `kubectl logs <name> --previous`: the output of the last crashed container.
4. `kubectl get events --sort-by=.lastTimestamp`: the cluster-wide timeline.
5. `kubectl rollout undo deployment/hello-lab`: restore service first, then fix forward.

## Jenkins vs GitHub Actions

The same pipeline is in [`jenkins/Jenkinsfile`](jenkins/Jenkinsfile) (declarative Groovy), so the two
can be compared side by side.

| | Jenkins | GitHub Actions |
|---|---|---|
| Pipeline definition | `Jenkinsfile` (Groovy, declarative or scripted) | `.github/workflows/*.yml` (YAML) |
| Hosting | Self-managed controller + agents (patching, plugins, backups) | GitHub-hosted or self-hosted runners |
| Structure | `pipeline → stages → stage → steps` | `workflow → jobs → steps` |
| Execution target | `agent any`, `agent { label '...' }`, `agent { kubernetes {...} }` | `runs-on:` labels |
| Ordering | Stages are sequential; `parallel {}` to fan out | Jobs are parallel; `needs:` to order |
| Reuse | Shared Libraries (`@Library`, `vars/*.groovy`) | Reusable workflows, composite actions |
| Secrets | Credentials store + `withCredentials {}` | Repo/org/environment secrets, OIDC federation |
| Failure handling | `post { failure { ... } }` | `if: failure()` |
| Extensions | Plugins | Marketplace actions |

## Skills demonstrated

GitHub Actions · Docker · Kubernetes (Deployments, Services, probes, resource limits, rolling
updates) · kind · kubectl troubleshooting · Python/Flask + pytest · Bash · Jenkins declarative
pipeline syntax
