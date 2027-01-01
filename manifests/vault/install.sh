#!/bin/sh

set -e

helm repo add hashicorp https://helm.releases.hashicorp.com --force-update

helm install vault hashicorp/vault --version 0.35.0 --namespace vault --create-namespace --set server.dev.enabled=true
