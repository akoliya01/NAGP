# NAGP – End-to-End Configuration & Operations Guide

This document is the single source of truth for understanding, configuring, deploying, and
operating the NAGP multi-tier Kubernetes project from first principles.

---

## Table of Contents

1. [Architecture Overview](#1-architecture-overview)
2. [Repository Structure](#2-repository-structure)
3. [Prerequisites](#3-prerequisites)
4. [Configuration Reference](#4-configuration-reference)
   - 4.1 [ConfigMap – `api-config`](#41-configmap--api-config)
   - 4.2 [ConfigMap – `db-init-sql`](#42-configmap--db-init-sql)
   - 4.3 [Secret – `db-secret`](#43-secret--db-secret)
   - 4.4 [Application Environment Variables](#44-application-environment-variables)
5. [Local Development](#5-local-development)
6. [Docker Image](#6-docker-image)
   - 6.1 [Build](#61-build)
   - 6.2 [Run Locally](#62-run-locally)
   - 6.3 [Push to Docker Hub](#63-push-to-docker-hub)
7. [Azure Infrastructure Setup](#7-azure-infrastructure-setup)
   - 7.1 [AKS Bootstrap Script Parameters](#71-aks-bootstrap-script-parameters)
   - 7.2 [What the Script Provisions](#72-what-the-script-provisions)
8. [Kubernetes Manifests Explained](#8-kubernetes-manifests-explained)
   - 8.1 [Namespace](#81-namespace)
   - 8.2 [API Deployment](#82-api-deployment)
   - 8.3 [API Service](#83-api-service)
   - 8.4 [Database StatefulSet](#84-database-statefulset)
   - 8.5 [Database Service](#85-database-service)
   - 8.6 [Ingress](#86-ingress)
   - 8.7 [HorizontalPodAutoscaler](#87-horizontalpodautoscaler)
   - 8.8 [PodDisruptionBudget](#88-poddisruptionbudget)
9. [Kustomize Overlay System](#9-kustomize-overlay-system)
   - 9.1 [base](#91-base)
   - 9.2 [overlays/dev](#92-overlaysdev)
   - 9.3 [overlays/prod](#93-overlaysprod)
   - 9.4 [overlays/optimized](#94-overlaysoptimized)
10. [Step-by-Step Deployment](#10-step-by-step-deployment)
    - 10.1 [Step 1 – Bootstrap AKS](#101-step-1--bootstrap-aks)
    - 10.2 [Step 2 – Create the Namespace](#102-step-2--create-the-namespace)
    - 10.3 [Step 3 – Create the Secret](#103-step-3--create-the-secret)
    - 10.4 [Step 4 – Update the Image Reference](#104-step-4--update-the-image-reference)
    - 10.5 [Step 5 – Apply the Manifests](#105-step-5--apply-the-manifests)
    - 10.6 [Step 6 – Map DNS and Test](#106-step-6--map-dns-and-test)
11. [API Reference](#11-api-reference)
12. [CI/CD Pipeline](#12-cicd-pipeline)
    - 12.1 [Pipeline Overview](#121-pipeline-overview)
    - 12.2 [Required GitHub Secrets](#122-required-github-secrets)
    - 12.3 [How the Jobs Work](#123-how-the-jobs-work)
    - 12.4 [Triggering a Deployment](#124-triggering-a-deployment)
13. [Operational Procedures](#13-operational-procedures)
    - 13.1 [Rolling Update](#131-rolling-update)
    - 13.2 [Self-Healing Demonstration – API](#132-self-healing-demonstration--api)
    - 13.3 [Self-Healing Demonstration – Database](#133-self-healing-demonstration--database)
    - 13.4 [Data Persistence Verification](#134-data-persistence-verification)
    - 13.5 [HPA Demonstration](#135-hpa-demonstration)
14. [FinOps: Observing and Optimizing Costs](#14-finops-observing-and-optimizing-costs)
    - 14.1 [Baseline Resource Allocation](#141-baseline-resource-allocation)
    - 14.2 [Observe Utilization](#142-observe-utilization)
    - 14.3 [Apply Optimized Profile](#143-apply-optimized-profile)
    - 14.4 [Three FinOps Opportunities Implemented](#144-three-finops-opportunities-implemented)
15. [Troubleshooting](#15-troubleshooting)
16. [Security Notes](#16-security-notes)
17. [Azure Browser Access Guide](azure-browser-access.md)

---

## 1. Architecture Overview

```
Internet
   │
   ▼
NGINX Ingress Controller  (LoadBalancer Service, public IP)
   │   host: nagp-api.local
   │   path: /
   ▼
api-service  (ClusterIP :80 → :8000)
   │
   ▼ (4 pods, Deployment)
FastAPI Application
   │   connects via DNS: postgres:5432
   ▼
postgres  (ClusterIP :5432 – internal only)
   │
   ▼ (1 pod, StatefulSet)
PostgreSQL 16
   │
   ▼
PersistentVolumeClaim (Azure Managed Disk, 5 Gi)
```

**Key design decisions:**

| Decision | Detail |
|---|---|
| API replicas | 4 (fixed baseline) + HPA scale-out to 10 |
| DB replicas | 1 (StatefulSet guarantees stable identity) |
| DB access | ClusterIP only – never reachable from outside the cluster |
| Inter-tier communication | DNS service name `postgres` – never a Pod IP |
| Configuration source | ConfigMap `api-config` loaded as env vars |
| Password source | Secret `db-secret` loaded as env vars |
| Persistent storage | `volumeClaimTemplates` in StatefulSet – survives pod deletion |
| Ingress | NGINX, single host rule, no TLS required for demo |

---

## 2. Repository Structure

```
NAGP/
├── .github/
│   └── workflows/
│       └── build-push-deploy.yml   ← CI/CD pipeline
├── docs/
│   ├── GUIDE.md                    ← this file
│   ├── demo-runbook.md             ← demo step-by-step
│   ├── finops.md                   ← FinOps plan
│   ├── infra-setup.md              ← infrastructure notes
│   ├── ingress.md                  ← ingress notes
│   └── solution-documentation.md  ← requirement mapping
├── k8s/
│   ├── base/                       ← source of truth for all K8s objects
│   │   ├── namespace.yaml
│   │   ├── api-configmap.yaml
│   │   ├── db-init-configmap.yaml
│   │   ├── db-secret.yaml          ← placeholder only; override via imperative create
│   │   ├── api-deployment.yaml
│   │   ├── api-service.yaml
│   │   ├── db-statefulset.yaml
│   │   ├── db-service.yaml
│   │   ├── ingress.yaml
│   │   └── kustomization.yaml
│   └── overlays/
│       ├── dev/                    ← dev image tag override
│       ├── prod/                   ← prod HPA + PDB added
│       └── optimized/              ← metrics-tuned resources
├── scripts/
│   ├── aks-bootstrap.ps1           ← AKS + ingress provisioning
│   ├── demo-checks.ps1             ← automated demo scenarios
│   └── finops-observe.ps1          ← capture kubectl top samples
└── src/
    └── api/
        ├── Dockerfile
        ├── .dockerignore
        ├── requirements.txt
        └── app/
            ├── __init__.py
            ├── main.py             ← FastAPI app entrypoint
            ├── config.py           ← settings from env vars
            └── db.py               ← connection pool + queries
```

---

## 3. Prerequisites

Install all tools on your local machine before starting.

| Tool | Minimum Version | Install |
|---|---|---|
| Docker Desktop | 24+ | https://docs.docker.com/get-docker/ |
| Python | 3.12 | https://python.org/downloads/ |
| Azure CLI (`az`) | 2.61+ | `winget install Microsoft.AzureCLI` |
| `kubectl` | 1.30+ | `az aks install-cli` |
| Helm | 3.14+ | `winget install Helm.Helm` |
| Git | any | https://git-scm.com/ |
| Docker Hub account | – | https://hub.docker.com/signup |
| Azure subscription | – | https://portal.azure.com |
| GitHub account | – | https://github.com/signup |

Verify each:
```powershell
docker version
az version
kubectl version --client
helm version
```

Log in to Azure and Docker Hub:
```powershell
az login
docker login
```

---

## 4. Configuration Reference

### 4.1 ConfigMap – `api-config`

File: [k8s/base/api-configmap.yaml](../k8s/base/api-configmap.yaml)

This ConfigMap is mounted as environment variables into **both** the API pods and (selectively) the
database pod. Changing any value here affects both tiers on the next pod restart – no code change
or image rebuild required.

| Key | Default Value | What It Controls |
|---|---|---|
| `APP_NAME` | `nagp-api` | FastAPI application title (visible in /docs) |
| `APP_ENV` | `prod` | Informational; can be read by app for branch logic |
| `DB_HOST` | `postgres` | Kubernetes DNS name of the database Service; **must match `db-service.yaml` `metadata.name`** |
| `DB_PORT` | `5432` | PostgreSQL port |
| `DB_NAME` | `appdb` | Database name created by init script and used by API |
| `DB_USER` | `appuser` | Database user created by PostgreSQL init |
| `DB_POOL_MIN_SIZE` | `2` | Minimum idle connections in psycopg3 pool per pod |
| `DB_POOL_MAX_SIZE` | `20` | Maximum connections per pod; multiply by replica count for cluster-wide limit |

**How to change a value without redeploying:**
```bash
kubectl -n nagp patch configmap api-config \
  --type merge \
  -p '{"data":{"DB_POOL_MAX_SIZE":"30"}}'
kubectl -n nagp rollout restart deployment/api
```

### 4.2 ConfigMap – `db-init-sql`

File: [k8s/base/db-init-configmap.yaml](../k8s/base/db-init-configmap.yaml)

Contains a single key `init.sql` which is mounted into the PostgreSQL container at
`/docker-entrypoint-initdb.d/init.sql`. PostgreSQL runs all scripts in that directory on first
startup when the data directory is empty.

**What the script does:**
1. Creates the `products` table with columns `id`, `name`, `category`, `price`.
2. Inserts 8 seed records using `ON CONFLICT DO NOTHING` so re-running is idempotent.

**To add more seed data:** edit the `INSERT` block and redeploy only the DB StatefulSet. Because
the PVC already exists, the init script will **not** run again unless you delete and recreate the
PVC. To force a re-seed on an existing cluster:
```bash
kubectl -n nagp delete statefulset postgres
kubectl -n nagp delete pvc postgres-data-postgres-0
kubectl apply -k k8s/overlays/prod
```

**Current seed records:**

| id | name | category | price |
|---|---|---|---|
| 1 | Laptop Pro 14 | Electronics | 1499.00 |
| 2 | Wireless Mouse | Electronics | 29.99 |
| 3 | Desk Chair | Furniture | 199.50 |
| 4 | Standing Desk | Furniture | 499.00 |
| 5 | Notebook Set | Stationery | 14.75 |
| 6 | Water Bottle | Accessories | 19.90 |
| 7 | Noise Cancelling Headphones | Electronics | 299.99 |
| 8 | LED Desk Lamp | Furniture | 45.00 |

### 4.3 Secret – `db-secret`

File: [k8s/base/db-secret.yaml](../k8s/base/db-secret.yaml)

> **Important:** The YAML file contains a placeholder base64 value (`please-change-me-in-cluster`).
> You must overwrite it with a real password using the imperative command below. **Never commit a
> real password to git.**

The secret holds two keys, both set to the same password:

| Key | Used By |
|---|---|
| `DB_PASSWORD` | FastAPI app (`config.py` → `psycopg3` connection string) |
| `POSTGRES_PASSWORD` | PostgreSQL container (`POSTGRES_PASSWORD` env var) |

**Create the secret with your real password:**
```bash
kubectl -n nagp create secret generic db-secret \
  --from-literal=DB_PASSWORD='<your-strong-password>' \
  --from-literal=POSTGRES_PASSWORD='<your-strong-password>' \
  --dry-run=client -o yaml | kubectl apply -f -
```

Using `--dry-run=client -o yaml | kubectl apply -f -` means the command is idempotent (safe to
run again to rotate the password). After rotating, restart the DB and API:
```bash
kubectl -n nagp rollout restart statefulset/postgres
kubectl -n nagp rollout restart deployment/api
```

### 4.4 Application Environment Variables

All variables read by the FastAPI app via `app/config.py`. They are injected from ConfigMap
and Secret using `envFrom` in the Deployment manifest.

| Variable | Source | Description |
|---|---|---|
| `APP_NAME` | ConfigMap `api-config` | Sets the OpenAPI title |
| `APP_ENV` | ConfigMap `api-config` | Environment label |
| `DB_HOST` | ConfigMap `api-config` | PostgreSQL hostname |
| `DB_PORT` | ConfigMap `api-config` | PostgreSQL port |
| `DB_NAME` | ConfigMap `api-config` | Database to connect to |
| `DB_USER` | ConfigMap `api-config` | Database user |
| `DB_POOL_MIN_SIZE` | ConfigMap `api-config` | Min pool connections per pod |
| `DB_POOL_MAX_SIZE` | ConfigMap `api-config` | Max pool connections per pod |
| `DB_PASSWORD` | Secret `db-secret` | Database password (never in plain text YAML) |
| `POSTGRES_PASSWORD` | Secret `db-secret` | Used by PostgreSQL container init |

---

## 5. Local Development

Set up a virtual environment and run the API locally with a local PostgreSQL.

```powershell
# Create and activate virtual env
python -m venv .venv
.\.venv\Scripts\Activate.ps1

# Install dependencies
pip install -r src/api/requirements.txt

# Start a local PostgreSQL (Docker)
docker run -d `
  --name local-postgres `
  -e POSTGRES_DB=appdb `
  -e POSTGRES_USER=appuser `
  -e POSTGRES_PASSWORD=localpass `
  -p 5432:5432 `
  postgres:16

# Seed the database
docker exec -i local-postgres psql -U appuser -d appdb < k8s/base/db-init-configmap.yaml
# (or manually run the SQL from the ConfigMap)

# Set environment for local run
$env:DB_HOST="localhost"
$env:DB_PORT="5432"
$env:DB_NAME="appdb"
$env:DB_USER="appuser"
$env:DB_PASSWORD="localpass"

# Start the API
cd src/api
uvicorn app.main:app --reload --port 8000
```

Browse to `http://localhost:8000/api/records` and `http://localhost:8000/docs`.

---

## 6. Docker Image

### 6.1 Build

The Dockerfile is at [src/api/Dockerfile](../src/api/Dockerfile).

**What it does step by step:**
1. Starts from `python:3.12-slim` (minimal Debian, keeps image size small).
2. Installs `curl` for debugging purposes (can be removed for production hardening).
3. Copies `requirements.txt` and installs Python packages with no cache (reduces layer size).
4. Copies the `app/` folder.
5. Exposes port `8000`.
6. Starts `uvicorn` in non-reload production mode.

```bash
# Login to Azure and ACR first
az login
az acr login --name <your-acr-name>

# Build
docker build -t <your-acr-name>.azurecr.io/nagp-api:latest ./src/api
```

To build with a specific version tag (recommended):
```bash
docker build -t <your-acr-name>.azurecr.io/nagp-api:v1.0.0 ./src/api
```

### 6.2 Run Locally

```bash
docker run --rm -p 8000:8000 \
  -e DB_HOST=host.docker.internal \
  -e DB_PORT=5432 \
  -e DB_NAME=appdb \
  -e DB_USER=appuser \
  -e DB_PASSWORD=localpass \
  <your-acr-name>.azurecr.io/nagp-api:latest
```

### 6.3 Push to ACR

```bash
az acr login --name <your-acr-name>
docker push <your-acr-name>.azurecr.io/nagp-api:latest
docker push <your-acr-name>.azurecr.io/nagp-api:v1.0.0   # optional versioned tag
```

AKS pulls images from ACR automatically using its attached managed identity — no image pull secret is needed in any Kubernetes manifest.

**Before deploying to Kubernetes**, update the image reference in the deployment manifest:
```bash
# In k8s/base/api-deployment.yaml, find:
image: <your-acr-name>.azurecr.io/nagp-api:latest
# Replace "<your-acr-name>" with your actual ACR name.
```

---

## 7. Azure Infrastructure Setup

### 7.1 AKS Bootstrap Script Parameters

Script: [scripts/aks-bootstrap.ps1](../scripts/aks-bootstrap.ps1)

| Parameter | Required | Default | Description |
|---|---|---|---|
| `-SubscriptionId` | Yes | – | Azure subscription GUID |
| `-ResourceGroup` | Yes | – | Resource group to create (e.g. `rg-nagp`) |
| `-Location` | Yes | – | Azure region (e.g. `eastus`, `centralindia`) |
| `-ClusterName` | Yes | – | AKS cluster name (e.g. `aks-nagp`) |
| `-AcrName` | Yes | – | ACR registry name (globally unique, e.g. `nagpacr`) |
| `-NodeSize` | No | `Standard_D2as_v5` | VM SKU for AKS nodes |
| `-NodeCount` | No | `2` | Starting node count |

Example:
```powershell
./scripts/aks-bootstrap.ps1 `
  -SubscriptionId "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" `
  -ResourceGroup "rg-nagp" `
  -Location "eastus" `
  -ClusterName "aks-nagp" `
  -AcrName "nagpacr"
```

### 7.2 What the Script Provisions

The script runs these steps in sequence and exits immediately on any error:

1. **`az account set`** — selects your target subscription so all subsequent `az` commands operate there.
2. **`az group create`** — creates an Azure Resource Group as the container for all resources.
3. **`az acr create`** — creates an Azure Container Registry with Basic SKU (no admin credentials, uses managed identity).
4. **`az aks create`** — creates the AKS cluster with:
   - **Cluster autoscaler enabled** (`--enable-cluster-autoscaler --min-count 2 --max-count 6`): nodes are added/removed automatically based on pending pods.
   - **Azure CNI networking** (`--network-plugin azure`): pods get VNet IPs enabling direct node-to-pod routing.
   - **SSH key generation** for node access (`--generate-ssh-keys`).
5. **`az aks update --attach-acr`** — grants the AKS kubelet managed identity the `AcrPull` role on the ACR. This means AKS nodes can pull images from ACR without any Docker credentials or imagePullSecrets in pod specs.
6. **`az aks get-credentials`** — merges the cluster kubeconfig into `~/.kube/config` so `kubectl` and `helm` commands work.
7. **`helm upgrade --install ingress-nginx`** — deploys the NGINX Ingress Controller into the `ingress-nginx` namespace with 2 controller replicas (HA). This creates an Azure Load Balancer with a public IP automatically.
8. **`kubectl apply metrics-server`** — installs the Kubernetes Metrics Server, required for HPA CPU/memory targets to function.
9. **Print service** — shows the external IP assigned to the ingress controller. Copy this IP for DNS mapping.

After the script completes, confirm with:
```bash
kubectl get nodes
kubectl get svc -n ingress-nginx
kubectl get pods -n ingress-nginx
```

---

## 8. Kubernetes Manifests Explained

All base manifests live in [k8s/base/](../k8s/base/).

### 8.1 Namespace

**File:** `namespace.yaml`

Creates the `nagp` namespace to isolate all project resources from other workloads.
Every other manifest specifies `namespace: nagp`.

### 8.2 API Deployment

**File:** `api-deployment.yaml`

| Field | Value | Why |
|---|---|---|
| `replicas` | `4` | Assignment requirement; baseline pod count |
| `strategy.type` | `RollingUpdate` | Keeps a minimum number of pods running during updates |
| `maxSurge` | `1` | Allows 1 extra pod above desired count during rollout |
| `maxUnavailable` | `0` | During rollout, desired 4 pods remain available while a new pod is added (`maxSurge: 1`) |
| `progressDeadlineSeconds` | `300` | Marks rollout as failed if new ReplicaSet does not progress in 5 minutes |
| `imagePullPolicy` | `Always` | Forces cluster to check Docker Hub on every pod start, ensuring `:latest` tag picks up new images |
| `envFrom[0]` | ConfigMap `api-config` | Injects all DB and app config as env vars |
| `envFrom[1]` | Secret `db-secret` | Injects `DB_PASSWORD` from Kubernetes Secret |
| CPU request | `200m` | 20% of a vCPU guaranteed; scheduler uses this to place the pod |
| CPU limit | `500m` | Pod throttled above 50% of a vCPU |
| Memory request | `256Mi` | Reserved memory per pod |
| Memory limit | `512Mi` | Pod OOM-killed if it exceeds this |

**Health probes:**

| Probe | Path | Behavior |
|---|---|---|
| `startupProbe` | `/health/live` | Polls every 5s up to 150s (30 × 5) giving the app time to open the DB pool on cold start |
| `livenessProbe` | `/health/live` | Checked every 10s; 3 consecutive failures → pod killed and replaced |
| `readinessProbe` | `/health/ready` | Checked every 5s; failure removes the pod from the Service endpoint list (no traffic sent) but does not kill it |

The `readinessProbe` calls `/health/ready` which internally tests the DB connection. If the
database is unreachable, the API pod reports not-ready and is temporarily removed from the
Ingress routing pool.

### 8.3 API Service

**File:** `api-service.yaml`

`type: ClusterIP` – internal only. Routes traffic from Ingress to any ready API pod on port `80`
forwarding to container port `8000`.

### 8.4 Database StatefulSet

**File:** `db-statefulset.yaml`

| Field | Value | Why |
|---|---|---|
| `serviceName` | `postgres` | Links to the headless service; enables stable DNS `postgres-0.postgres.nagp.svc.cluster.local` |
| `replicas` | `1` | Single primary; HPA is not enabled for DB |
| `postgres:16` | Fixed image tag | Avoids unexpected major version upgrades |
| `POSTGRES_DB` | From ConfigMap | Consistent with API config |
| `POSTGRES_USER` | From ConfigMap | Consistent with API config |
| `POSTGRES_PASSWORD` | From Secret | Never visible in plain text |
| Data volume mount | `/var/lib/postgresql/data` | Default PostgreSQL data directory |
| Init script mount | `/docker-entrypoint-initdb.d/init.sql` | PostgreSQL runs this on first boot of empty volume |
| `storageClassName` | `managed-csi` | Azure Disk CSI driver; provisioned automatically by AKS |
| PVC storage | `5Gi` | Sufficient for demo; expand online with `kubectl edit pvc` if needed |

**Why StatefulSet instead of Deployment?**
StatefulSets provide:
- Stable, predictable pod names (`postgres-0`) and stable DNS hostnames.
- Ordered, graceful startup and termination.
- `volumeClaimTemplates` which binds a unique PVC to each replica — the PVC is never deleted when the pod restarts, guaranteeing data persistence.

### 8.5 Database Service

**File:** `db-service.yaml`

`type: ClusterIP` with selector `app: postgres`. This is the DNS name (`postgres`) that the API
uses. Pod IPs are never used for inter-tier communication.

### 8.6 Ingress

**File:** `ingress.yaml`

```
host: nagp-api.local  →  api-service:80
path: /   (Prefix)
```

- `ingressClassName: nginx` selects the NGINX controller installed by the bootstrap script.
- All paths are forwarded to `api-service:80`.
- The host value must match what you use in your browser or `curl -H "Host: nagp-api.local"`.

**To use a real domain:** replace `nagp-api.local` with your domain name and create an A record
pointing to the ingress controller's external IP.

**To get the external IP:**
```bash
kubectl get svc ingress-nginx-controller -n ingress-nginx
# Copy EXTERNAL-IP
```

### 8.7 HorizontalPodAutoscaler

**File:** `k8s/overlays/prod/hpa.yaml`

| Field | Value | Meaning |
|---|---|---|
| `scaleTargetRef` | Deployment `api` | Which workload to scale |
| `minReplicas` | `4` | Never scale below 4 pods |
| `maxReplicas` | `10` | Never exceed 10 pods |
| CPU target | `70%` | If avg CPU across all pods > 70% of request → add pods |
| Memory target | `75%` | If avg memory > 75% of request → add pods |

HPA reads metrics from the Metrics Server (installed by bootstrap). The controller checks
every 15 seconds by default.

**How to watch HPA decisions live:**
```bash
kubectl get hpa api-hpa -n nagp -w
```

### 8.8 PodDisruptionBudget

**File:** `k8s/overlays/prod/api-pdb.yaml`

`minAvailable: 2` means Kubernetes guarantees at least 2 API pods are running during voluntary
disruptions such as node drains, cluster upgrades, or `kubectl drain`. This prevents a rolling
cluster upgrade from taking all API pods down simultaneously.

---

## 9. Kustomize Overlay System

Kustomize allows per-environment customization without duplicating YAML. The `base/` is never
deployed directly in production; an overlay is always used.

### 9.1 base

Contains all K8s objects with sensible defaults. The image tag defaults to `:latest`.

### 9.2 overlays/dev

Overrides the image tag to `:dev` (push this tag to Docker Hub after each dev build). Use for
testing changes before merging to `main`.

```bash
kubectl apply -k k8s/overlays/dev
```

### 9.3 overlays/prod

Extends base with:
- HPA (`hpa.yaml`)
- PodDisruptionBudget (`api-pdb.yaml`)
- Image tag pinned to `:latest` (overwritten with commit SHA by CI/CD pipeline)

```bash
kubectl apply -k k8s/overlays/prod
```

### 9.4 overlays/optimized

Extends `overlays/prod` with resource-tuned patches based on observed utilization. Apply after
running `scripts/finops-observe.ps1` and analyzing the output.

Reduced resources vs baseline:

| Setting | Baseline (prod) | Optimized |
|---|---|---|
| CPU request | `200m` | `120m` |
| CPU limit | `500m` | `350m` |
| Memory request | `256Mi` | `192Mi` |
| Memory limit | `512Mi` | `384Mi` |
| HPA min replicas | 4 | 2 |
| HPA max replicas | 10 | 8 |
| HPA CPU target | 70% | 65% |
| HPA memory target | 75% | 70% |

```bash
kubectl apply -k k8s/overlays/optimized
```

---

## 10. Step-by-Step Deployment

Follow these steps in order for a clean first deployment.

### 10.1 Step 1 – Bootstrap AKS

```powershell
./scripts/aks-bootstrap.ps1 `
  -SubscriptionId "<your-subscription-id>" `
  -ResourceGroup "rg-nagp" `
  -Location "eastus" `
  -ClusterName "aks-nagp" `
  -AcrName "nagpacr"
```

Expected output: a running AKS cluster, ACR attached to AKS, NGINX ingress controller, and metrics server.

**Save the ingress external IP:**
```bash
kubectl get svc ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
```

### 10.2 Step 2 – Create the Namespace

The namespace is included in the kustomize base but can be created early to allow the secret to
be created before the full apply:
```bash
kubectl apply -f k8s/base/namespace.yaml
```

### 10.3 Step 3 – Create the Secret

```bash
kubectl -n nagp create secret generic db-secret \
  --from-literal=DB_PASSWORD='MyStr0ngP@ssword!' \
  --from-literal=POSTGRES_PASSWORD='MyStr0ngP@ssword!' \
  --dry-run=client -o yaml | kubectl apply -f -
```

> Both `DB_PASSWORD` (used by the API) and `POSTGRES_PASSWORD` (used by the PostgreSQL
> container) must be identical.

### 10.4 Step 4 – Update the Image Reference

Because deployment uses `kubectl apply -k k8s/overlays/prod`, update the image reference in the overlay first.

Update the `images:` section in [k8s/overlays/prod/kustomization.yaml](../k8s/overlays/prod/kustomization.yaml)
and [k8s/overlays/dev/kustomization.yaml](../k8s/overlays/dev/kustomization.yaml) with your ACR image name.

Example:
```yaml
images:
  - name: nagpacr.azurecr.io/nagp-api
    newTag: latest
```

Optional (for consistency): keep [k8s/base/api-deployment.yaml](../k8s/base/api-deployment.yaml) on the same ACR path.

### 10.5 Step 5 – Apply the Manifests

```bash
kubectl apply -k k8s/overlays/prod
```

Watch all pods come up:
```bash
kubectl get pods -n nagp -w
```

Expected final state:
```
NAME                   READY   STATUS    RESTARTS   AGE
api-<hash>-xxxxx       1/1     Running   0          2m
api-<hash>-yyyyy       1/1     Running   0          2m
api-<hash>-zzzzz       1/1     Running   0          2m
api-<hash>-wwwww       1/1     Running   0          2m
postgres-0             1/1     Running   0          2m
```

### 10.6 Step 6 – Map DNS and Test

**Option A – Hosts file (local demo only):**
Add this line to `C:\Windows\System32\drivers\etc\hosts`:
```
<INGRESS_EXTERNAL_IP>   nagp-api.local
```

**Option B – Real DNS:** Create an A record for your domain pointing to the ingress external IP,
and update `host` in `k8s/base/ingress.yaml` to match.

**Test the endpoint:**
```bash
curl http://nagp-api.local/api/records
```

Expected response:
```json
{
  "count": 8,
  "data": [
    {"id": 1, "name": "Laptop Pro 14", "category": "Electronics", "price": "1499.00"},
    ...
  ]
}
```

---

## 11. API Reference

Base URL: `http://<host>`

### `GET /health/live`

Liveness check. Always returns `200 OK` as long as the process is running. Used by the
`livenessProbe` – if this fails, Kubernetes kills and restarts the pod.

**Response `200`:**
```json
{"status": "alive"}
```

---

### `GET /health/ready`

Readiness check. Attempts a `SELECT 1` against the database connection pool. Used by the
`readinessProbe` – if this returns non-200, the pod is removed from the Service's endpoint
list (receives no traffic) but is not killed.

**Response `200` (DB reachable):**
```json
{"status": "ready"}
```

**Response `503` (DB unreachable):**
```json
{"detail": "database unavailable: ..."}
```

---

### `GET /api/records`

Returns all rows from the `products` table ordered by `id`.

**Response `200`:**
```json
{
  "count": 8,
  "data": [
    {"id": 1, "name": "Laptop Pro 14", "category": "Electronics", "price": "1499.00"},
    {"id": 2, "name": "Wireless Mouse", "category": "Electronics", "price": "29.99"},
    {"id": 3, "name": "Desk Chair", "category": "Furniture", "price": "199.50"},
    {"id": 4, "name": "Standing Desk", "category": "Furniture", "price": "499.00"},
    {"id": 5, "name": "Notebook Set", "category": "Stationery", "price": "14.75"},
    {"id": 6, "name": "Water Bottle", "category": "Accessories", "price": "19.90"},
    {"id": 7, "name": "Noise Cancelling Headphones", "category": "Electronics", "price": "299.99"},
    {"id": 8, "name": "LED Desk Lamp", "category": "Furniture", "price": "45.00"}
  ]
}
```

**Response `500`** (unexpected DB query error):
```json
{"detail": "failed to fetch records: ..."}
```

---

### `GET /docs`

Swagger / OpenAPI UI (auto-generated by FastAPI). Browse all endpoints interactively at
`http://<host>/docs`.

---

## 12. CI/CD Pipeline

### 12.1 Pipeline Overview

File: [.github/workflows/build-push-deploy.yml](../.github/workflows/build-push-deploy.yml)

```
git push → main
    │
    ▼
Job: build-and-push
  Checkout → Docker Buildx → Login Docker Hub
  → Build image from src/api
  → Push :latest and :<commit-sha>
    │
    ▼
Job: deploy  (depends on build-and-push success)
  Checkout → Azure Login → AKS context
  → kubectl apply -k k8s/overlays/prod
  → kubectl set image (pins exact commit SHA tag)
  → kubectl rollout status (waits for rollout to complete)
```

### 12.2 Required GitHub Secrets

Set all secrets in your repo under **Settings → Secrets and variables → Actions**.

| Secret Name | How to Get It | What It Does |
|---|---|---|
| `DOCKERHUB_USERNAME` | ~~removed~~ | ~~not needed~~ | |
| `DOCKERHUB_TOKEN` | ~~removed~~ | ~~not needed~~ | |
| `AZURE_CREDENTIALS` | Output of `az ad sp create-for-rbac` (see below) | Azure service principal used for both Azure login and ACR push |
| `ACR_NAME` | Your ACR name, e.g. `nagpacr` | Used to log in to ACR and build the full image tag |
| `AKS_RESOURCE_GROUP` | e.g. `rg-nagp` | Tells the pipeline which resource group contains the AKS cluster |
| `AKS_CLUSTER_NAME` | e.g. `aks-nagp` | Identifies the AKS cluster to deploy to |

**Generate `AZURE_CREDENTIALS`:**
```bash
az ad sp create-for-rbac \
  --name "github-nagp-deploy" \
  --role contributor \
  --scopes /subscriptions/<subscription-id>/resourceGroups/rg-nagp \
  --sdk-auth
```
Copy the entire JSON output and paste it as the `AZURE_CREDENTIALS` secret value.

### 12.3 How the Jobs Work

**`build-and-push` job:**
- Runs on `ubuntu-latest`.
- Logs in to Azure using the service principal (`AZURE_CREDENTIALS`).
- Runs `az acr login --name <ACR_NAME>` which authenticates the Docker daemon to the ACR endpoint using the service principal token — no separate Docker Hub credentials needed.
- Uses `docker/build-push-action` which builds the image from `src/api` context, caching layers via Docker Buildx.
- Pushes two tags: `:latest` (always points to newest build) and `:<commit-sha>` (immutable, for audit trail).

**`deploy` job:**
- Runs after `build-and-push` succeeds (`needs: build-and-push`).
- Authenticates to Azure using the service principal credentials.
- Fetches AKS credentials.
- Applies the `prod` overlay (idempotent – safe to re-apply).
- Immediately sets the deployment image to the exact commit SHA tag so the rollout is pinned to this build.
- Waits up to 3 minutes for the rollout to complete; fails the pipeline if not all pods become ready.

### 12.4 Triggering a Deployment

- **Automatic:** push any commit to `main` branch.
- **Manual:** go to **Actions → build-push-deploy → Run workflow**.

To see pipeline status:
- GitHub → Actions tab → select the latest run.

---

## 13. Operational Procedures

Use `scripts/demo-checks.ps1` to execute all of these with a single script, or follow manually.

### 13.1 Rolling Update

**What it does:** replaces API pods with a guarded rolling update that preserves 4 available pods
(`maxUnavailable: 0`), deletes unstable non-ready pods after repeated restarts, and rolls back if
the rollout does not converge.

```bash
# Update to a new image tag
kubectl -n nagp set image deployment/api api=docker.io/<user>/nagp-api:<new-tag>

# Watch rollout progress
kubectl -n nagp rollout status deployment/api --timeout=5m

# Verify history
kubectl -n nagp rollout history deployment/api
```

**To roll back:**
```bash
kubectl -n nagp rollout undo deployment/api
```

**To roll back to a specific revision:**
```bash
kubectl -n nagp rollout undo deployment/api --to-revision=2
```

### 13.2 Self-Healing Demonstration – API

Kubernetes detects when an API pod is deleted (or crash-loops) and immediately schedules a
replacement.

```bash
# List pods (note one pod name)
kubectl get pod -n nagp -l app=api

# Delete one pod
kubectl delete pod <pod-name> -n nagp

# Watch the Deployment controller immediately create a replacement
kubectl get pod -n nagp -l app=api -w
```

Expected: within ~10s a new pod with a different hash appears and reaches `1/1 Running`.
The remaining 3 pods continue serving traffic during this time.

### 13.3 Self-Healing Demonstration – Database

The StatefulSet controller guarantees that if `postgres-0` is deleted, it is recreated with the
**same PVC** attached, so all data is preserved.

```bash
# Delete the postgres pod
kubectl delete pod postgres-0 -n nagp

# Watch it recreate with the same name
kubectl get pod -n nagp -l app=postgres -w
```

Expected: `postgres-0` transitions through `Terminating` → `Pending` → `ContainerCreating` →
`Running` and returns to `1/1 Running`.

### 13.4 Data Persistence Verification

After the DB pod self-heals (section 13.3), confirm the data is intact:

```bash
curl http://nagp-api.local/api/records
```

The same 8 records are returned because:
- The PVC (`postgres-data-postgres-0`) is **never deleted** when the pod is deleted.
- PostgreSQL mounts the same Azure Disk on restart.
- The init script only runs when the data directory is empty, so it does not wipe existing data.

**To verify the PVC persists:**
```bash
kubectl get pvc -n nagp
# postgres-data-postgres-0 should remain Bound
```

### 13.5 HPA Demonstration

**Pre-requisite:** Metrics Server must be running (installed by bootstrap script).

```bash
# In one terminal – watch HPA decisions
kubectl get hpa api-hpa -n nagp -w

# In another terminal – generate load
kubectl run load-gen -n nagp --rm -it \
  --image=busybox --restart=Never -- \
  /bin/sh -c "while true; do wget -q -O- http://api-service/api/records; done"
```

Observe the `REPLICAS` column in the HPA output increase above 4. Stop the load-gen pod
(Ctrl+C) and observe scale-down after the cool-down window (~5 minutes by default).

---

## 14. FinOps: Observing and Optimizing Costs

### 14.1 Baseline Resource Allocation

Configured in [k8s/base/api-deployment.yaml](../k8s/base/api-deployment.yaml):

```
CPU request: 200m  /  CPU limit: 500m
Memory request: 256Mi  /  Memory limit: 512Mi
```

With 4 pods the baseline cluster reservation is:
- CPU: 4 × 200m = **800m** reserved
- Memory: 4 × 256Mi = **1 Gi** reserved

### 14.2 Observe Utilization

Run the observation script during normal and peak traffic:

```powershell
./scripts/finops-observe.ps1 -SampleSeconds 300
```

This samples `kubectl top pod -n nagp` every 15s for 5 minutes, printing actual CPU and memory
consumption per pod. Compare these to the configured requests:

- If actual CPU is consistently <60m (30% of 200m request) → over-provisioned, reduce request.
- If actual memory is consistently <150Mi (60% of 256Mi request) → over-provisioned, reduce request.

### 14.3 Apply Optimized Profile

After confirming reduced utilization from metrics, apply the tuned overlay:

```bash
kubectl apply -k k8s/overlays/optimized
```

This patches both the Deployment resources and HPA settings without modifying base manifests.

Re-run the observation after optimization to confirm no OOMKills or throttling:
```bash
kubectl get events -n nagp --field-selector reason=OOMKilling
kubectl top pod -n nagp
```

### 14.4 Three FinOps Opportunities Implemented

| # | Opportunity | Implementation |
|---|---|---|
| 1 | **Right-size API pod resources** | Baseline requests/limits set conservatively; `overlays/optimized` reduces them post-observation, cutting reserved capacity by ~40% |
| 2 | **HPA idle scale-down** | `minReplicas` reduced from 4 → 2 in optimized overlay; cluster runs fewer pods during off-peak hours |
| 3 | **AKS cluster autoscaler** | Enabled in bootstrap with min=2 / max=6 nodes; idle nodes are deallocated by Azure, eliminating VM cost for unused capacity |
| 4 (bonus) | **Node VM SKU selection** | `Standard_D2as_v5` (AMD Epyc) provides ~20% better price-performance vs equivalent Intel D-series |
| 5 (bonus) | **Image pull policy awareness** | `imagePullPolicy: Always` only on `:latest`; versioned tags default to `IfNotPresent`, reducing unnecessary container registry bandwidth |

---

## 15. Troubleshooting

### Pods stuck in `Pending`
```bash
kubectl describe pod <pod-name> -n nagp
```
Look for `Events` at the bottom. Common causes:
- `Insufficient cpu/memory` – cluster autoscaler needs time; wait ~2 minutes or increase node count.
- `no nodes available to schedule pods` – check node status: `kubectl get nodes`.

### API pods stuck in `CrashLoopBackOff`
```bash
kubectl logs <api-pod-name> -n nagp
```
Common causes:
- DB not yet ready → wait for `postgres-0` to be `1/1 Running` first.
- Wrong `DB_PASSWORD` in Secret → recreate secret (section 10.3) and rollout restart API.

### `postgres-0` not starting
```bash
kubectl describe pod postgres-0 -n nagp
kubectl logs postgres-0 -n nagp
```
Common causes:
- PVC not bound → `kubectl get pvc -n nagp` and check if Azure Disk provisioning is pending.
- Wrong `POSTGRES_PASSWORD` in Secret → recreate secret.

### `GET /api/records` returns `500`
The readiness probe passes but the query fails. Check:
```bash
kubectl exec -n nagp postgres-0 -- psql -U appuser -d appdb -c "SELECT * FROM products;"
```
If table is missing, the init script did not run. This happens if the PVC already existed without
data. Delete and recreate (see section 4.2).

### Ingress returns `404`
```bash
kubectl describe ingress api-ingress -n nagp
kubectl get endpoints api-service -n nagp
```
- If endpoints are empty → API pods are not ready. Check readiness probe failures.
- If host header is wrong → ensure you are passing `-H "Host: nagp-api.local"` or your hosts file is updated.

### HPA shows `<unknown>/70%` for CPU
Metrics Server is not running or not yet scraped:
```bash
kubectl get deployment metrics-server -n kube-system
kubectl top nodes
```
Wait ~60s after deployment for first metrics collection.

---

## 16. Security Notes

| Topic | What Is Done |
|---|---|
| Passwords | Stored only in Kubernetes Secrets; never in YAML committed to git |
| DB network isolation | `postgres` Service is `ClusterIP` – zero external exposure |
| Inter-tier wiring | API uses DNS name `postgres`, not pod IP; no hardcoded addresses |
| Container runtime | `python:3.12-slim` reduces attack surface vs full Debian |
| Image pull | `Always` ensures no stale cached images with vulnerabilities run silently |
| RBAC for CI/CD | Azure service principal scoped to resource group only (Contributor role) |
| Secrets in pipeline | All sensitive values stored in GitHub Secrets; never appear in workflow logs |

**Recommended hardening for production (beyond assignment scope):**
- Enable Azure Key Vault CSI driver and source secrets from Key Vault.
- Add Network Policies to restrict pod-to-pod traffic within the namespace.
- Add `securityContext.runAsNonRoot: true` and `readOnlyRootFilesystem: true` to container specs.
- Enable Azure Defender for Containers.
