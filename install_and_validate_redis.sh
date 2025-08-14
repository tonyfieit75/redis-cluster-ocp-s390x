#!/bin/bash

set -e

# Configurable Variables
NAMESPACE="z-redis-operator"
REDIS_OPERATOR_DIR="./redis-operator"
REDIS_CLUSTER_DIR="./redis-cluster"
REDIS_OPERATOR_RELEASE="redis-operator"
REDIS_CLUSTER_RELEASE="redis-cluster"
EXPECTED_CLUSTER_SIZE=3
REDIS_SECRET_NAME="redis-auth-secret"
REDIS_CONFIGMAP_NAME="redis-cluster-ext-config"

echo "🚀 Installing Redis Operator and Redis Cluster..."

# Create namespace if needed
echo "🔧 Ensuring namespace exists: $NAMESPACE"
kubectl get ns "$NAMESPACE" >/dev/null 2>&1 || kubectl create ns "$NAMESPACE"

# Install Redis Operator
echo "📦 Installing Redis Operator..."
helm upgrade "$REDIS_OPERATOR_RELEASE" "$REDIS_OPERATOR_DIR" --install -n "$NAMESPACE" --create-namespace

# Wait for Operator pod
echo "⏳ Waiting for Redis Operator pod..."
kubectl rollout status deployment "$REDIS_OPERATOR_RELEASE" -n "$NAMESPACE" --timeout=120s || {
  echo "❌ Redis Operator failed to become ready"; exit 1;
}

# Install Redis Cluster
echo "🧱 Installing Redis Cluster..."
helm upgrade "$REDIS_CLUSTER_RELEASE" "$REDIS_CLUSTER_DIR" --install -n "$NAMESPACE"

# Wait for cluster pods
echo "⏳ Waiting for Redis cluster pods to be ready..."
sleep 10
kubectl wait --for=condition=Ready pod -l redis_setup_type=cluster -n "$NAMESPACE" --timeout=180s || {
  echo "❌ Redis cluster pods not ready in time"; exit 1;
}

echo "✅ Redis Operator and Cluster deployed successfully."

# =====================
# ✅ VALIDATION STEPS
# =====================

echo "🔍 Validating deployment..."

# Validate pod statuses
echo "📋 Checking pod statuses:"
kubectl get pods -n "$NAMESPACE"

# Check Redis pods count
POD_COUNT=$(kubectl get pods -n "$NAMESPACE" -l redis_setup_type=cluster --no-headers | wc -l)
if [[ "$POD_COUNT" -lt "$EXPECTED_CLUSTER_SIZE" ]]; then
  echo "❌ Expected $EXPECTED_CLUSTER_SIZE Redis cluster pods, found $POD_COUNT"
  exit 1
else
  echo "✅ Found $POD_COUNT Redis cluster pods"
fi

# Check ConfigMap
echo "🧾 Validating ConfigMap: $REDIS_CONFIGMAP_NAME"
kubectl get configmap "$REDIS_CONFIGMAP_NAME" -n "$NAMESPACE" >/dev/null || {
  echo "❌ ConfigMap $REDIS_CONFIGMAP_NAME missing"; exit 1;
}
echo "✅ ConfigMap found"

# Check Secret
echo "🔐 Validating Secret: $REDIS_SECRET_NAME"
kubectl get secret "$REDIS_SECRET_NAME" -n "$NAMESPACE" >/dev/null || {
  echo "❌ Secret $REDIS_SECRET_NAME missing"; exit 1;
}
echo "✅ Secret found"

# Check Redis PING
echo "📡 Running 'redis-cli PING' validation inside a leader pod..."
LEADER_POD=$(kubectl get pod -l redis-node-role=leader -n "$NAMESPACE" -o jsonpath="{.items[0].metadata.name}")

kubectl exec -n "$NAMESPACE" "$LEADER_POD" -c redis-cluster-leader -- \
  sh -c 'redis-cli -a "$(grep requirepass /etc/redis/external.conf.d/redis-additional.conf | awk "{print \$2}")" ping' | grep -q PONG && \
  echo "✅ Redis PING successful" || {
  echo "❌ Redis PING failed"; exit 1;
}

echo "🎉 All validations passed!"

