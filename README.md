# redis-cluster-ocp-s390x

Deploy the Opstree **Redis Operator** and a **3 master + 3 replica** Redis Cluster on OpenShift s390x, with authentication, PVC-backed storage, Prometheus scraping, and an idempotent bootstrap job.

## Quick technical overview

* **Operator & CRDs**
  Redis Operator installed in `z-redis-operator`; reconciles a `RedisCluster` custom resource.

* **Authentication (ACLs)**

  * Centralized in a ConfigMap `redis-cluster-ext-config` (mounted at `/etc/redis/external.conf.d`):

    * `requirepass <pwd>` for the **default** user (server auth / protected-mode unlock).
    * `masterauth <pwd>` for replica links.
    * Optional extra ACL users, e.g. `user appuser on >AppPass123 ~* +@all`.
  * A Secret `redis-auth-secret` mounts to `/etc/redis/secrets/requirepass.conf` for probes/exporter.

* **Persistence**
  PVC for data (e.g., 10Gi) + a dedicated PVC for `nodes.conf` (e.g., 1Gi) via `storageSpec`.

* **Correct gossip / cluster bus**
  Each pod runs Redis with:

  ```
  --cluster-announce-ip $POD_IP --cluster-announce-port 6379 --cluster-announce-bus-port 16379
  ```

  ensuring nodes advertise their **Pod IP** and converge cleanly.

* **Exporter & monitoring**
  `redis_exporter` runs as a sidecar; ServiceMonitors (leader/follower) scrape port `redis-exporter` (9121).

* **Bootstrap job (idempotent)**
  Post-install Job waits for all 6 pods, **pre-cleans** (`CLUSTER RESET HARD` + `FLUSHALL`), then runs
  `redis-cli --cluster create` → 3 masters + 3 replicas → all **16384** slots covered.
  On upgrade, if cluster is already OK, it exits immediately.

---

## Repo layout

```
redis-cluster-ocp-s390x/
├─ redis-operator/        # operator chart (CRDs + controller)
└─ redis-cluster/         # cluster chart (CR + config)
   ├─ templates/
   │  ├─ redis-cluster.yaml          # RedisCluster CR
   │  ├─ extra-config.yaml           # ConfigMap redis-cluster-ext-config
   │  ├─ redis-secret.yaml           # (optional) creates redis-auth-secret
   │  ├─ leader-service.yaml         # Services (incl. redis-exporter port)
   │  ├─ follower-service.yaml
   │  ├─ leader-sm.yaml              # ServiceMonitor (leader)
   │  ├─ follower-sm.yaml            # ServiceMonitor (follower)
   │  └─ bootstrap-job.yaml          # post-install, idempotent
   └─ values.yaml                    # credentials, PVCs, exporter, replicas
```

---

## Install

```bash
helm upgrade redis-operator ./redis-operator \
  --install -n z-redis-operator --create-namespace

helm upgrade redis-cluster ./redis-cluster \
  --install -n z-redis-operator
```

Verify:

```bash
kubectl -n z-redis-operator get redisclusters.redis.redis.opstreelabs.in
kubectl -n z-redis-operator get pods -l app.kubernetes.io/instance=redis-cluster
kubectl -n z-redis-operator exec -it redis-cluster-leader-0 -- \
  sh -lc 'redis-cli -a "$(cat /etc/redis/secrets/requirepass.conf)" cluster info \
          | egrep "cluster_state|cluster_known_nodes|cluster_slots_assigned"'
```

---

## Credentials & ACLs

You can use **default** user only, or add **any** custom ACL user(s) for clients.

### Default credentials (example)

* **User:** `default`
* **Password:** `Snowball2025`

Set in the chart via:

* **Secret** (created by chart when `secretValue` is present):

  ```yaml
  redisCluster:
    redisSecret:
      secretName: redis-auth-secret
      secretKey: requirepass.conf
      secretValue: "Snowball2025"
  ```
* **ConfigMap** (external config):

  ```ini
  requirepass Snowball2025
  masterauth  Snowball2025
  user default on >Snowball2025 ~* +@all
  ```

> Change the password to any strong value if `Snowball2025` cannot be used.

### Add an app user (name is your choice)

You are **not** limited to `appuser`—pick any username/password. Example:

```ini
# values.yaml → configMap.data (redis-cluster-ext-config)
user myapp on >SuperSecret123 ~* +@all
```

Leave `default` for internal ops (replication/probes/exporter), or point those to your app user if preferred.

### Switch the exporter to a specific user (optional)

```yaml
redisExporter:
  enabled: true
  env:
    - name: REDIS_ADDR
      value: redis://127.0.0.1:6379
    - name: REDIS_USER
      value: myapp             # or "default"
    - name: REDIS_PASSWORD
      valueFrom:
        secretKeyRef:
          name: redis-auth-secret
          key: requirepass.conf  # or a separate key if you keep app password elsewhere
```

> Probes currently auth as `default` with `-a <password>`. If you want them to use a custom user, add `--user myapp` to the probe commands.

---

## Using from applications

### node-redis (v4)

```js
import { createClient } from 'redis';

const client = createClient({
  url: 'redis://redis-cluster-client.z-redis-operator.svc:6379', // or any seed node
  username: 'myapp',            // or 'default'
  password: 'SuperSecret123',   // or your default password
  socket: { keepAlive: true }
});

await client.connect();
await client.set('hello', 'world');
console.log(await client.get('hello'));
```

### ioredis Cluster

```js
import Redis from 'ioredis';

const cluster = new Redis.Cluster(
  [
    { host: 'redis-cluster-leader-0.redis-cluster-leader-headless.z-redis-operator.svc', port: 6379 },
    { host: 'redis-cluster-leader-1.redis-cluster-leader-headless.z-redis-operator.svc', port: 6379 },
    { host: 'redis-cluster-leader-2.redis-cluster-leader-headless.z-redis-operator.svc', port: 6379 },
  ],
  {
    redisOptions: {
      username: 'myapp',          // or 'default'
      password: 'SuperSecret123',
    }
  }
);

await cluster.set('hello', 'world');
console.log(await cluster.get('hello'));
```

> Tip: include a simple client `ClusterIP` service (e.g., `redis-cluster-client:6379`) and point apps there; cluster-aware clients will auto-redirect.

---

## Common operations

**Check health from all pods**

```bash
PASS="$(kubectl -n z-redis-operator get secret redis-auth-secret -o jsonpath='{.data.requirepass\.conf}' | base64 -d)"
for p in redis-cluster-leader-0 redis-cluster-leader-1 redis-cluster-leader-2 \
         redis-cluster-follower-0 redis-cluster-follower-1 redis-cluster-follower-2; do
  echo "== $p"
  kubectl -n z-redis-operator exec "$p" -- \
    sh -lc 'redis-cli --user default -a "'"$PASS"'" cluster info \
            | egrep "cluster_state|cluster_known_nodes|cluster_slots_assigned"'
done
```

**Roll pods after ConfigMap changes**

```bash
kubectl -n z-redis-operator rollout restart statefulset/redis-cluster-leader
kubectl -n z-redis-operator rollout restart statefulset/redis-cluster-follower
```

**(Optional) disable future bootstrap runs**
Wrap the job template with:

```gotemplate
{{- if .Values.bootstrap.enabled | default true }}
# ...job yaml...
{{- end }}
```

and set:

```yaml
bootstrap:
  enabled: false
```

---

## Troubleshooting

* `cluster_state:fail` after create: ensure pods run with `--cluster-announce-ip $POD_IP` and bus port 16379 open.
* `Node ... is not empty`: the bootstrap job already **pre-cleans** (`CLUSTER RESET HARD` + `FLUSHALL`). If you formed a cluster before, delete/recreate the job or wipe nodes once manually before re-running.
* Prometheus not scraping: confirm Services expose a port **named** `redis-exporter` (9121) and ServiceMonitors select the same labels/namespace.
