#!/bin/bash

# Namespace where the app will be deployed
APP_NAMESPACE="redis-app"
APP_NAME="redis-crud-app"
IMAGE_NAME="quay.io/tonyfieit75/redis-crud-app:s390x-3"

echo "📦 Creating namespace: $APP_NAMESPACE (if not exists)..."
oc get ns $APP_NAMESPACE >/dev/null 2>&1 || oc create ns $APP_NAMESPACE

echo "🔐 Creating Redis password secret..."
oc apply -f secret.yaml -n $APP_NAMESPACE

echo "🐳 Building Node.js app container image..."
podman build -t $IMAGE_NAME .

echo "📤 Pushing image to registry..."
podman push $IMAGE_NAME

echo "🚀 Deploying app to OpenShift..."
oc apply -f deployment.yaml -n $APP_NAMESPACE
oc apply -f service.yaml -n $APP_NAMESPACE
oc apply -f route.yaml -n $APP_NAMESPACE

echo "⏳ Waiting for pod to be ready..."
oc wait --for=condition=ready pod -l app=$APP_NAME -n $APP_NAMESPACE --timeout=120s

echo "✅ Deployment complete."
echo "🌐 Access your app via Route:"
oc get route -n $APP_NAMESPACE

