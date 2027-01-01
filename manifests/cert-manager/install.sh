#!/bin/sh

set -e

helm install \
  cert-manager oci://quay.io/jetstack/charts/cert-manager \
  --version v1.22.0 \
  --namespace cert-manager \
  --create-namespace \
  --set crds.enabled=true
