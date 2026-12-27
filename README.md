# netbox

Docker Compose project for [NetBox](https://netboxlabs.com/netbox/) on the
[`netboxcommunity/netbox`](https://github.com/netbox-community/netbox-docker)
image: PostgreSQL for storage, a Valkey task queue for the RQ workers, and a
separate Valkey cache. The application base file publishes nothing; ingress is
an overlay (loopback for local use, or the shared caddy proxy).

## Requirements

- Docker Engine with Docker Compose v2.24 or newer: the stack relies on
  `up --wait` and per-service `start_interval`. Check with
  `docker compose version`.
- `curl` for the smoke checks, `openssl` for secret generation, and `python3`
  with the `venv` module for the test suite.
- Proxy ingress only: a running caddy stack with caddy-docker-proxy and its
  external `web-proxy` network.

## Services

| Service | Image | Purpose | Healthcheck |
|---|---|---|---|
| `netbox` | `netboxcommunity/netbox:v4.7.6-5.1.2` | Granian WSGI app on container port `8080`; runs migrations on start | `/opt/netbox/health.sh` (HTTP `/login/`) |
| `netbox-worker` | same image | RQ worker for background jobs, webhooks, scripts | `rqworker` process present |
| `postgres` | `postgres:18-alpine` | Database, volume `netbox-postgres` | `pg_isready` |
| `redis` | `valkey/valkey:9.1-alpine` | Task queue, append-only, volume `netbox-redis` | `valkey-cli ping` |
| `redis-cache` | `valkey/valkey:9.1-alpine` | Cache only, no volume | `valkey-cli ping` |

The NetBox image tag is `vX.Y.Z-a.b.c`: NetBox `4.7.6` plus netbox-docker
`5.1.2`. netbox-docker provides the startup scripts and the baked
`configuration.py`; both parts must move together and the paired PostgreSQL
(18) and Valkey (9.1) images come from the same netbox-docker release.

`netbox` and `netbox-worker` join `default` (egress for webhooks and outbound
integrations) and `backend`; `postgres`, `redis` and `redis-cache` are
`backend`-only, and `backend` is `internal`, so the database and caches have no
route to the internet.

## Layout

| Path | Purpose |
|---|---|
| `compose.yml` | Base stack: app, worker, database, queue, cache; no published ports |
| `compose.dev.yml` | Local/dev ingress overlay: loopback publish `:8080` |
| `compose.proxy.yml` | Shared-proxy overlay: joins `web-proxy`, caddy/homepage labels |
| `compose.backup.yml` | Backup overlay: kopia agent plus Postgres dump sidecar (opt-in) |
| `env.example` | Documented template; copy to `.env` |
| `test/` | Robot suites; reports in `test/out`, venv in `test/.venv` (both gitignored) |
| volumes | `netbox-media`, `netbox-reports`, `netbox-scripts`, `netbox-postgres`, `netbox-redis` |

There are no bind mounts: the image ships every configuration file it needs
under `/etc/netbox/config`, and all deployment-specific settings come from
environment variables.

## Run

```sh
cp env.example .env && chmod 600 .env
for v in SECRET_KEY API_TOKEN_PEPPER_1 DB_PASSWORD REDIS_PASSWORD REDIS_CACHE_PASSWORD; do
  sed -i "s|^${v}=.*|${v}=$(openssl rand -hex 32)|" .env
done

# local/dev ingress (loopback publish on 127.0.0.1:8000)
sed -i 's|^COMPOSE_FILE=.*|COMPOSE_FILE=compose.yml:compose.dev.yml|' .env
docker compose config -q                 # render check, before touching the daemon
docker compose up -d --wait
curl -sS -f -o /dev/null http://127.0.0.1:8000/login/   # 200 = healthy
docker compose exec netbox /opt/netbox/netbox/manage.py createsuperuser
```

First start applies migrations, tracing and the search index; initial
migrations are known to take many minutes. The `netbox` healthcheck's 900s
start period covers that, and `--wait` returns only when `postgres`, `redis`,
`redis-cache`, `netbox` and `netbox-worker` are all healthy. Watch progress
with `docker compose logs -f netbox`; a restart after this point skips
migrations and boots in seconds.

The compose file set lives in `.env` (`COMPOSE_FILE`); overlays are added
there, not with `-f` flags.

The project name is the collision key for containers, networks and the
`<project>_*` volumes. If an older stack with the same project name is still
running, stop it before the first start; named volumes are reused, so the
database and uploads carry over.

## Backups

Opt-in via `compose.backup.yml` (add it to `COMPOSE_FILE`):

```sh
COMPOSE_FILE=compose.yml:compose.backup.yml
```

Requires a running kopia server cluster (see
https://github.com/markusreil/kopia-backup). The agent reaches it through
`KOPIA_SERVER_URL` (public/proxy endpoint) over the default network, so no
shared backup network is needed. The overlay runs:

- `db-export` — periodic `pg_dump` into the `netbox-db-dump` volume
  (one file, overwritten each run; versioning comes from Kopia).
- `kopia-agent` — snapshots the labeled volumes (`netbox-media`,
  `netbox-reports`, `netbox-scripts`, `netbox-db-dump`) to the server.

Volumes opt in through labels on `netbox` (`backup.<id>.enabled: "true"`).
Provision the `root@<KOPIA_CLIENT_HOST>` user on the server before the first
snapshot.

## Ingress

The base file publishes no ports by design. Pick one overlay through
`COMPOSE_FILE` in `.env`.

### Local / dev (`compose.dev.yml`)

```sh
COMPOSE_FILE=compose.yml:compose.dev.yml
```

Publishes `${NETBOX_BIND_ADDR:-127.0.0.1}:${NETBOX_HTTP_PORT:-8000}` to container
port `8080`. Keep the default loopback bind; set `NETBOX_BIND_ADDR=0.0.0.0`
only when the LAN must reach NetBox directly (no TLS termination then).

### Shared proxy (`compose.proxy.yml`)

```sh
COMPOSE_FILE=compose.yml:compose.proxy.yml
NETBOX_HOSTNAME=netbox.example.internal
NETBOX_TLS=internal
```

Requires the caddy stack to be up: this overlay joins its external `web-proxy`
network and adds `caddy.*` labels, so caddy-docker-proxy generates the site.
There is no central registration on the proxy side.

- `caddy.tls: internal` (default) issues a certificate from Caddy's local CA,
  which clients must trust. For a public name, delete that label line from
  `compose.proxy.yml` so Caddy uses ACME, and set `ACME_EMAIL` on the caddy
  stack.
- `CSRF_TRUSTED_ORIGINS` is derived from `NETBOX_HOSTNAME` for the TLS proxy.
- Set `ALLOWED_HOSTS` to the served name (space-separated) instead of the
  default `*` once the deployment is stable.
- DNS for `NETBOX_HOSTNAME` must point at the proxy.
- `homepage.*` labels add NetBox to the cluster dashboard; they are independent
  of ingress.

Host-specific external networks (macvlan VLANs, additional proxies) are
rendered per deployment by Ansible as a gitignored
`compose.*.generated.yml` and appended to `COMPOSE_FILE`.

## Configuration

All variables are documented in `env.example`.

| Variable | Required | Default | Meaning |
|---|---|---|---|
| `SECRET_KEY` | yes | — | Django signing key, 50+ random characters |
| `API_TOKEN_PEPPER_1` | yes | — | API token hash pepper (50+ characters); must never change once tokens exist |
| `DB_PASSWORD` | yes | — | PostgreSQL password |
| `REDIS_PASSWORD` | yes | — | Task-queue password |
| `REDIS_CACHE_PASSWORD` | yes | — | Cache password |
| `COMPOSE_FILE` | yes | `compose.yml` | Compose file set |
| `COMPOSE_PROJECT_NAME` | no | `netbox` | Project name, volume/network prefix |
| `DB_NAME` / `DB_USER` | no | `netbox` | Database name and user |
| `ALLOWED_HOSTS` | no | `*` | Hostnames NetBox accepts writes for (space-separated) |
| `TZ` | no | `UTC` | Container timezone |
| `GRANIAN_WORKERS` | no | `4` | Granian web workers; lower = faster boot, less memory |
| `SKIP_SUPERUSER` | no | `true` | Skip first-start admin bootstrap |
| `SUPERUSER_NAME` / `SUPERUSER_EMAIL` | no | `admin` / `admin@example.com` | Bootstrap admin identity |
| `SUPERUSER_PASSWORD` | no | empty | Bootstrap admin password; only used when `SKIP_SUPERUSER=false` |
| `NETBOX_BIND_ADDR` | no | `127.0.0.1` | Dev overlay bind address |
| `NETBOX_HTTP_PORT` | no | `8000` | Dev overlay host port |
| `NETBOX_HOSTNAME` | proxy | — | Site hostname for the generated proxy site |
| `NETBOX_TLS` | no | `internal` | Caddy TLS mode label (`internal` = local CA) |
| `WEB_PROXY_NETWORK` | no | `web-proxy` | External ingress network name owned by caddy |

Secrets are passed as environment variables because the lab deployment is
single-tenant. The image also supports file secrets (`/run/secrets/db_password`,
`redis_password`, `secret_key`, `api_token_pepper_1`); move to `secrets/` with
mode `0400` if the host is shared.

## Operations

### Superuser

```sh
docker compose exec netbox /opt/netbox/netbox/manage.py createsuperuser
```

Or bootstrap on a fresh database: set `SKIP_SUPERUSER=false` and
`SUPERUSER_PASSWORD` in `.env` before the first start. Remove
`SUPERUSER_PASSWORD` from `.env` afterwards and restore `SKIP_SUPERUSER=true`.

### Upgrades

1. Back up (below); NetBox upgrades are forward-only.
2. Read the NetBox release notes for the target version and the migration path.
3. Bump the image tag in `compose.yml` (both parts of `vX.Y.Z-a.b.c` together);
   check that netbox-docker's paired PostgreSQL/Valkey images are compatible.
4. `docker compose pull && docker compose config -q && docker compose up -d --wait`.

Migrations run automatically in the `netbox` entrypoint on start; the worker
waits for `netbox` to be healthy. Do not downgrade — restore the backup instead.

### Backup

Database dump and the three data volumes, taken from the running stack (no
host state paths, credentials read from the postgres container):

```sh
mkdir -p backups
stamp=$(date +%F)
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -Fc "$POSTGRES_DB"' \
  > "backups/netbox-db-$stamp.dump"
docker compose exec -T netbox tar czf - -C /opt/netbox/netbox media reports scripts \
  > "backups/netbox-data-$stamp.tgz"
```

The dump is the authoritative state; the archive covers uploads plus the
operator-written reports and custom scripts. Both commands assume the stack is
up and `netbox` is healthy.

### Restore

Restore the backup that matches the deployed image tag; NetBox has no
down-migrations, so never restore an older dump into a newer schema:

```sh
stamp=<backup date>
docker compose stop netbox netbox-worker
docker compose exec -T postgres sh -c \
  'dropdb -U "$POSTGRES_USER" --if-exists "$POSTGRES_DB" && createdb -U "$POSTGRES_USER" "$POSTGRES_DB"'
docker compose exec -T postgres sh -c \
  'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges --exit-on-error' \
  < "backups/netbox-db-$stamp.dump"
docker compose run --rm --no-deps --entrypoint tar netbox \
  xzf - -C /opt/netbox/netbox < "backups/netbox-data-$stamp.tgz"
docker compose up -d --wait
```

`docker compose run` attaches the service's volumes, so the archive unpacks
into `netbox-media`, `netbox-reports` and `netbox-scripts` while the app is
stopped. Dropping the database is safe only after `netbox` and `netbox-worker`
are stopped; the postgres container keeps running.

### Logs and reset

`docker compose logs -f --tail=100 netbox` (all services log to stdout).
`docker compose down` keeps volumes; `down -v` destroys all state — only when
data loss is intended.

## Exception register

| Stack | Mount | Mode | Justification |
|---|---|---|---|
| — | — | — | No bind mounts. Configuration is environment-only; the image's baked `/etc/netbox/config` is used unchanged. |

## Tests

```sh
# once per image version: clean DB, all migrations, export the DB fixture
test/test.sh test/bootstrap/01_migrate.robot

test/test.sh                                    # all standard suites
test/test.sh test/suites/01_contract.robot      # one suite
```

Initial migrations are slow, so the suite set is split:

- `test/bootstrap/01_migrate.robot` — **not part of the standard run**. Boots
  the checked-in stack on a clean database volume (the slow path: every
  migration), probes `/login/`, and writes `test/fixtures/db-seed/netbox.dump`
  (custom-format `pg_dump`, gitignored). Re-run it after changing the image
  tag.
- `01_contract.robot` — contract suite: renders the checked-in base and dev
  overlay with an empty env file and suite-provided variables, asserts the base
  publishes nothing and `backend` is internal, restores the DB fixture into a
  fresh postgres volume, then starts the stack under an isolated project and
  port and probes `/login/` and `migrate --check`.
- `02_proxy_overlay.robot` — renders the proxy overlay: fails without
  `NETBOX_HOSTNAME` (required-variable contract), and with it produces the
  caddy labels, CSRF origin and external `web-proxy` reference.

Suites never read the deployment `.env`, never touch the live project name, and
set `GRANIAN_WORKERS=1` so the startup path still runs but only one app import
delays readiness. The first `test/test.sh` run builds `test/.venv` from the
pinned `test/requirements.txt` (Robot Framework 7.5.1).
Teardown prints each stack's container logs (`--tail 200` per
service) to the console and the Robot report before removing them, so a failed
run carries its evidence. The fixture is large and coupled to the pinned image,
so it is generated locally instead of committed.

## Decision log

| Date | Decision | Rationale |
|---|---|---|
| 2026-11-30 | Pin `netboxcommunity/netbox:v4.7.6-5.1.2` with its paired `postgres:18-alpine` and `valkey/valkey:9.1-alpine`; mirror netbox-docker's service split (web, worker, queue, cache). | The image embeds netbox-docker's startup scripts/config; mixing image generations breaks migrations and healthchecks. |
| 2026-11-30 | Task queue keeps an append-only volume; cache has none. | Pending jobs must survive restarts; cache contents are rebuildable and volumes would only accumulate dead data. |
| 2026-11-30 | Worker healthcheck greps for the `rqworker` process, as upstream does. | The worker has no listening port; the upstream mechanism is the only probe the image supports. |
| 2026-11-30 | No bind mounts; configuration is environment-only. | The image already contains `configuration.py`; mounting an extra config file would be a second convention and a host coupling. |
| 2026-11-30 | Base publishes nothing; dev overlay publishes loopback; proxy overlay adds caddy labels and joins external `web-proxy`. | Base files stay ingress-agnostic and ingress is always an overlay, matching the cluster's label-driven proxy; no port shuffling when the proxy is introduced later. |
| 2026-11-30 | `netbox` healthcheck keeps a 900s `start_period`; the probe is still the image's HTTP `/login/` script. | Initial migrations are known to take many minutes; the start period only delays failure counting, it does not mask a broken app. |
| 2026-11-30 | Upgrades run migrations inside the `netbox` container on start; back up first and never downgrade. | The image's entrypoint is the supported migration path; NetBox has no down-migrations. |
| 2026-11-30 | A manual bootstrap suite migrates a clean database once and exports a `pg_dump` fixture; standard suites restore it. | Initial migrations are slow; the bootstrap run still exercises the real migration path, and fixtures keep the standard suite fast. The dump is gitignored because it is large and tied to the image tag. |
| 2026-11-30 | `GRANIAN_WORKERS` is deployment-tunable (default 4, suites use 1) and healthchecks use `start_interval: 2s`. | NetBox readiness is dominated by Granian importing the app per worker; tests stay fast without changing the health contract, and deployments can trade memory for boot time. |
| 2026-11-30 | Proxy site defaults to Caddy's internal CA. | LAN deployments have no inbound ACME path; public names opt out by removing the `caddy.tls` label. |
