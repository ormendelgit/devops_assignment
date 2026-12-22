# DevOps Home Assignment

Jenkins (Job DSL) → Docker → Docker Hub → Nginx reverse proxy → Kubernetes + RabbitMQ + KEDA autoscaling.

```
                         ┌──────────────────── Jenkins ────────────────────┐
  GitHub repo  ───────►  │ seed-job (Job DSL: jenkins/seed.groovy) creates:│
                         │   1-build-flask-app    → build + push image     │ ──► Docker Hub
                         │   2-build-nginx-proxy  → build + push image     │ ──► Docker Hub
                         │   3-run-and-verify     → run both + curl test   │
                         └─────────────────────────────────────────────────┘

  Job 3, on the Jenkins machine:

   curl ──► 127.0.0.1:8081 ──► [ nginx-proxy ] ──(docker network)──► [ flask-app ] ──► /var/run/docker.sock
                                adds X-Real-IP /                        returns the list of
                                X-Forwarded-For                         running containers

  Kubernetes (kind), namespace "demo":

   [ flask-app ]  ── /publish ──►  [ RabbitMQ ]  ──►  [ queue-worker ]
        ▲                               │                    ▲
        └──────── KEDA ScaledObject ────┴── KEDA ScaledObject┘
          (CPU + queue length, 1..5)        (queue length, 0..10)
```

## Repository layout

| Path | What it is |
|---|---|
| `app/` | Flask app (`app.py`), queue worker (`worker.py`), `Dockerfile` |
| `nginx/` | Dockerfile based on the official `nginx` image + proxy config template |
| `jenkins/seed.groovy` | **Job DSL** script that creates the 3 pipeline jobs |
| `jenkins/Jenkinsfile.*` | The pipelines for jobs 1, 2 and 3 |
| `jenkins/Dockerfile`, `docker-compose.yml`, `casc/`, `plugins.txt` | A ready-to-run Jenkins (plugins, Docker CLI, credentials and the seed job are pre-configured with Configuration as Code) |
| `k8s/` | Kubernetes manifests, KEDA ScaledObjects, `setup-cluster.sh`, `demo-scale.sh` |

---

## Part 1–3: Jenkins

### Setup (one time)

1. **Docker Hub token:** Docker Hub → Account settings → Personal access tokens → create one with *Read & Write*.
2. **Push this repo to GitHub** (public, so Jenkins can clone it without credentials).
3. **Start Jenkins** (needs Docker on a Linux machine/VM):
   ```bash
   cd jenkins
   cp .env.example .env      # fill in DOCKERHUB_USER, DOCKERHUB_TOKEN, GIT_REPO_URL
   docker compose up -d --build
   ```
4. Open http://localhost:8080 and log in as `admin` (password from `.env`).

On startup Jenkins automatically:
- installs the plugins (`job-dsl`, `workflow-aggregator`, `git`, `configuration-as-code`, ...)
- creates the `dockerhub-creds` credential from `.env`
- creates **seed-job** and runs it once → this creates folder `home-assignment` with the 3 jobs

> Using your own existing Jenkins instead? Install the **Job DSL** plugin, add a *Username with password* credential with id `dockerhub-creds`, create a Freestyle job that checks out this repo and has a *Process Job DSLs* build step pointing at `jenkins/seed.groovy`, and add string parameter `GIT_REPO_URL`. The Jenkins agent needs the `docker` CLI and access to the Docker engine.

### The jobs

**seed-job** (Job DSL): reads `jenkins/seed.groovy` and creates three `pipelineJob`s. Each one pulls the GitHub repo (`cpsScm`) and runs a Jenkinsfile from it. Re-running the seed updates the jobs, so the job definitions themselves live in Git ("jobs as code").

**1-build-flask-app** (`Jenkinsfile.app`)
- `docker build` of `app/` → tags `<user>/flask-docker-app:<build number>` and `:latest`
- `docker login --password-stdin` with the Jenkins credential, then `docker push`
- The app uses the Docker SDK (`docker.from_env()`) through the mounted `/var/run/docker.sock` to list the running containers.

**2-build-nginx-proxy** (`Jenkinsfile.nginx`)
- Starts `FROM nginx:1.27-alpine` (the default image), removes `default.conf` and adds `default.conf.template`:
  - `proxy_pass http://${BACKEND_HOST}:${BACKEND_PORT};` → forwards to the Flask container
  - `proxy_set_header X-Real-IP $remote_addr;` and `X-Forwarded-For $proxy_add_x_forwarded_for;` → **injects the source IP**
- The official image runs `envsubst` on `/etc/nginx/templates/*.template` at startup, so the backend can be changed with `-e BACKEND_HOST=...`.
- Pushed to `<user>/nginx-proxy`.

**3-run-and-verify** (`Jenkinsfile.deploy`)
1. Removes containers from a previous run, creates the Docker network `assignment-net`.
2. Runs `flask-app` **without** `-p`, so it is not published at all; only Nginx can reach it over the Docker network (Docker's DNS resolves the name `flask-app`).
3. Runs `nginx-proxy` with `-p 127.0.0.1:8081:80`, so it listens **only on the Jenkins machine's loopback** and can't be reached from outside.
4. Sends `curl http://127.0.0.1:8081/` (with retries) and fails the build unless the response contains `x_real_ip` plus both container names.
5. Leaves the containers running for the demo (parameter `CLEANUP=true` removes them).

Why the curl runs in a `curlimages/curl` container with `--network host`: if Jenkins itself runs in a container, its `127.0.0.1` is the Jenkins container, not the host. A container on the host network sees the host's loopback, so the same check works whether Jenkins is installed directly or in Docker.

Example response:
```json
{
  "client": { "x_real_ip": "172.18.0.1", "x_forwarded_for": "172.18.0.1", "remote_addr": "172.18.0.3" },
  "containers": [
    { "name": "nginx-proxy", "image": "user/nginx-proxy:latest", "status": "running" },
    { "name": "flask-app",   "image": "user/flask-docker-app:latest", "status": "running" },
    { "name": "jenkins",     "image": "jenkins-jenkins", "status": "running" }
  ],
  "count": 3
}
```
`remote_addr` is Nginx's IP (the TCP connection comes from Nginx). The real client IP only reaches Flask through the injected header.

---

## Part 4: Kubernetes + queue + KEDA

Needs `docker`, [`kind`](https://kind.sigs.k8s.io/) and `kubectl`.

```bash
cd k8s
DOCKERHUB_USER=<your-user> ./setup-cluster.sh     # uses the image Jenkins pushed
# or: LOCAL_IMAGES=1 ./setup-cluster.sh           # builds the image locally, no Docker Hub needed
./demo-scale.sh
```

`setup-cluster.sh`:
1. Creates a kind cluster (1 control-plane, 2 workers).
2. Installs **metrics-server** (the KEDA CPU trigger needs pod CPU metrics).
3. Installs **KEDA** from its official release manifest. (Helm alternative: `helm install keda kedacore/keda -n keda --create-namespace`.)
4. Deploys to namespace `demo`:
   - **RabbitMQ** (3rd-party queue) + Secret with its connection string
   - **flask-app** (the application, same image Jenkins built) + Service
   - **queue-worker**: same image, runs `worker.py`, consumes the `tasks` queue (about 1 s per message)
   - **KEDA**: `TriggerAuthentication` + 2 `ScaledObject`s

| ScaledObject | Target | Triggers | Min/Max |
|---|---|---|---|
| `queue-worker-scaler` | queue-worker | RabbitMQ queue length: 1 pod per 5 messages | **0** / 10 |
| `flask-app-scaler` | flask-app | CPU 50% of request, **or** 1 pod per 50 queued messages | 1 / 5 |

`demo-scale.sh` publishes 300 messages (`/publish`), runs a CPU load pod against `/cpu`, and prints pods/HPA/queue size every 5 s. You'll see:
- queue-worker go **0 → 10** pods, drain the queue, then go back to **0** about 30 s (cooldown) after the queue is empty
- flask-app go **1 → up to 5** pods during the load, then back to **1**

Useful commands for the live demo:
```bash
kubectl -n demo get pods -w
kubectl -n demo get scaledobject,hpa
kubectl -n demo describe scaledobject queue-worker-scaler
kubectl -n demo port-forward svc/rabbitmq 15672:15672    # RabbitMQ UI: http://localhost:15672 (demo / demo-password)
```

---

## Talking points for the interview

**Job DSL vs Jenkinsfile.** Job DSL (`seed.groovy`) defines *which jobs exist* and how they're configured. A Jenkinsfile defines *what a job does*. Both live in Git, so nobody configures jobs by hand in the UI, and the setup can be rebuilt.

**How does the Flask container see other containers?** The host's Docker socket is mounted into it (`-v /var/run/docker.sock:/var/run/docker.sock`), and the Docker Python SDK talks to the Docker API through it. Security note: this gives the container root-level control of the host. In production you'd use a read-only socket proxy (e.g. `docker-socket-proxy`) that allows only `GET /containers`.

**How does the source IP get injected?** Nginx sets `X-Real-IP` to `$remote_addr` (the client that connected to Nginx) and appends it to `X-Forwarded-For`. The backend only sees Nginx's IP as the TCP peer, so it must read the header. It should only trust that header when it comes from its own proxy.

**"Only on the local Jenkins machine."** `-p 127.0.0.1:8081:80` binds the published port to loopback only. Flask isn't published at all.

**Credentials.** Docker Hub token stored in Jenkins credentials, used with `credentials('dockerhub-creds')`, passed with `--password-stdin` (it never appears on the command line), and Jenkins masks it in logs. Sh steps use single quotes so Groovy doesn't interpolate the secret.

**Tags.** Each build pushes `:BUILD_NUMBER` (immutable, so you can roll back) and `:latest` (convenient).

**What is KEDA and why not just HPA?** KEDA (Kubernetes Event-Driven Autoscaling) is an operator that reads metrics from external event sources (RabbitMQ, Kafka, SQS, Prometheus, cron, ...) and feeds them to an HPA it creates itself. It adds **scale to zero** (the HPA's minimum is 1) and scaling on things like queue backlog, which is a better signal for consumers than CPU.

**Why scale workers on queue length?** A worker waiting on I/O can have low CPU while thousands of messages pile up. Queue length measures the backlog directly.

**What does `value: "5"` mean?** Target average per pod: desired replicas = ceil(messages / 5), capped at `maxReplicaCount`.

**cooldownPeriod vs stabilizationWindow.** `cooldownPeriod` applies only to the step from 1 to 0 replicas (KEDA handles it). Scaling between 1 and N is done by the HPA, tuned with `advanced.horizontalPodAutoscalerConfig.behavior`.

**Why does the CPU trigger need resource requests?** Utilization is measured as a percentage of the container's CPU *request*. Without requests the HPA can't compute it.

**What would you improve for production?** Helm chart or Kustomize per environment, image scanning (Trivy) in the pipeline, a Jenkins agent instead of building on the controller, a RabbitMQ operator/StatefulSet with persistence instead of a Deployment, a socket proxy for the Docker API, and GitOps (Argo CD) for the K8s deployment.

## Troubleshooting

- **`permission denied ... docker.sock`** in Jenkins → the compose file runs Jenkins as root for this reason. On a native Jenkins install: `sudo usermod -aG docker jenkins` and restart Jenkins.
- **Docker Hub `429 Too Many Requests`** → `docker login` first (authenticated pulls have higher limits).
- **ScaledObject shows `READY False`** → `kubectl -n keda logs deploy/keda-operator`. The worker's queue is created on the first `/publish`.
- **CPU trigger shows `<unknown>`** → metrics-server isn't ready yet; wait a minute (`kubectl top pods -n demo`).
