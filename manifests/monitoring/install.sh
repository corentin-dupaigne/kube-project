#!/bin/sh
set -e 

helm upgrade --install prometheus \
  oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack \
  --version 97.3.1 \
  --namespace monitoring --create-namespace
