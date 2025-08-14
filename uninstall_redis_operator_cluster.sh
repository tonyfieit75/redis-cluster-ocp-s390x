#!/bin/bash

NAMESPACE="z-redis-operator"
RELEASE_NAME="redis-cluster"

echo "⛔ Uninstalling Redis Cluster and Operator from namespace: $NAMESPACE"

# Step 1: Uninstall the Helm release
echo "🧹 Deleting Helm release: $RELEASE_NAME"
helm uninstall "$RELEASE_NAME" -n "$NAMESPACE"

# Step 2: Delete all PVCs
echo "🧼 Deleting PVCs in namespace: $NAMESPACE"
kubectl delete pvc --all -n "$NAMESPACE"

# Step 3: Delete ConfigMaps related to Redis
echo "🧼 Deleting Redis ConfigMaps"
kubectl delete configmap redis-cluster-ext-config -n "$NAMESPACE" --ignore-not-found

# Step 4: Delete Redis auth secret
echo "🧼 Deleting Redis Secrets"
kubectl delete secret redis-auth-secret -n "$NAMESPACE" --ignore-not-found

# Step 5: Delete RedisCluster CRs (Custom Resources)
echo "🧨 Deleting RedisCluster CRs"
kubectl delete rediscluster.redis.redis.opstreelabs.in "$RELEASE_NAME" -n "$NAMESPACE" --ignore-not-found

# Step 6: Delete Redis Operator Deployment
echo "🧨 Deleting Redis Operator deployment"
kubectl delete deployment -l app.kubernetes.io/name=redis-operator -n "$NAMESPACE" --ignore-not-found

# Step 7: Delete ServiceMonitor and Exporters
echo "🧼 Deleting ServiceMonitors and Redis Exporters"
kubectl delete servicemonitor --all -n "$NAMESPACE" --ignore-not-found
kubectl delete pods -l app=redis-exporter -n "$NAMESPACE" --ignore-not-found

# Step 8: Remove finalizers on stuck CRs (optional safeguard)
echo "🧰 Checking for stuck finalizers on RedisCluster CRs..."
kubectl get rediscluster.redis.redis.opstreelabs.in -n "$NAMESPACE" -o name | while read -r cr; do
  kubectl patch "$cr" -n "$NAMESPACE" -p '{"metadata":{"finalizers":[]}}' --type=merge
done

# Step 9: Delete the namespace (if desired)
read -p "⚠️ Do you want to delete the namespace '$NAMESPACE'? [y/N]: " confirm
if [[ "$confirm" == "y" || "$confirm" == "Y" ]]; then
  echo "🚽 Deleting namespace $NAMESPACE..."
  kubectl delete namespace "$NAMESPACE"
else
  echo "✅ Namespace preserved."
fi

echo "✅ Uninstallation complete."

