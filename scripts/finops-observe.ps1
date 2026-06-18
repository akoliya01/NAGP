param(
    [int]$SampleSeconds = 300
)

$ErrorActionPreference = "Stop"

Write-Host "Capturing pod-level usage every 15s for $SampleSeconds seconds..."
$iterations = [Math]::Floor($SampleSeconds / 15)

for ($i = 1; $i -le $iterations; $i++) {
    Write-Host "Sample $i/$iterations"
    kubectl top pod -n nagp
    Start-Sleep -Seconds 15
}

Write-Host "Current requests/limits"
kubectl get deploy api -n nagp -o jsonpath="{.spec.template.spec.containers[0].resources}"
Write-Host ""
Write-Host "Current HPA"
kubectl get hpa api-hpa -n nagp -o wide
