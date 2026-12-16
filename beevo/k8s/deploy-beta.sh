#!/bin/sh
# Instala ou atualiza o ambiente de testes em analytics-beta.beevo.com.
#
#   KUBECONFIG=~/.kube/beevo-workloads.yaml beevo/k8s/deploy-beta.sh [tag]
#
# Sem tag, usa a imagem que o workflow "Beevo image" publicou para o commit atual.
set -eu

cd "$(dirname "$0")"
k() { kubectl --context "${KUBE_CONTEXT:-beevo-workloads}" "$@"; }
ns=plausible-beta
tag=${1:-$(cat ../UPSTREAM_VERSION)-$(git rev-parse --short=7 HEAD)}

k get namespace "$ns" >/dev/null 2>&1 || k create namespace "$ns"

# As passwords são geradas uma vez e só existem no cluster.
if ! k -n "$ns" get secret plausible >/dev/null 2>&1; then
  pg=$(openssl rand -hex 24)
  ch=$(openssl rand -hex 24)
  k create -f - <<SECRET
apiVersion: v1
kind: Secret
metadata:
  name: plausible
  namespace: $ns
stringData:
  POSTGRES_PASSWORD: "$pg"
  CLICKHOUSE_PASSWORD: "$ch"
  SECRET_KEY_BASE: "$(openssl rand -base64 48)"
  TOTP_VAULT_KEY: "$(openssl rand -base64 32)"
  DATABASE_URL: "postgres://postgres:$pg@postgres:5432/plausible"
  CLICKHOUSE_DATABASE_URL: "http://plausible:$ch@clickhouse:8123/plausible_events_db"
SECRET
fi

sed "s/__TAG__/$tag/" beta.yaml | k apply -f -
