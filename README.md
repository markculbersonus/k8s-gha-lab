# k8s-gha-lab

A small hands-on lab: **Python app → Docker image → GitHub Actions → Kubernetes**, plus four
"break it, then fix it" branches for practicing troubleshooting.

## The idea, simply

| Piece | Simple version | File |
|---|---|---|
| App | The lemonade recipe. Ask it "who are you?" and it answers `hello-lab`. | `app/app.py` |
| Unit tests | Taste-test the recipe before selling it. | `app/test_app.py` |
| Docker image | A lunchbox packed with the recipe and everything it needs. The tag (`hello-lab:42`) is the batch number. | `app/Dockerfile` |
| Kubernetes Deployment | A note to the store manager: "always keep 2 stands open, and check they're healthy." | `k8s/deployment.yaml` |
| Readiness probe | "Are you ready for customers?" If not, no traffic goes to that stand. | `k8s/deployment.yaml` |
| Liveness probe | "Are you still awake?" If not, the stand gets restarted. | `k8s/deployment.yaml` |
| GitHub Actions workflow | The robot that does every step automatically on each push. | `.github/workflows/ci-cd.yml` |

## What the pipeline does

```
push ─► Unit tests (pytest)
          └─► Build image ─► Create kind cluster ─► Load image ─► Deploy + rollout status ─► Smoke test
                                                                    │
                                                         on failure: Debug info
                                                         (get pods, describe, logs --previous, events)
```

`kind` builds a throwaway Kubernetes cluster *inside the GitHub runner*, so every run deploys to a
real cluster and then throws it away. `kubectl rollout status --timeout=90s` is the gate: if pods
never become Ready, the job fails.

## How to use it

1. Open the **Actions** tab. The run on `main` should be green.
2. Click into the run, then the **Build, deploy to Kubernetes, smoke test** job, and expand each step.
3. To run it again: **Actions → CI/CD - hello-lab → Run workflow**.

## Break/fix scenarios

Each `break/*` branch has one problem. Open its failed run, read the **Debug info** step, and
work out the cause *before* looking at the answer.

| Branch | What you'll see | Answer (no peeking) |
|---|---|---|
| `break/1-crashloop` | Pod `CrashLoopBackOff`, rollout times out | <details><summary>show</summary>`command: ["python","ap.py"]` typo. `kubectl logs --previous` shows `can't open file '/app/ap.py'`. Fix the command.</details> |
| `break/2-bad-image-tag` | Pod `ImagePullBackOff` / `ErrImagePull` | <details><summary>show</summary>Image `hello-lab:v2-final` was never built or loaded. `kubectl describe pod` events show the pull failure. Fix the tag.</details> |
| `break/3-failing-test` | **Unit tests** job fails; deploy job never runs | <details><summary>show</summary>`app.py` returns `hello-lap`. pytest output shows `assert 'hello-lap' == 'hello-lab'`. Fix the typo.</details> |
| `break/4-bad-readiness` | Pod `Running` but `0/1` Ready, rollout times out | <details><summary>show</summary>Readiness probe hits `/health`, but the app serves `/healthz`. `describe` shows `Readiness probe failed: HTTP probe failed with statuscode: 404`.</details> |

**Troubleshooting order (say this in an interview):**
1. `kubectl get pods`: what state is it in?
2. `kubectl describe pod <name>`: the **Events** at the bottom (pull errors, probe failures, OOMKilled, scheduling).
3. `kubectl logs <name> --previous`: what the app said right before it crashed.
4. `kubectl get events --sort-by=.lastTimestamp`: the cluster-wide timeline.
5. `kubectl rollout undo deployment/hello-lab`: get back to a known-good state first, then debug.

## Jenkins vs GitHub Actions (interview talking points)

| | Jenkins | GitHub Actions |
|---|---|---|
| Pipeline file | `Jenkinsfile` (Groovy, declarative or scripted) | `.github/workflows/*.yml` (YAML) |
| Hosting | You run the controller and agents (patching, plugins, backups) | GitHub-hosted runners, or self-hosted runners |
| Structure | `pipeline → stages → stage → steps` | `workflow → jobs → steps` |
| Where it runs | `agent any` / `agent { label 'linux' }` / `agent { kubernetes {...} }` | `runs-on: ubuntu-latest` / self-hosted labels |
| Ordering | Stages run in sequence; `parallel {}` for fan-out | Jobs run in parallel; `needs:` for ordering |
| Reuse | Shared Libraries (`@Library`, `vars/*.groovy`) | Reusable workflows and composite actions |
| Secrets | Credentials store + `withCredentials {}` | Repo/org/environment secrets, OIDC to clouds |
| On failure | `post { failure { ... } }` | `if: failure()` |
| Extending | Plugins (1,800+) | Marketplace actions |

The same pipeline written as a Jenkinsfile is in [`jenkins/Jenkinsfile`](jenkins/Jenkinsfile).
Compare it line by line with the workflow.

**What to say:** "Most of my CI/CD work is in GitHub Actions with Terraform. The concepts map
one-to-one: a Jenkins stage is roughly a step or job, `post { failure }` is `if: failure()`,
credentials binding is secrets. I've built the same pipeline in both to learn the Jenkins/Groovy
syntax, and the parts that differ are mostly operational: Jenkins means owning the controller,
plugins and agents, often running agents as pods with the Kubernetes plugin."
