# AKS Infrastructure Setup

## Prerequisites
- Azure CLI
- kubectl
- Helm
- Docker
- Azure subscription with AKS permissions

## Provision AKS
Use `scripts/aks-bootstrap.ps1` to provision:
- AKS cluster with autoscaler enabled
- NGINX ingress controller
- Metrics Server for HPA

## Notes
- For enterprise environments, prefer private AKS clusters and Key Vault CSI integration.
- Use separate node pools for system and user workloads for better cost and isolation control.
