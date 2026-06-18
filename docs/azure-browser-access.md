# Run on Azure and Access in Browser

This guide explains how to deploy the project to Azure Kubernetes Service (AKS) and how to open the API in a browser.

**Note:** This deployment uses HTTP-only (port 80) for simplicity in development. Port 443 (HTTPS) is not exposed. For production, add TLS/SSL certificates and configure HTTPS separately.

---

## 1. What you will run on Azure

The Azure deployment includes:

- **AKS cluster** for Kubernetes hosting
- **NGINX Ingress Controller** for external browser access
- **FastAPI API Deployment** with 4 replicas
- **PostgreSQL StatefulSet** with persistent storage
- **ConfigMap** for non-sensitive configuration
- **Secret** for database password
- **HPA** for API auto-scaling

The browser will reach the API through this path:

**Browser → Azure Load Balancer / Ingress IP → NGINX Ingress → API Service → API Pod → PostgreSQL Service → PostgreSQL Pod**

---

## 2. Prerequisites

Before deploying, make sure you have:

- Azure subscription
- Azure CLI installed
- `kubectl` installed
- `helm` installed
- Docker installed
- GitHub repository cloned locally

Also make sure you know:

- your Azure subscription ID
- your AKS resource group name
- your AKS cluster name
- your ACR name (for example `nagpacr`)

---

## 3. Deploy to Azure

### Step 1: Provision AKS and ingress

Run the bootstrap script:


./scripts/aks-bootstrap.ps1 -SubscriptionId "cd316722-ee3f-42e8-beb3-11b5e266ebbf" -ResourceGroup "rg-nagp" -Location "eastus" -ClusterName "aks-nagp" -AcrName "nagpacr"


This creates:

- AKS cluster
- Azure Container Registry (ACR)
- NGINX Ingress Controller
- Metrics Server

---

### Step 2: Build and push the API image to ACR

Run these commands before Kubernetes deployment:

```powershell
az login
az account set --subscription "cd316722-ee3f-42e8-beb3-11b5e266ebbf"
az acr login --name nagpacr

docker build -t nagpacr.azurecr.io/nagp-api:latest .\src\api
docker push nagpacr.azurecr.io/nagp-api:latest
```

If you use a different ACR name, replace `nagpacr` in both commands.

---

### Step 3: Create the database secret

Create the secret in Kubernetes:

```powershell
kubectl create namespace nagp --dry-run=client -o yaml | kubectl apply -f -
kubectl -n nagp create secret generic db-secret --from-literal=DB_PASSWORD='MyStr0ngP@ssword!' --from-literal=POSTGRES_PASSWORD='MyStr0ngP@ssword!' --dry-run=client -o yaml | kubectl apply -f -
kubectl get ns nagp
kubectl -n nagp get secret db-secret

```

---

### Step 4: Update the image reference in kustomize overlay

Because deployment uses `kubectl apply -k k8s/overlays/prod`, update the image reference in the overlay first:

- [k8s/overlays/prod/kustomization.yaml](../k8s/overlays/prod/kustomization.yaml)
- [k8s/overlays/dev/kustomization.yaml](../k8s/overlays/dev/kustomization.yaml)

Set the image name to your real ACR image, for example:

```yaml
images:
  - name: nagpacr.azurecr.io/nagp-api
    newTag: latest
```

Optional (for consistency): keep the same image value in [k8s/base/api-deployment.yaml](../k8s/base/api-deployment.yaml).

---

### Step 5: Deploy Kubernetes manifests

Apply the production overlay:

```bash
kubectl apply -k k8s/overlays/prod
```

This command deploys everything from `k8s/base` plus prod-specific resources (HPA/PDB) and overlay image settings.

---

## 4. Find the browser URL

After deployment, get the ingress external IP:

```bash
kubectl get svc -n ingress-nginx
```

Look for the `EXTERNAL-IP` of the ingress controller service.

Then map that IP to the hostname used in the ingress file:

- host: `nagp-api.local`

### Option A: Use your hosts file for local testing

On Windows, add this line to:

`C:\Windows\System32\drivers\etc\hosts`

```text
<INGRESS_EXTERNAL_IP>    nagp-api.local
```

### Option B: Use real DNS

If you own a domain name, create an A record pointing to the ingress IP and update the host in the Ingress manifest.

---

## 5. Open the API in the browser

Once DNS or hosts mapping is ready, open:

```text
http://nagp-api.local/api/records
```

In a browser, this now renders a user-friendly HTML table.
For raw JSON, use:

```text
http://nagp-api.local/api/records?format=json
```

You can also use:

```text
http://nagp-api.local/docs
```

for the FastAPI Swagger UI.

---

## 6. What the browser request does

When you open the records URL:

1. Browser sends request to the Azure ingress IP
2. NGINX Ingress routes it to the API Service
3. API pod receives the request
4. API reads the database host from ConfigMap
5. API connects to PostgreSQL using the internal Service name `postgres`
6. PostgreSQL returns data from the `products` table
7. API returns JSON response back to the browser

So the browser URL is not just opening a static page — it is calling the live API endpoint, and the API is fetching data from the database in real time.

---

## 7. Quick verification commands

Check deployed objects:

```bash
kubectl get all -n nagp
kubectl get ingress -n nagp
kubectl get pvc -n nagp
kubectl get hpa -n nagp
```

Test the endpoint from terminal:

```bash
curl http://nagp-api.local/api/records
```

If the browser opens the same URL, it should show the same JSON output.

---

## 11. Infrastructure Cleanup and Fresh Deployment

If you need to delete and redeploy the entire infrastructure (for example, to avoid orphaned public IPs):

### Delete All Resources
```powershell
# Delete the entire resource group (this deletes AKS, ACR, LB, VNets, everything)
az group delete --name rg-nagp --yes
```

**Warning:** This is irreversible. All data in the cluster database will be lost. To preserve data, backup first.

### Redeploy Fresh Infrastructure

After deletion, run the bootstrap script again:

```powershell
./scripts/aks-bootstrap.ps1 -SubscriptionId "<your-sub-id>" -ResourceGroup "rg-nagp" -Location "eastus" -ClusterName "aks-nagp" -AcrName "nagpacr"
```

This fresh deployment will:
- ✅ Create a new AKS cluster with no public IPs on nodes
- ✅ Assign **exactly one public IP** to the NGINX ingress controller (using LoadBalancer service)
- ✅ Enable only port 80 (HTTP) — no port 443 overhead
- ✅ Configure Azure LB health probe with TCP (no HTTP path dependencies)

---

### Troubleshooting

### Check Azure LB probe mode

If HTTP traffic times out but cluster-internal calls work, verify the Azure LB probe for ingress HTTP is set to TCP:



The bootstrap script `scripts/aks-bootstrap.ps1` now performs this step automatically.

### Check ingress

```bash
kubectl get ingress -n nagp
kubectl describe ingress api-ingress -n nagp
```

### Check API pod readiness

```bash
kubectl get pods -n nagp
kubectl logs deployment/api -n nagp
```

### Check database pod

```bash
kubectl get pods -n nagp -l app=postgres
kubectl logs postgres-0 -n nagp
```

### Check DNS/hosts file

Make sure `nagp-api.local` points to the ingress external IP.

---

## 9. What to include in your submission

Add these items to your README and final submission:

- repository URL
- ACR image URL
- browser URL for API access
- screen recording URL
- deployed Kubernetes objects
- API request showing database records
- pod deletion and self-healing demonstration

---

## 10. Short answer

If everything is deployed correctly, you will open this in a browser:

```text
http://nagp-api.local/api/records
```

and it will show data fetched from PostgreSQL through the API service running on AKS.
