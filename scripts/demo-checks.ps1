$ErrorActionPreference = "Stop"

Write-Host "1) Cluster objects"
kubectl get all -n nagp
kubectl get ingress -n nagp
kubectl get pvc -n nagp
kubectl get hpa -n nagp

Write-Host "2) API call (replace HOST)"
Write-Host "curl http://nagp-api.test/api/records"

Write-Host "3) Self-healing API"
$apiPod = kubectl get pod -n nagp -l app=api -o jsonpath='{.items[0].metadata.name}'
kubectl delete pod $apiPod -n nagp
Start-Sleep -Seconds 5
kubectl get pod -n nagp -l app=api

Write-Host "4) Self-healing DB + persistence"
$dbPod = kubectl get pod -n nagp -l app=postgres -o jsonpath='{.items[0].metadata.name}'
Write-Host "DB pod before delete: $dbPod"
kubectl delete pod $dbPod -n nagp
kubectl wait --for=delete pod/$dbPod -n nagp --timeout=20s
kubectl wait --for=condition=Ready pod -n nagp -l app=postgres --timeout=20s
$newDbPod = kubectl get pod -n nagp -l app=postgres -o jsonpath='{.items[0].metadata.name}'
Write-Host "DB pod after recovery:  $newDbPod"
if ($newDbPod -eq $dbPod) {
	Write-Host "WARNING: Pod name did not change. Check rollout status manually." -ForegroundColor Yellow
} else {
	Write-Host "OK: Old DB pod deleted and new DB pod created." -ForegroundColor Green
}
kubectl get pod -n nagp -l app=postgres -o wide

Write-Host "Verifying DB data persistence via API..."
$recordsJson = curl.exe -s "http://nagp-api.test/api/records?format=json"
if (-not $recordsJson) {
	throw "Failed to fetch records from API for persistence verification."
}

$records = $recordsJson | ConvertFrom-Json
$actualCount = [int]$records.count
Write-Host "Record count from API: $actualCount"

$expectedProducts = @(
	'Laptop Pro 14',
	'Wireless Mouse',
	'Desk Chair',
	'Standing Desk',
	'Notebook Set',
	'Water Bottle',
	'Noise Cancelling Headphones',
	'LED Desk Lamp'
)

$missingProducts = @()
foreach ($product in $expectedProducts) {
	$exists = $records.data | Where-Object { $_.name -eq $product }
	if (-not $exists) {
		$missingProducts += $product
	}
}

if ($missingProducts.Count -gt 0) {
	throw "Data persistence check FAILED. Missing products: $($missingProducts -join ', ')"
}

Write-Host "OK: Data persistence verified. Expected seed records are present." -ForegroundColor Green

Write-Host "5) Rolling update demonstration"
kubectl -n nagp set image deployment/api api=nagpacr.azurecr.io/nagp-api:latest

$maxRestartThreshold = 5
$rolloutTimeoutMinutes = 5
$pollSeconds = 10
$rolloutDeadline = (Get-Date).AddMinutes($rolloutTimeoutMinutes)
$rolloutComplete = $false

while ((Get-Date) -lt $rolloutDeadline) {
	$podList = (kubectl get pod -n nagp -l app=api -o json | ConvertFrom-Json).items
	foreach ($pod in $podList) {
		$restartCount = 0
		if ($pod.status.containerStatuses) {
			$restartCount = ($pod.status.containerStatuses | Measure-Object -Property restartCount -Sum).Sum
		}

		$readyCondition = $pod.status.conditions | Where-Object { $_.type -eq 'Ready' } | Select-Object -First 1
		$isReady = $readyCondition -and $readyCondition.status -eq 'True'

		if ($restartCount -ge $maxRestartThreshold -and -not $isReady) {
			Write-Host "Deleting unstable pod $($pod.metadata.name) (restartCount=$restartCount)" -ForegroundColor Yellow
			kubectl delete pod $pod.metadata.name -n nagp --grace-period=0 --force
		}
	}

	$deployment = kubectl get deployment api -n nagp -o json | ConvertFrom-Json
	$desiredReplicas = [int]$deployment.spec.replicas
	$updatedReplicas = if ($null -ne $deployment.status.updatedReplicas) { [int]$deployment.status.updatedReplicas } else { 0 }
	$availableReplicas = if ($null -ne $deployment.status.availableReplicas) { [int]$deployment.status.availableReplicas } else { 0 }

	if ($updatedReplicas -eq $desiredReplicas -and $availableReplicas -eq $desiredReplicas) {
		$rolloutComplete = $true
		break
	}

	Start-Sleep -Seconds $pollSeconds
}

if (-not $rolloutComplete) {
	kubectl -n nagp rollout status deployment/api --timeout=30s
	if ($LASTEXITCODE -eq 0) {
		$rolloutComplete = $true
	}
}

if (-not $rolloutComplete) {
	Write-Host "Rollout failed to converge in $rolloutTimeoutMinutes minutes. Rolling back..." -ForegroundColor Yellow
	kubectl -n nagp rollout undo deployment/api
	throw "Deployment/api rollout failed and was rolled back."
}

Write-Host "OK: Rolling update completed with healthy pods." -ForegroundColor Green

# Write-Host "6) HPA demonstration (run load separately)"
# kubectl get hpa -n nagp -w
