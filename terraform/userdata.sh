#!/bin/bash
set -euo pipefail
exec > /var/log/userdata.log 2>&1

echo "========================================="
echo "SimpleTimeService Bootstrap - Starting"
echo "$(date)"
echo "========================================="

DOCKER_IMAGE="__DOCKER_IMAGE__"
NODE_PORT="__NODE_PORT__"
KUBE_USER="kubeuser"

# -------------------------------------------------------
# 1. Install Docker and dependencies
# -------------------------------------------------------
echo "[1/8] Installing Docker and dependencies..."
dnf update -y
dnf install -y docker socat conntrack-tools
systemctl enable docker
systemctl start docker

docker info > /dev/null 2>&1
echo "Docker installed and running."

# -------------------------------------------------------
# 2. Create non-root user for Minikube
# -------------------------------------------------------
echo "[2/8] Creating $KUBE_USER user..."
useradd -m -s /bin/bash "$KUBE_USER" || true
usermod -aG docker "$KUBE_USER"

# Wait for docker group to propagate (no newgrp - it hangs in scripts)
sleep 2
sudo -u "$KUBE_USER" docker info > /dev/null 2>&1 || {
  echo "WARNING: kubeuser docker access failed, restarting docker..."
  systemctl restart docker
  sleep 3
}
echo "User $KUBE_USER created with docker access."

# -------------------------------------------------------
# 3. Install kubectl
# -------------------------------------------------------
echo "[3/8] Installing kubectl..."
KUBECTL_VERSION=$(curl -fsSL https://dl.k8s.io/release/stable.txt)
curl -fsSLo /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
chmod +x /usr/local/bin/kubectl
kubectl version --client
echo "kubectl installed."

# -------------------------------------------------------
# 4. Install Minikube
# -------------------------------------------------------
echo "[4/8] Installing Minikube..."
curl -fsSLo /usr/local/bin/minikube https://storage.googleapis.com/minikube/releases/latest/minikube-linux-amd64
chmod +x /usr/local/bin/minikube
minikube version
echo "Minikube installed."

# -------------------------------------------------------
# 5. Install Helm
# -------------------------------------------------------
echo "[5/8] Installing Helm..."
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
helm version
echo "Helm installed."

# -------------------------------------------------------
# 6. Start Minikube as non-root user
# -------------------------------------------------------
echo "[6/8] Starting Minikube..."
sudo -u "$KUBE_USER" bash -c "
set -euo pipefail
minikube start \
  --driver=docker \
  --cpus=2 \
  --memory=3072 \
  --extra-config=apiserver.service-node-port-range=30000-32767 \
  --listen-address=0.0.0.0 \
  --ports=$NODE_PORT:$NODE_PORT
minikube status
"
echo "Minikube started successfully."

# -------------------------------------------------------
# 7. Install Envoy Gateway via Helm
# -------------------------------------------------------
echo "[7/8] Installing Envoy Gateway via Helm..."
sudo -u "$KUBE_USER" bash -c '
set -euo pipefail
export KUBECONFIG=/home/kubeuser/.kube/config

helm install envoy-gateway oci://docker.io/envoyproxy/gateway-helm \
  --version v1.2.6 \
  --namespace envoy-gateway-system \
  --create-namespace \
  --wait \
  --timeout 5m

echo "Waiting for all Envoy Gateway pods to be ready..."
kubectl wait --namespace envoy-gateway-system \
  --for=condition=ready pod \
  --all \
  --timeout=300s || {
    echo "WARNING: Some pods not ready, listing status..."
    kubectl get pods -n envoy-gateway-system
  }

echo "Envoy Gateway pods:"
kubectl get pods -n envoy-gateway-system
sleep 20
echo "Envoy Gateway installed and stabilized."
'

# -------------------------------------------------------
# 8. Deploy K8s manifests
# -------------------------------------------------------
echo "[8/8] Deploying application manifests..."
sudo -u "$KUBE_USER" bash -s -- "$DOCKER_IMAGE" "$NODE_PORT" <<'DEPLOY_APP'
set -euo pipefail
export KUBECONFIG=/home/kubeuser/.kube/config
APP_IMAGE="$1"
APP_NODE_PORT="$2"

MANIFEST_DIR="/home/kubeuser/k8s"
mkdir -p "$MANIFEST_DIR"

# --- Envoy Sidecar ConfigMap ---
cat > "$MANIFEST_DIR/envoy-configmap.yaml" <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: envoy-sidecar-config
  namespace: default
data:
  envoy.yaml: |
    static_resources:
      listeners:
        - name: listener_0
          address:
            socket_address:
              address: 0.0.0.0
              port_value: 8080
          filter_chains:
            - filters:
                - name: envoy.filters.network.http_connection_manager
                  typed_config:
                    "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
                    stat_prefix: ingress_http
                    use_remote_address: true
                    xff_num_trusted_hops: 2
                    route_config:
                      name: local_route
                      virtual_hosts:
                        - name: local_service
                          domains: ["*"]
                          routes:
                            - match:
                                prefix: "/"
                              route:
                                cluster: local_app
                    http_filters:
                      - name: envoy.filters.http.router
                        typed_config:
                          "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
      clusters:
        - name: local_app
          connect_timeout: 5s
          type: STATIC
          lb_policy: ROUND_ROBIN
          load_assignment:
            cluster_name: local_app
            endpoints:
              - lb_endpoints:
                  - endpoint:
                      address:
                        socket_address:
                          address: 127.0.0.1
                          port_value: 5000
    admin:
      address:
        socket_address:
          address: 0.0.0.0
          port_value: 9901
EOF

# --- PersistentVolume & PVC (ReadWriteMany for multiple replicas) ---
cat > "$MANIFEST_DIR/pv.yaml" <<'EOF'
apiVersion: v1
kind: PersistentVolume
metadata:
  name: envoy-logs-pv
spec:
  capacity:
    storage: 512Mi
  accessModes:
    - ReadWriteMany
  persistentVolumeReclaimPolicy: Retain
  hostPath:
    path: /mnt/data/envoy-logs
    type: DirectoryOrCreate
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: envoy-logs-pvc
  namespace: default
spec:
  accessModes:
    - ReadWriteMany
  resources:
    requests:
      storage: 512Mi
EOF

# --- Deployment (app + envoy sidecar) ---
cat > "$MANIFEST_DIR/deployment.yaml" <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: simpletimeservice
  namespace: default
  labels:
    app: simpletimeservice
spec:
  replicas: 2
  selector:
    matchLabels:
      app: simpletimeservice
  template:
    metadata:
      labels:
        app: simpletimeservice
    spec:
      containers:
        - name: app
          image: $APP_IMAGE
          ports:
            - containerPort: 5000
              name: app-http
          resources:
            requests:
              cpu: 100m
              memory: 128Mi
            limits:
              cpu: 250m
              memory: 256Mi
          livenessProbe:
            httpGet:
              path: /health
              port: 5000
            initialDelaySeconds: 15
            periodSeconds: 20
            timeoutSeconds: 5
          readinessProbe:
            httpGet:
              path: /health
              port: 5000
            initialDelaySeconds: 5
            periodSeconds: 10
            timeoutSeconds: 3
        - name: envoy-sidecar
          image: envoyproxy/envoy:v1.31-latest
          ports:
            - containerPort: 8080
              name: envoy-http
            - containerPort: 9901
              name: envoy-admin
          volumeMounts:
            - name: envoy-config
              mountPath: /etc/envoy
              readOnly: true
            - name: envoy-logs
              mountPath: /var/log/envoy
          resources:
            requests:
              cpu: 50m
              memory: 64Mi
            limits:
              cpu: 200m
              memory: 128Mi
          livenessProbe:
            httpGet:
              path: /ready
              port: 9901
            initialDelaySeconds: 15
            periodSeconds: 20
            timeoutSeconds: 5
          readinessProbe:
            httpGet:
              path: /ready
              port: 9901
            initialDelaySeconds: 5
            periodSeconds: 10
            timeoutSeconds: 3
          command:
            - envoy
            - -c
            - /etc/envoy/envoy.yaml
            - --log-level
            - info
      volumes:
        - name: envoy-config
          configMap:
            name: envoy-sidecar-config
        - name: envoy-logs
          persistentVolumeClaim:
            claimName: envoy-logs-pvc
EOF

# --- ClusterIP Service ---
cat > "$MANIFEST_DIR/service.yaml" <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: simpletimeservice
  namespace: default
  labels:
    app: simpletimeservice
spec:
  type: ClusterIP
  selector:
    app: simpletimeservice
  ports:
    - name: http
      port: 80
      targetPort: 8080
      protocol: TCP
EOF

# --- EnvoyProxy config (NodePort) - MUST be before GatewayClass ---
cat > "$MANIFEST_DIR/envoy-proxy-config.yaml" <<EOF
apiVersion: gateway.envoyproxy.io/v1alpha1
kind: EnvoyProxy
metadata:
  name: custom-proxy-config
  namespace: envoy-gateway-system
spec:
  provider:
    type: Kubernetes
    kubernetes:
      envoyService:
        type: NodePort
        patch:
          type: StrategicMerge
          value:
            spec:
              ports:
                - name: http
                  protocol: TCP
                  port: 80
                  targetPort: 10080
                  nodePort: $APP_NODE_PORT
EOF

# --- GatewayClass ---
cat > "$MANIFEST_DIR/gateway-class.yaml" <<'EOF'
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: envoy-gateway
spec:
  controllerName: gateway.envoyproxy.io/gatewayclass-controller
  parametersRef:
    group: gateway.envoyproxy.io
    kind: EnvoyProxy
    name: custom-proxy-config
    namespace: envoy-gateway-system
EOF

# --- Gateway ---
cat > "$MANIFEST_DIR/gateway.yaml" <<'EOF'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: simpletimeservice-gateway
  namespace: default
spec:
  gatewayClassName: envoy-gateway
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: Same
EOF

# --- HTTPRoute ---
cat > "$MANIFEST_DIR/httproute.yaml" <<'EOF'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: simpletimeservice-route
  namespace: default
spec:
  parentRefs:
    - name: simpletimeservice-gateway
      namespace: default
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: simpletimeservice
          port: 80
EOF

# -------------------------------------------------------
# Apply manifests in correct dependency order
# -------------------------------------------------------
echo ""
echo "=== Applying base resources ==="
kubectl apply -f "$MANIFEST_DIR/envoy-configmap.yaml"
kubectl apply -f "$MANIFEST_DIR/pv.yaml"
kubectl apply -f "$MANIFEST_DIR/service.yaml"
kubectl apply -f "$MANIFEST_DIR/deployment.yaml"

echo "Waiting for app pods to be ready..."
kubectl wait --for=condition=ready pod \
  --selector=app=simpletimeservice \
  --timeout=300s || {
    echo "WARNING: Pods not ready yet, checking status..."
    kubectl get pods -o wide
    kubectl describe pods -l app=simpletimeservice | tail -30
  }

echo ""
echo "=== Applying Gateway API resources ==="
kubectl apply -f "$MANIFEST_DIR/envoy-proxy-config.yaml"
sleep 5
kubectl apply -f "$MANIFEST_DIR/gateway-class.yaml"
sleep 5
kubectl apply -f "$MANIFEST_DIR/gateway.yaml"

echo "Waiting for Gateway to be programmed..."
for i in $(seq 1 30); do
  PROGRAMMED=$(kubectl get gateway simpletimeservice-gateway -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || echo "")
  if [ "$PROGRAMMED" = "True" ]; then
    echo "Gateway is Programmed!"
    break
  fi
  echo "  Waiting for Gateway... attempt $i/30"
  sleep 10
done

kubectl apply -f "$MANIFEST_DIR/httproute.yaml"
sleep 5

# -------------------------------------------------------
# Final verification
# -------------------------------------------------------
echo ""
echo "========================================="
echo "=== FINAL STATUS ==="
echo "========================================="
echo ""
echo "--- All Pods ---"
kubectl get pods -A -o wide
echo ""
echo "--- All Services ---"
kubectl get svc -A
echo ""
echo "--- Gateway ---"
kubectl get gateway -A
echo ""
echo "--- HTTPRoute ---"
kubectl get httproute -A
echo ""
echo "--- Envoy Gateway proxy service (NodePort) ---"
kubectl get svc -n envoy-gateway-system

# Smoke test from localhost
echo ""
echo "=== Smoke Test ==="
sleep 10
for i in $(seq 1 5); do
  RESPONSE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$APP_NODE_PORT/" 2>/dev/null || echo "000")
  if [ "$RESPONSE" = "200" ]; then
    echo "SUCCESS! HTTP 200 from localhost:$APP_NODE_PORT"
    curl -s "http://localhost:$APP_NODE_PORT/"
    echo ""
    break
  fi
  echo "  Smoke test attempt $i/5 - HTTP $RESPONSE, retrying in 15s..."
  sleep 15
done

if [ "$RESPONSE" != "200" ]; then
  echo "WARNING: Smoke test did not return 200. Check logs above for issues."
  echo "The ALB health checks may take additional time to pass."
fi
DEPLOY_APP

echo ""
echo "========================================="
echo "SimpleTimeService Bootstrap - Complete"
echo "$(date)"
echo "========================================="
