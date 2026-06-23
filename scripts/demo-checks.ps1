
$ErrorActionPreference = "Stop"

$Namespace = "nagp"
$Deployment = "api"
$ApiUrl = "http://nagp-api.test/api/records?format=json"

Write-Host "#####################################################################################################" -ForegroundColor Green
Write-Host "1) Cluster objects"

kubectl get all -n $Namespace

Write-Host "#####################################################################################################" -ForegroundColor Green
kubectl get ingress -n $Namespace

Write-Host "#####################################################################################################" -ForegroundColor Green
kubectl get pvc -n $Namespace

Write-Host "#####################################################################################################" -ForegroundColor Green
kubectl get hpa -n $Namespace



Write-Host "#####################################################################################################" -ForegroundColor Green

Write-Host "2) API call"

$recordsJson = curl.exe -s $ApiUrl
Write-Host $recordsJson

Write-Host "#####################################################################################################" -ForegroundColor Green

Write-Host "3) Self-healing API"

$apiPod = kubectl get pod -n $Namespace -l app=api -o jsonpath='{.items[0].metadata.name}'

Write-Host "Deleting API pod: $apiPod"

kubectl delete pod $apiPod -n $Namespace

Start-Sleep -Seconds 10

kubectl get pod -n $Namespace -l app=api

Write-Host "#####################################################################################################" -ForegroundColor Green

Write-Host "4) Self-healing DB + persistence"

$dbPod = kubectl get pod -n $Namespace -l app=postgres -o jsonpath='{.items[0].metadata.name}'

Write-Host "DB pod before delete: $dbPod"

kubectl delete pod $dbPod -n $Namespace

kubectl wait --for=delete pod/$dbPod -n $Namespace --timeout=60s

kubectl wait `
    --for=condition=Ready `
    pod `
    -l app=postgres `
    -n $Namespace `
    --timeout=120s

$newDbPod = kubectl get pod -n $Namespace -l app=postgres -o jsonpath='{.items[0].metadata.name}'

Write-Host "DB pod after recovery: $newDbPod"

kubectl get pod -n $Namespace -l app=postgres -o wide

Write-Host "OK: Database pod self-healed." -ForegroundColor Green

Write-Host "#####################################################################################################" -ForegroundColor Green

Write-Host "Verifying DB data persistence..."

$recordsJson = curl.exe -s $ApiUrl

if (-not $recordsJson) {
    throw "Failed to retrieve records from API."
}

$records = $recordsJson | ConvertFrom-Json

$expectedProducts = @(
    "Laptop Pro 14",
    "Wireless Mouse",
    "Desk Chair",
    "Standing Desk",
    "Notebook Set",
    "Water Bottle",
    "Noise Cancelling Headphones",
    "LED Desk Lamp"
)

$missingProducts = @()

foreach ($product in $expectedProducts) {

    $exists = $records.data | Where-Object {
        $_.name -eq $product
    }

    if (-not $exists) {
        $missingProducts += $product
    }
}

if ($missingProducts.Count -gt 0) {

    throw ("Persistence check failed. Missing products: " +
        ($missingProducts -join ", "))
}

Write-Host "OK: Data persistence verified." -ForegroundColor Green

Write-Host "#####################################################################################################" -ForegroundColor Green

Write-Host "5) Rolling Update Demonstration"

Write-Host "Triggering rollout restart using latest image tag..."

kubectl rollout restart deployment/$Deployment -n $Namespace

if ($LASTEXITCODE -ne 0) {
    throw "Failed to start rollout restart."
}

$rolloutTimeoutMinutes = 10
$pollIntervalSeconds = 10

$deadline = (Get-Date).AddMinutes($rolloutTimeoutMinutes)
$rolloutComplete = $false

while ((Get-Date) -lt $deadline) {

    $deploymentJson = kubectl get deployment `
        $Deployment `
        -n $Namespace `
        -o json | ConvertFrom-Json

    $desiredReplicas = [int]$deploymentJson.spec.replicas

    $updatedReplicas = 0
    if ($null -ne $deploymentJson.status.updatedReplicas) {
        $updatedReplicas = [int]$deploymentJson.status.updatedReplicas
    }

    $availableReplicas = 0
    if ($null -ne $deploymentJson.status.availableReplicas) {
        $availableReplicas = [int]$deploymentJson.status.availableReplicas
    }

    $readyReplicas = 0
    if ($null -ne $deploymentJson.status.readyReplicas) {
        $readyReplicas = [int]$deploymentJson.status.readyReplicas
    }

    Write-Host (
        "Desired={0} Updated={1} Ready={2} Available={3}" -f `
        $desiredReplicas,
        $updatedReplicas,
        $readyReplicas,
        $availableReplicas
    )

    $progressCondition = $deploymentJson.status.conditions |
        Where-Object {
            $_.type -eq "Progressing"
        }

    if ($progressCondition) {

        if (
            $progressCondition.status -eq "False" -and
            $progressCondition.reason -eq "ProgressDeadlineExceeded"
        ) {

            Write-Host "Deployment rollout failed." -ForegroundColor Red
            break
        }
    }

    if (
        $updatedReplicas -eq $desiredReplicas -and
        $availableReplicas -eq $desiredReplicas -and
        $readyReplicas -eq $desiredReplicas
    ) {
        $rolloutComplete = $true
        break
    }

    Start-Sleep -Seconds $pollIntervalSeconds
}

if (-not $rolloutComplete) {

    Write-Host "Running final rollout verification..."

    kubectl rollout status `
        deployment/$Deployment `
        -n $Namespace `
        --timeout=60s

    if ($LASTEXITCODE -eq 0) {
        $rolloutComplete = $true
    }
}

if (-not $rolloutComplete) {

    Write-Host "Rolling back deployment..." -ForegroundColor Yellow

    kubectl rollout undo deployment/$Deployment -n $Namespace

    kubectl rollout status `
        deployment/$Deployment `
        -n $Namespace `
        --timeout=300s

    throw "Deployment rollout failed and rollback completed."
}

Write-Host "OK: Rolling update completed successfully." -ForegroundColor Green

Write-Host "#####################################################################################################" -ForegroundColor Green

Write-Host "6) HPA Demonstration"

Write-Host "Run load test separately and observe scaling."

kubectl get hpa -n $Namespace -w

