param(
    [Parameter(Mandatory = $true)] [string]$SubscriptionId,
    [Parameter(Mandatory = $true)] [string]$ResourceGroup,
    [Parameter(Mandatory = $true)] [string]$Location,
    [Parameter(Mandatory = $true)] [string]$ClusterName,
    [Parameter(Mandatory = $true)] [string]$AcrName,
    [string]$NodeSize = "Standard_D2as_v5",
    [int]$NodeCount = 2
)

$ErrorActionPreference = "Stop"

Write-Host "Setting Azure subscription..."
az account set --subscription $SubscriptionId

Write-Host "Creating resource group..."
az group create --name $ResourceGroup --location $Location

Write-Host "Creating Azure Container Registry..."
az acr create `
  --resource-group $ResourceGroup `
  --name $AcrName `
  --sku Basic `
  --admin-enabled false

Write-Host "Creating AKS cluster..."
az aks create `
  --resource-group $ResourceGroup `
  --name $ClusterName `
  --node-count $NodeCount `
  --node-vm-size $NodeSize `
  --enable-cluster-autoscaler `
  --min-count 2 `
  --max-count 6 `
  --network-plugin azure `
  --generate-ssh-keys

Write-Host "Attaching ACR to AKS (grants AKS managed identity pull access)..."
az aks update `
  --resource-group $ResourceGroup `
  --name $ClusterName `
  --attach-acr $AcrName

Write-Host "Getting AKS credentials..."
az aks get-credentials --resource-group $ResourceGroup --name $ClusterName --overwrite-existing

Write-Host "Installing NGINX ingress controller (HTTP-only, port 80)..."
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update

helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
  --namespace ingress-nginx `
  --create-namespace `
  --set controller.replicaCount=2 `
  --set controller.service.enableHttps=false `
  --set controller.service.annotations."service\.beta\.kubernetes\.io/azure-load-balancer-health-probe-protocol"=Tcp


# Write-Host "Configuring Azure LB probe for ingress HTTP (port 80) to use TCP..."
# $NodeResourceGroup = az aks show --resource-group $ResourceGroup --name $ClusterName --query nodeResourceGroup -o tsv
# $ProbeName80 = az network lb probe list --resource-group $NodeResourceGroup --lb-name kubernetes --query "[?port==`31479`].name | [0]" -o tsv

# if (-not [string]::IsNullOrWhiteSpace($ProbeName80)) {
#     az network lb probe update `
#       --resource-group $NodeResourceGroup `
#       --lb-name kubernetes `
#       --name $ProbeName80 `
#       --set requestPath=null protocol=Tcp port=31479 | Out-Null
#     Write-Host "Updated LB probe '$ProbeName80' to TCP on port 31479."
# }
# else {
#     Write-Host "Warning: Could not find ingress HTTP probe on port 31479. You may need to update it manually after ingress IP is assigned."
# }

Write-Host "Installing metrics server (required for HPA)..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

Write-Host "Bootstrap complete."
Write-Host ""
Write-Host "ACR login server: $AcrName.azurecr.io"
Write-Host ""
Write-Host "Retrieve ingress external IP:"
kubectl get svc -n ingress-nginx
Write-Host ""
Write-Host "Next steps:"
Write-Host "1. Create namespace and secret: kubectl create namespace nagp && kubectl -n nagp create secret generic db-secret --from-literal=DB_PASSWORD='<password>' --from-literal=POSTGRES_PASSWORD='<password>'"
Write-Host "2. Deploy application: kubectl apply -k k8s/overlays/prod"
Write-Host ""
Write-Host "To DELETE and RECREATE this infrastructure (clean slate with single public IP):"
Write-Host "  az group delete --name $ResourceGroup --yes"
Write-Host "  Then re-run this bootstrap script to create fresh resources."
