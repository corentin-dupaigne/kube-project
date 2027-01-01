#!/bin/sh

set -e
cd "$(dirname "$0")"

kubectl apply -f namespaces/

./cert-manager/install.sh
./ingress/install.sh
./monitoring/install.sh
kubectl rollout status deployment/prometheus-kube-prometheus-operator -n monitoring --timeout=5m

kubectl apply -f secrets/ -f configmaps/ -f service-accounts/ -f rbac/ -f volumes/ -f services/

kubectl apply -f statefulsets/
kubectl rollout status statefulset/postgres -n db --timeout=5m

kubectl apply -f deployments/
kubectl rollout status deployment/backend -n todolist --timeout=5m
kubectl rollout status deployment/frontend -n todolist --timeout=5m

kubectl apply -f cert-manager/issuer.yaml -f cert-manager/certificate.yaml
kubectl wait certificate/app-localhost-tls -n todolist --for=condition=Ready --timeout=2m
kubectl apply -f ingress/ingress.yaml

kubectl apply -f monitoring/service-monitor.yaml -f monitoring/prometheus-rule.yaml

./vault/install.sh
./logging/install.sh
