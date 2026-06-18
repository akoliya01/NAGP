# NAGP AKS Multi-Tier Kubernetes Assignment

## Submission Links (Update Before Final Submission)
- Repository URL: https://github.com/<your-org>/<your-repo>
- ACR URL: <your-acr-name>.azurecr.io/nagp-api
- Service API URL: http://<your-ingress-host>/api/records
- Screen Recording URL: https://<your-video-link>

## Deployment Architecture

**Network:**
- API tier: FastAPI microservice (4 pods behind ClusterIP service)
- DB tier: PostgreSQL (1 pod via StatefulSet with PVC)
- Ingress: NGINX LoadBalancer service with single public IP (port 80 only)
- Nodes: Private-only, no public IPs (accessible only via load balancer)

**Scaling:**
- API: Horizontal Pod Auto-scaling based on CPU/memory
- Nodes: Cluster auto-scaler (2-6 nodes, Standard_D2as_v5)

**Access:**
- External: `http://nagp-api.test` (via DNS/hosts file mapping to ingress IP)
- Internal: K8s service discovery (`postgres` for database, `api-service` for API)

## Architecture Diagrams

### Network Flow Diagram
```
┌─────────────────────────────────────────────────────────────────────────┐
│ INTERNET                                                                  │
│ User Browser: http://nagp-api.test/api/records                         │
└─────────────────────────────────────┬───────────────────────────────────┘
                                      │
                        ┌─────────────▼──────────────┐
                        │ Azure Public IP             │
                        │ 20.72.135.119:80            │
                        │ (Load Balancer Front-end)   │
                        └─────────────┬────────────────┘
                                      │
                        ╔═════════════▼═════════════╗
                        ║   AKS CLUSTER (Private)    ║
                        ║                            ║
         ┌──────────────╫────────────────────────╮  ║
         │              ║                        │  ║
    ┌────▼─────┐    ┌────▼──────────────────────▼──▼──┐
    │ Ingress  │    │ API Service (ClusterIP)         │
    │NGINX-LB  │───►│ nagp:80                         │
    │(NodePort)│    │                                  │
    │ :30921   │    ├──────────────────────────────────┤
    └──────────┘    │ API Deployment (4 Pods)         │
                    │ • api-d669b5488-99zmb           │
                    │ • api-d669b5488-hvhjp           │
                    │ • api-d669b5488-n446t           │
                    │ • api-d669b5488-x2xlj           │
                    │ (FastAPI :8000, CPU/Mem limited)│
                    └────────────┬──────────────────────┘
                                 │ DB_HOST=postgres,
                                 │ DB_PORT=5432,
                                 │ DB_NAME=appdb,
                                 │ DB_USER=appuser
                                 │
                    ┌────────────▼──────────────┐
                    │ DB Service (ClusterIP)    │
                    │ postgres:5432             │
                    │                           │
                    ├───────────────────────────┤
                    │ PostgreSQL StatefulSet    │
                    │ • postgres-0             │
                    │ (1 Pod, :5432)           │
                    │ PVC: 5Gi (data)          │
                    └───────────────────────────┘
        ║                                        ║
        ║  Private Cluster (no external access  ║
        ║  to pods except via ingress)          ║
        ╚════════════════════════════════════════╝
```

### End-to-End Request Flow
```
1. EXTERNAL REQUEST
   Browser → GET /api/records?format=json
   ↓
2. INGRESS ROUTING
   Ingress → nagp-api.test:80 → api-service:80
   ↓
3. LOAD BALANCING (Round-Robin)
   api-service → selects pod (api-d669b5488-*)
   ↓
4. API POD PROCESSING
   Pod → /api/records endpoint
   → Lazy DB pool init (if needed)
   → Query database
   ↓
5. DATABASE QUERY
   psycopg3 pool → PostgreSQL:5432
   → SELECT * FROM products ORDER BY id
   → Returns 8 seed rows
   ↓
6. RESPONSE
   Pod → JSON: {"count": 8, "data": [...]}
   → api-service → Ingress → Public IP → Browser (200 OK)
```

### ACR Build & Push Workflow
```
┌──────────────────────────────────────────────────────────┐
│ CI/CD Pipeline: GitHub Actions / Local Build             │
└──────────┬───────────────────────────────────────────────┘
           │
    ┌──────▼──────────┐
    │ Docker Build    │       (Dockerfile in src/api)
    │ src/api → image │       • Base: python:3.12-slim
    │ nagp-api:latest │       • Copy requirements.txt
    │                 │       • pip install -r requirements.txt
    └────────┬────────┘       • Copy app source
             │                • EXPOSE 8000
    ┌────────▼──────────────────┐
    │ ACR Login                 │
    │ az acr login              │
    │ --name nagpacr            │
    └────────┬───────────────────┘
             │
    ┌────────▼──────────────────────────────────┐
    │ Docker Push to ACR                         │
    │ docker push                                │
    │ nagpacr.azurecr.io/                       │
    │ nagp-api:latest                           │
    └────────┬──────────────────────────────────┘
             │
    ┌────────▼──────────────────────────────────┐
    │ ACR Repository                             │
    │ nagpacr.azurecr.io                        │
    │ ├── Repository: nagp-api                  │
    │ │   ├── Tag: latest                       │
    │ │   │   └── (8 seed rows for products)    │
    │ │   └── Image SHA: <digest>               │
    │ └── Access: Private (via AKS managed ID)  │
    └────────┬──────────────────────────────────┘
             │
    ┌────────▼──────────────────────────────────┐
    │ AKS kubectl apply -k k8s/overlays/prod    │
    │ ├── ImagePullSecret: acr-auth             │
    │ │   └── Pulls nagpacr.azurecr.io/nagp-api│
    │ └── Deployment: api (4 replicas)          │
    │     └── Image: nagpacr.azurecr.io/...    │
    │         Container runs on :8000           │
    └────────────────────────────────────────────┘
```

### Scaling Architecture
```
┌──────────────────────────────────────────────────────────┐
│ Horizontal Pod Autoscaler (HPA)                          │
│ Target: api-hpa → Deployment/api                        │
│                                                          │
│ Current Config (Optimized):                             │
│ • Min Replicas: 2                                       │
│ • Max Replicas: 8                                       │
│ • CPU Target: 65% utilization                           │
│ • Memory Target: 70% utilization                        │
│ • Current Usage: CPU 1%, Memory 22% → Scale to 2 pods  │
└──────────────────────────────────────────────────────────┘
                           │
        ┌──────────────────┴──────────────────┐
        │                                     │
  ┌─────▼────────┐                   ┌──────▼──────────┐
  │ Scale UP      │                   │ Scale DOWN      │
  │ When > target │                   │ When < target   │
  │ Max: 8 pods   │                   │ Min: 2 pods     │
  └───────────────┘                   └─────────────────┘

┌──────────────────────────────────────────────────────────┐
│ Cluster Autoscaler                                       │
│ (Adjusts node count based on pod requests)              │
│ • Current Nodes: 2 (vmss000000, vmss000001)             │
│ • Min Nodes: 2   • Max Nodes: 6                         │
│ • VM SKU: Standard_D2as_v5 (2 vCPU, 8 GB RAM)           │
└──────────────────────────────────────────────────────────┘
```

### Data Persistence & Self-Healing
```
┌────────────────────────────────────────────┐
│ StatefulSet: postgres-0                    │
│ Replica: 1 (single database pod)           │
├────────────────────────────────────────────┤
│ PersistentVolume (PVC)                     │
│ • Size: 5Gi (managed-csi storage class)   │
│ • Data: /var/lib/postgresql/data           │
│ • 8 Seed Rows (products table)            │
│                                            │
│ On pod deletion:                           │
│ 1. StatefulSet controller detects missing │
│ 2. New postgres-0 pod automatically        │
│    created after 5 seconds                 │
│ 3. PVC re-mounted (data persisted)        │
│ 4. PostgreSQL restarts with seed data     │
└────────────────────────────────────────────┘
```

## Tech Stack
- API: Python 3.12 + FastAPI + psycopg connection pooling
- DB: PostgreSQL 16 (single pod, persistent storage)
- Container Registry: Azure Container Registry (ACR, private)
- Kubernetes: AKS (2–6 nodes, Standard_D2as_v5 VMs)
- Ingress: NGINX (public LoadBalancer, port 80 only)
- Scaling: HPA (2–8 replicas) + Cluster Autoscaler
- CI/CD: GitHub Actions (automated build/push/deploy)
- FinOps: Optimized resource requests via observed metrics

## Repository Structure
- `src/api`: application source and Dockerfile
- `k8s/base`: base Kubernetes manifests
- `k8s/overlays/prod`: production overlay with HPA and PDB
- `k8s/overlays/optimized`: FinOps-tuned overlay based on observed metrics
- `scripts`: bootstrap, demo, and FinOps observation scripts
- `docs`: requirement and solution documentation

## How to Access the API in a Browser
See [docs/azure-browser-access.md](docs/azure-browser-access.md) for the full Azure deployment and browser access flow.

**Note:** This deployment uses HTTP-only (port 80). For production, implement TLS/SSL separately.

## Build and Push Image to ACR
```bash
# Login to Azure and ACR
az login
az acr login --name <your-acr-name>

# Build and push
docker build -t <your-acr-name>.azurecr.io/nagp-api:latest ./src/api
docker push <your-acr-name>.azurecr.io/nagp-api:latest
```

## Deploy to AKS

**IMPORTANT**: Secrets are created **dynamically at deployment time**, NOT from YAML files. This prevents hardcoding credentials in git.

1. Bootstrap AKS, ACR, and ingress:
```powershell
./scripts/aks-bootstrap.ps1 -SubscriptionId "<sub-id>" -ResourceGroup "rg-nagp" -Location "eastus" -ClusterName "aks-nagp" -AcrName "nagpacr"
```

2. **Create secrets with your actual strong password** (before deploying manifests):
```powershell
# Create namespace
kubectl create namespace nagp --dry-run=client -o yaml | kubectl apply -f -

# Create secret with strong password (replace 'MyStr0ngP@ssword!' with your password)
kubectl -n nagp create secret generic db-secret `
  --from-literal=DB_PASSWORD='MyStr0ngP@ssword!' `
  --from-literal=POSTGRES_PASSWORD='MyStr0ngP@ssword!' `
  --dry-run=client -o yaml | kubectl apply -f -

# Verify secret created
kubectl get secret -n nagp db-secret
kubectl -n nagp get secret db-secret -o jsonpath='{.data.DB_PASSWORD}' | base64 -d
```

3. Deploy manifests (secret must exist first):
```bash
kubectl apply -k k8s/overlays/prod
```

4. Map host to ingress external IP and test:
```bash
curl http://<your-ingress-host>/api/records
```

## Mandatory Demonstrations
Use script:
```powershell
./scripts/demo-checks.ps1
```
Manual proof points:
- Show all Kubernetes objects running.
- Show API call returning database records.
- Delete API pod and show it self-heals.
- Delete DB pod and show it self-heals with old data retained.
- Show rolling update behavior.
- Show HPA scaling.

## FinOps Implementation
- Baseline requests/limits configured in `k8s/base/api-deployment.yaml`.
- HPA configured in `k8s/overlays/prod/hpa.yaml`.
- Observed-metrics capture script: `scripts/finops-observe.ps1`.
- Optimized tuning overlay: `k8s/overlays/optimized`.

## Infrastructure Cleanup and Fresh Redeployment

To delete the entire infrastructure and redeploy cleanly (useful for removing orphaned resources):

```powershell
# Delete all resources
az group delete --name rg-nagp --yes

# Redeploy from scratch
./scripts/aks-bootstrap.ps1 -SubscriptionId "<sub-id>" -ResourceGroup "rg-nagp" -Location "eastus" -ClusterName "aks-nagp" -AcrName "nagpacr"
```

Fresh deployments will have:
- Exactly **one public IP** for ingress (no orphans)
- HTTP-only (port 80) — no HTTPS overhead for development
- Nodes as private-only (secure by default)

## Security Notes

**Secret Management Best Practice:**
- ✅ **Secrets are created dynamically** via `kubectl create secret` at deployment time
- ✅ **No hardcoded passwords in git** — see `k8s/base/db-secret.yaml` (commented template only)
- ✅ **Password set at cluster deployment** using strong values (e.g., `MyStr0ngP@ssword!`)
- ✅ **Secrets stored as Kubernetes Secret objects** (base64 encoded, etcd encrypted)
- ⚠️ **For production**, use Azure Key Vault + External Secrets Operator instead

**Infrastructure Security:**
- Database service is `ClusterIP` only (no external exposure)
- API uses Service DNS name (`postgres`) instead of Pod IP
- All workloads isolated in `nagp` namespace
- RBAC: Pods authenticate to ACR via managed identity

## CI/CD
GitHub Actions workflow at `.github/workflows/build-push-deploy.yml`:
- Builds image from `src/api`
- Pushes image to ACR (`<your-acr-name>.azurecr.io/nagp-api`)
- Deploys to AKS using `kubectl apply -k`

Required GitHub Secrets:
- `AZURE_CREDENTIALS`
- `ACR_NAME`
- `AKS_RESOURCE_GROUP`
- `AKS_CLUSTER_NAME`

---

## 🔍 Reviewer Checklist

Use this checklist to validate all requirements are met:

### Infrastructure & Deployment ✅
- [ ] **Kubernetes Cluster**: AKS cluster running (2–6 nodes, Standard_D2as_v5)
  - Command: `kubectl get nodes`
  - Expected: 2+ nodes in Ready state
  
- [ ] **Container Registry**: Images pushed to ACR
  - Command: `az acr repository list --name nagpacr`
  - Expected: nagp-api repository with latest tag
  
- [ ] **Namespacing**: Resources isolated in `nagp` namespace
  - Command: `kubectl get ns nagp`
  - Expected: Active namespace

- [ ] **Ingress**: Public IP accessible at port 80
  - Command: `kubectl get svc -n nagp ingress-nginx-controller | grep EXTERNAL-IP`
  - Expected: Public IP (e.g., 20.72.135.119)

### API Deployment (4 Pods) ✅
- [ ] **Replicas Running**: All 4 pods healthy
  - Command: `kubectl get pods -n nagp -l app=api`
  - Expected: 4/4 Running, status Ready = True
  
- [ ] **Health Probes**: Startup, liveness, readiness passing
  - Command: `kubectl describe pod <pod-name> -n nagp | grep -A2 Probes`
  - Expected: All probes successful with 0 failures
  
- [ ] **Resource Requests Set**: CPU 120m, Memory 192Mi (optimized)
  - Command: `kubectl get deploy api -n nagp -o jsonpath='{.spec.template.spec.containers[0].resources}'`
  - Expected: `{"limits":{"cpu":"350m","memory":"384Mi"},"requests":{"cpu":"120m","memory":"192Mi"}}`
  
- [ ] **No Throttling**: Pod restarts = 0
  - Command: `kubectl get pods -n nagp -l app=api -o jsonpath='{.items[*].status.containerStatuses[0].restartCount}'`
  - Expected: All zeros (0 0 0 0)

### Database Deployment (PostgreSQL) ✅
- [ ] **StatefulSet**: postgres-0 running with PVC
  - Command: `kubectl get statefulset -n nagp`
  - Expected: 1/1 Ready
  
- [ ] **Persistence**: PVC mounted (5Gi)
  - Command: `kubectl get pvc -n nagp`
  - Expected: db-data claim, status Bound, 5Gi capacity
  
- [ ] **Seed Data**: 8 product rows inserted
  - Command: `kubectl exec -n nagp postgres-0 -- psql -U appuser -d appdb -c "SELECT count(*) FROM products;"`
  - Expected: count = 8
  
- [ ] **Password Sync**: DB connects with secret password
  - Command: `kubectl -n nagp exec postgres-0 -- psql -U appuser -d appdb -c "SELECT 1;"`
  - Expected: SELECT returns 1 (no auth error)

### API Functionality ✅
- [ ] **Records Endpoint**: Returns JSON with product data
  - Command: `kubectl run -n nagp test-curl --image=curlimages/curl --rm -it --restart=Never -- curl http://api-service/api/records?format=json`
  - Expected: HTTP 200, JSON response with count=8, 8 product rows
  
- [ ] **Health Endpoint (Live)**: Non-blocking, always 200
  - Command: `curl http://<ingress-ip>/health/live`
  - Expected: HTTP 200 (immediate, before DB connection)
  
- [ ] **Health Endpoint (Ready)**: DB connection check, 200/503
  - Command: `curl http://<ingress-ip>/health/ready`
  - Expected: HTTP 200 (DB ready) or 503 (DB unavailable)

### Scaling & Self-Healing ✅
- [ ] **HPA Status**: Min 2, Max 8 replicas, targets 65% CPU / 70% memory
  - Command: `kubectl get hpa api-hpa -n nagp -o wide`
  - Expected: MINPODS=2, MAXPODS=8, TARGETS showing CPU/memory percentages
  
- [ ] **Pod Auto-Recovery**: Delete pod, verify auto-restart
  - Commands:
    ```bash
    kubectl delete pod <api-pod-name> -n nagp
    kubectl get pods -n nagp -l app=api  # Check new pod created
    ```
  - Expected: New pod created within 10 seconds, Ready status restored
  
- [ ] **DB Data Persistence**: Delete postgres-0, verify data retained
  - Commands:
    ```bash
    kubectl delete pod postgres-0 -n nagp
    sleep 5
    kubectl exec -n nagp postgres-0 -- psql -U appuser -d appdb -c "SELECT count(*) FROM products;"
    ```
  - Expected: New pod created, count = 8 (data persisted via PVC)

### Rolling Update Safety ✅
- [ ] **Zero Downtime**: maxUnavailable = 0 protects 4 pods
  - Command: View [k8s/base/api-deployment.yaml](k8s/base/api-deployment.yaml#L8-L11)
  - Expected: `maxUnavailable: 0`, `maxSurge: 1`
  
- [ ] **Rollout Completion**: Demo script monitors progress
  - Command: `./scripts/demo-checks.ps1`
  - Expected: Rollout completes within 5 minutes, all pods Ready

### FinOps Optimization ✅
- [ ] **Baseline Metrics Captured**: Script records CPU/memory usage
  - Command: `./scripts/finops-observe.ps1 -SampleSeconds 60`
  - Expected: Output shows CPU 2–30m, memory 42–44Mi per pod
  
- [ ] **Optimized Profile Applied**: Resources reduced 25–40%
  - Command: `kubectl get deploy api -n nagp -o jsonpath='{.spec.template.spec.containers[0].resources}'`
  - Expected: CPU 120m/350m, Memory 192Mi/384Mi (vs baseline 200m/500m, 256Mi/512Mi)
  
- [ ] **Cost Savings Documented**: finops.md includes annual estimates
  - View: [docs/finops.md](docs/finops.md)
  - Expected: Annual cluster savings ~$60 documented, no throttling observed

### Documentation ✅
- [ ] **Solution Documentation**: All requirements addressed
  - View: [docs/solution-documentation.md](docs/solution-documentation.md)
  - Check: All **MUST** and **SHOULD** criteria marked complete
  
- [ ] **Architecture Guide**: Deployment decisions explained
  - View: [docs/GUIDE.md](docs/GUIDE.md)
  - Check: Sections 1–13 covering design, operations, scaling, rollout
  
- [ ] **FinOps Plan**: Cost optimization documented
  - View: [docs/finops.md](docs/finops.md)
  - Check: 5 optimization opportunities + observed metrics + cost projections
  
- [ ] **Browser Access Guide**: Testing instructions provided
  - View: [docs/azure-browser-access.md](docs/azure-browser-access.md)
  - Check: Steps for mapping host, testing external access, proxy troubleshooting

### Network & Security ✅
- [ ] **Namespace Isolation**: All resources in `nagp` namespace
  - Command: `kubectl get all -n nagp`
  - Expected: All nagp resources listed (no spillover into default)
  
- [ ] **Service Discovery**: DB service accessible by DNS name
  - Command: `kubectl exec -n nagp <api-pod> -- nslookup postgres`
  - Expected: postgres resolves to ClusterIP (internal address)
  
- [ ] **No External DB Access**: PostgreSQL service is ClusterIP only
  - Command: `kubectl get svc -n nagp postgres`
  - Expected: TYPE=ClusterIP (not LoadBalancer or NodePort)
  
- [ ] **Secret Management**: DB password via kubectl create (NOT YAML files)
  - Command: `kubectl get secret -n nagp db-secret`
  - Expected: Secret exists with DATA=2 (DB_PASSWORD, POSTGRES_PASSWORD)
  - ✅ Verify: `kubectl -n nagp get secret db-secret -o jsonpath='{.data.DB_PASSWORD}' | base64 -d` returns actual password
  - ⚠️ Note: k8s/base/db-secret.yaml is a template only (commented out, not used)

---

## Quick Validation Commands

Run these to validate the entire deployment in <30 seconds:

```powershell
# 1. Check all pods running
kubectl get pods -n nagp

# 2. Verify 8 seed rows in database
kubectl exec -n nagp postgres-0 -- psql -U appuser -d appdb -c "SELECT count(*) FROM products;"

# 3. Test API endpoint (cluster-internal)
kubectl run -n nagp test-curl --image=curlimages/curl --rm -it --restart=Never -- curl http://api-service/api/records?format=json

# 4. Check HPA status
kubectl get hpa api-hpa -n nagp

# 5. Verify optimized resources applied
kubectl get deploy api -n nagp -o jsonpath='{.spec.template.spec.containers[0].resources}'
```

Expected output summary:
- 5 pods running (4 api + 1 postgres)
- count = 8
- HTTP 200 JSON response with 8 products
- HPA: REPLICAS=2–8, CPU targets 65%
- Resources: cpu 120m/350m, memory 192Mi/384Mi
