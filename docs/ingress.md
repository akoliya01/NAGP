# Ingress Configuration

Ingress manifest: `k8s/base/ingress.yaml`

## External Access
- API tier exposed via NGINX Ingress Controller.
- Host configured as `nagp-api.local` by default.
- Update host value to your DNS name and map it to the ingress external IP.

## Test
```bash
kubectl get ingress -n nagp
curl http://<host>/api/records
```
