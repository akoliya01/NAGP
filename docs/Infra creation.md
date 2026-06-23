

## 1. Deploy to Azure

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

- host: `nagp-api.test`

### Option A: Use your hosts file for local testing

On Windows, add this line to:

`C:\Windows\System32\drivers\etc\hosts`

```text
<INGRESS_EXTERNAL_IP>    nagp-api.test
```


---

## 5. Open the API in the browser

Once DNS or hosts mapping is ready, open:

```text
http://nagp-api.test/api/records
```

In a browser, this now renders a user-friendly HTML table.
For raw JSON, use:

```text
http://nagp-api.test/api/records?format=json
```

---
