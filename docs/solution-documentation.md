
# Comprehensive Documentation

## 1) Requirement Understanding
The assignment requires a Kubernetes-based multi-tier architecture on Azure with:
- One API/microservice tier that fetches data from a database.
- One database tier with 5–10 preloaded records.
- API external access via Ingress.
- DB internal-only access.
- Rolling updates, self-healing, HPA for API.
- DB persistence after pod recreation.
- ConfigMap-driven configuration and Secret-driven password handling.
- FinOps controls and optimization via observed metrics.

## 2) Assumptions
- Azure AKS is the Kubernetes hosting platform.
- NGINX Ingress Controller is used for external ingress.
- PostgreSQL is deployed in-cluster as a StatefulSet.
- One namespace (`nagp`) is sufficient for assignment scope.
- HTTPS/TLS is optional for assignment demo but can be added with cert-manager.
- A Docker Hub repository is available to push the API image.

## 3) Solution Overview
### Architecture
- **API Tier**: FastAPI Deployment (`4` replicas), rolling updates, readiness/liveness/startup probes, resource requests/limits, HPA-enabled.
- **DB Tier**: PostgreSQL StatefulSet (`1` replica), PVC-backed storage, ClusterIP service, SQL init script from ConfigMap.
- **Connectivity**: API resolves DB via Kubernetes Service DNS name (`postgres`). No Pod IP coupling.
- **Exposure**: API exposed through Ingress (`api-ingress`) only.
- **Configuration and Secrets**:
  - ConfigMap: DB host/port/name/user and app runtime config.
  - Secret: DB password values (`DB_PASSWORD`, `POSTGRES_PASSWORD`).

### Kubernetes Objects
- Namespace: `nagp`
- ConfigMaps: `api-config`, `db-init-sql`
- Secret: `db-secret`
- Services: `api-service` (ClusterIP), `postgres` (ClusterIP)
- Workloads: `api` (Deployment), `postgres` (StatefulSet)
- Ingress: `api-ingress` (external)
- HPA: `api-hpa`
- PDB: `api-pdb`

### Delivery Flow
- Build image from `src/api`.
- Push image to Docker Hub.
- Deploy AKS prerequisites and ingress.
- Apply `kustomize` overlay (`prod` or `optimized`).
- Validate and demonstrate required scenarios.

## 4) Justification for Resources Utilized
- **AKS**: Native Azure Kubernetes platform with autoscaling and enterprise integrations.
- **FastAPI**: Lightweight and high-performance API framework suitable for demo and production patterns.
- **PostgreSQL StatefulSet + PVC**: Meets explicit persistence and self-healing database requirements.
- **NGINX Ingress**: Simple, common ingress option for assignment-level external exposure.
- **Azure Container Registry (ACR)**: Native Azure image registry; integrated with AKS via managed identity — no Docker Hub credentials or imagePullSecrets required.
- **ConfigMap + Secret split**: Ensures clear separation of non-sensitive and sensitive configuration.
- **HPA + requests/limits**: Enables both performance elasticity and cost control.
- **Overlays (`prod`, `optimized`)**: Supports metric-driven optimization without modifying base manifests.

## 5) Requirement-to-Implementation Mapping
- API externally accessible: `k8s/base/ingress.yaml`
- API pod count = 4: `k8s/base/api-deployment.yaml`
- API rolling updates: `k8s/base/api-deployment.yaml`
- API HPA: `k8s/overlays/prod/hpa.yaml`
- API config externalization via ConfigMap: `k8s/base/api-configmap.yaml`
- DB internal-only: `k8s/base/db-service.yaml` (ClusterIP)
- DB persistence: `k8s/base/db-statefulset.yaml` PVC template
- DB self-healing: StatefulSet controller behavior
- DB secret usage: `k8s/base/db-secret.yaml`
- No Pod IP communication: API uses `DB_HOST=postgres`

## 6) Validation Approach
- API functional test via Ingress endpoint.
- Delete API pod and verify recreation.
- Delete DB pod and verify recreation + data retained.
- Execute rolling update and monitor rollout status.
- Generate load and observe HPA scale-out/scale-in.
- Capture `kubectl top` and optimize with `k8s/overlays/optimized`.
