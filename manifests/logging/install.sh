#!/bin/sh

set -e
cd "$(dirname "$0")"

helm repo add opensearch https://opensearch-project.github.io/helm-charts --force-update
helm repo add fluent https://fluent.github.io/helm-charts --force-update

helm upgrade --install opensearch opensearch/opensearch \
  --version 3.11.0 \
  --namespace logging --create-namespace \
  -f ../../resources/values-opensearch.yaml

helm upgrade --install opensearch-dashboards opensearch/opensearch-dashboards \
  --version 3.10.0 \
  --namespace logging \
  -f ../../resources/values-opensearch-dashboards.yaml

kubectl apply -f fluent-bit-parsers.yaml

helm upgrade --install fluent-bit fluent/fluent-bit \
  --version 0.59.1 \
  --namespace logging \
  -f ../../resources/values-fluentbit.yaml
