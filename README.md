# NAGP AKS Multi-Tier Kubernetes Assignment

## Submission Links (Update Before Final Submission)
- Repository URL: https://github.com/akoliya01/NAGP/tree/main
- ACR URL: nagpacr.azurecr.io/nagp-api
- Service API URL: http://nagp-api.test/api/records
- Screen Recording URL: https://drive.google.com/drive/folders/1RB3fqzjfK9YNCVaxzCje9lrf4eZuoyeF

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
                        │            │
                        │ (Load Balancer Front-end)   │
                        └─────────────┬────────────────┘
                                      │
                        ╔═════════════▼═════════════╗
                        ║   AKS CLUSTER (Private)    ║
                        ║                            ║
         ┌──────────────╫────────────────────────╮  ║
         │              ║                        │  ║
    ┌────▼─────┐    ┌────▼──────────────────────▼──▼──┐
    │ Ingress  │    │ API Service (ClusterIP)          │
    │NGINX-LB  │───►│ nagp:80                          │
    │(NodePort)│    │                                  │
    │ :31085   │    ├──────────────────────────────────┤
    └──────────┘    │ API Deployment (4 Pods)          │
                    │ • api-*-*           │
                    │ • api-*-*           │
                    │ • api-*-*           │
                    │ • api-*-*           │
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
   api-service → selects pod (api-*-*)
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
│                     Local Build             │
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
- FinOps: Optimized resource requests via observed metrics

## Repository Structure
- `src/api`: application source and Dockerfile
- `k8s/base`: base Kubernetes manifests
- `k8s/overlays/prod`: production overlay with HPA and PDB
- `k8s/overlays/optimized`: FinOps-tuned overlay based on observed metrics
- `scripts`: bootstrap, demo, and FinOps observation scripts

## How to Access the API in a Browser

http://nagp-api.test/api/records

**Note:** This deployment uses HTTP-only (port 80). For production, implement TLS/SSL separately.

## Build and Push Image to ACR
```bash
# Login to Azure and ACR
az login
az acr login --name nagpacr

# Build and push
docker build -t nagpacr.azurecr.io/nagp-api:latest ./src/api
docker push nagpacr.azurecr.io/nagp-api:latest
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
kubectl -n nagp get secret db-secret -o jsonpath='{.data.DB_PASSWORD}'
```

3. Deploy manifests (secret must exist first):
```bash
kubectl apply -k k8s/overlays/prod
```

4. Map host to ingress external IP and test:
```bash
curl http://nagp-api.test/api/records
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

---
