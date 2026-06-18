# Demo Runbook

## 1. Show all objects
```bash
kubectl get all -n nagp
kubectl get ingress -n nagp
kubectl get pvc -n nagp
kubectl get hpa -n nagp
```

## 2. Show API retrieves DB records
```bash
curl http://<host>/api/records
```

## 3. API self-healing
```bash
kubectl get pod -n nagp -l app=api
kubectl delete pod <api-pod-name> -n nagp
kubectl get pod -n nagp -l app=api -w
```

## 4. DB self-healing and persistence
```bash
kubectl get pod -n nagp -l app=postgres
kubectl delete pod <db-pod-name> -n nagp
kubectl get pod -n nagp -l app=postgres -w
curl http://<host>/api/records
```

## 5. Rolling update
```bash
kubectl -n nagp set image deployment/api api=docker.io/<user>/nagp-api:<new-tag>
kubectl -n nagp rollout status deployment/api --timeout=5m
kubectl -n nagp rollout history deployment/api
```

If rollout does not converge:
```bash
kubectl -n nagp rollout undo deployment/api
```

## 6. HPA demonstration
```bash
kubectl get hpa -n nagp -w
```
Generate load from a temporary pod:
```bash
kubectl run -n nagp load-generator --rm -it --image=busybox -- /bin/sh
while true; do wget -q -O- http://api-service/api/records; done
```
