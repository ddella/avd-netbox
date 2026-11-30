# NetBox in Docker with your own PKI

Install guide for the AVD pilot's source of truth: NetBox running in containers (official
[netbox-docker](https://github.com/netbox-community/netbox-docker) project, Docker Compose),
published over HTTPS with a certificate from your internal CA.

*Written 2026-11-24. Versions verified against the netbox-docker `release` branch and Docker Hub that day.*

---

## 0. What you end up with

```
            HTTPS :443 (your cert)            HTTP :8080 (internal only)
 Browser / Ansible / pynetbox  ──►  nginx  ──────────────────────►  netbox (Granian)
                                                                     │   netbox-worker
                                                                     ├── postgres 18
                                                                     ├── valkey (redis)
                                                                     └── valkey (redis-cache)
```

- Only nginx publishes ports (443, plus 80 for a redirect). NetBox's port 8080 never leaves the Docker network.
- The TLS certificate, key and chain come from your PKI.
- The NetBox containers also trust your internal CA, so outbound HTTPS calls (webhooks, Git data sources, LDAPS) to internal servers work.

## 1. Versions (pinned)

| Component | Version / tag | Notes |
|---|---|---|
| NetBox | **4.7.5** | Latest release, published 2026-11-10 |
| netbox-docker | **5.1.2** | Git tag in the netbox-docker repo |
| NetBox image | `docker.io/netboxcommunity/netbox:v4.7.5-5.1.2` | Format is `v<netbox>-<netbox-docker>` |
| PostgreSQL | `postgres:18-alpine` | Default in netbox-docker 5.1.2 |
| Valkey (Redis) | `valkey/valkey:9.1-alpine` | Default in netbox-docker 5.1.2 |
| nginx | `nginx:1.30-alpine` | Current stable branch |

Pin the full tag (`v4.7.5-5.1.2`), not `latest` or `v4.7`, so a `docker compose pull` never upgrades you by surprise.

## 2. Prerequisites

- Linux host with **Docker CE and the Compose v2 plugin** (`docker compose version` works). Already done.
- 2 vCPU, 4 GB RAM, 20 GB disk is plenty for the pilot.
- `git` and `openssl` on the host.
- A DNS name for NetBox, for example `netbox.kloud.lan` (used everywhere below; replace it).
- From your PKI: a **server certificate** for that name (with the name in the SAN), its **private key**, the **intermediate chain**, and the **root CA** certificate.
- Firewall: allow TCP 443 (and 80 if you want the redirect) to the host.
- Outbound access to `docker.io` and `github.com` from the host, or a registry mirror.

## 3. Get netbox-docker at a pinned version

```bash
sudo mkdir -p /opt/netbox && sudo chown "$USER": /opt/netbox
cd /opt/netbox
git clone -b release https://github.com/netbox-community/netbox-docker.git .
git checkout 5.1.2          # pin the netbox-docker release (detached HEAD is fine)
```

Key files you will touch:

| File | Purpose |
|---|---|
| `docker-compose.yml` | Upstream. **Do not edit**; upgrades overwrite it. |
| `docker-compose.override.yml` | Your changes (image pin, nginx, CA trust). Not tracked upstream. |
| `env/netbox.env`, `env/postgres.env`, `env/redis*.env` | Settings and secrets. |
| `tls/` | Your certificates (you create this folder). |

## 4. Certificates from your PKI

### 4.1 Generate a key and CSR (skip if your PKI issues the key for you)

```bash
mkdir -p /opt/netbox/tls && cd /opt/netbox/tls
chmod 700 .
```

### 4.2 Lay out the files

Put these in `/opt/netbox/tls/` (PEM format):

| File | Content |
|---|---|
| `netbox.kloud.lan.key` | Server Private key. |
| `netbox.kloud.lan.crt` | Server certificate. |
| `netbox.kloud.lan-chain.pem` | Server + intermediates + root certificates. |
| `root-ca.crt` | Your root CA ONLY, no Intermediate CA(s). |
| `int-ca.crt` | Your intermediate ONLY. |
| `ca-bundle.pem` | Your root CA + your root and intermediates. Mounted into NetBox. |

### 4.3 Trust your CA on the Docker host too (for testing with curl)

```bash
# Debian/Ubuntu
sudo cp /opt/netbox/tls/root-ca.crt /usr/local/share/ca-certificates/.
sudo cp /opt/netbox/tls/int-ca.crt /usr/local/share/ca-certificates/.
sudo update-ca-certificates

# Python certifi
RUN awk 1 /usr/local/share/ca-certificates/*.crt >> "$(python3 -m certifi)"
```

## 5. Secrets and settings (`env/*.env`)

The upstream env files ship with **example passwords that are public**. Replace every one of them.

```bash
cd /opt/netbox
gen() { openssl rand -base64 48 | tr -d '\n/+=' | cut -c1-"${1:-50}"; }

DB_PW=$(gen 32); REDIS_PW=$(gen 32); REDIS_CACHE_PW=$(gen 32)
SECRET_KEY=$(gen 60); PEPPER=$(gen 60)

sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=${DB_PW}|"                         env/netbox.env
sed -i "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=${DB_PW}|"             env/postgres.env
sed -i "s|^REDIS_PASSWORD=.*|REDIS_PASSWORD=${REDIS_PW}|"                env/netbox.env env/redis.env
sed -i "s|^REDIS_CACHE_PASSWORD=.*|REDIS_CACHE_PASSWORD=${REDIS_CACHE_PW}|" env/netbox.env
sed -i "s|^REDIS_PASSWORD=.*|REDIS_PASSWORD=${REDIS_CACHE_PW}|"          env/redis-cache.env
sed -i "s|^SECRET_KEY=.*|SECRET_KEY='${SECRET_KEY}'|"                    env/netbox.env
sed -i "s|^API_TOKEN_PEPPER_1=.*|API_TOKEN_PEPPER_1='${PEPPER}'|"        env/netbox.env

chmod 600 env/*.env
```

> **Careful with the order of the two `REDIS_PASSWORD` lines.** `env/netbox.env` gets the main Redis password, `env/redis-cache.env` gets the cache password. Double-check afterwards with `grep -H PASSWORD env/*.env`.

Then edit `env/netbox.env` and set or add these lines:

```ini
# Only answer for the real name (localhost is added automatically for the health check)
ALLOWED_HOSTS=netbox.kloud.lan
# Required behind an HTTPS reverse proxy, or logins fail with "CSRF verification failed"
CSRF_TRUSTED_ORIGINS=https://netbox.kloud.lan
# Don't open the API to every browser origin
CORS_ORIGIN_ALLOW_ALL=False
# HSTS once you are happy with the setup
# SECURE_HSTS_SECONDS=31536000
TIME_ZONE=America/Toronto
# Leave SKIP_SUPERUSER=true; we create the admin by hand in step 7
SKIP_SUPERUSER=true
```

About the secrets:

- **`SECRET_KEY`**: Django signing key, at least 50 characters. Changing it later logs everyone out.
- **`API_TOKEN_PEPPER_1`**: NetBox 4.5+ hashes v2 API tokens with this pepper. **If you lose or change it, every v2 token stops working.** Store it in your password vault together with the DB password.
- Optional hardening: netbox-docker also reads each secret from a Docker secret file under `/run/secrets/` (`db_password`, `secret_key`, `api_token_pepper_1`, `redis_password`, `redis_cache_password`, `superuser_password`, ...). The env-file approach above is fine for a single-host pilot.
- Settings without a matching variable go in `configuration/extra.py` (or another `.py` file in `configuration/`). Don't edit `configuration/configuration.py` itself. Add the HTTPS-only cookie flags there, since netbox-docker has no env variable for them:

```python
# configuration/extra.py  (append)
SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
```

## 6. `docker-compose.override.yml`

Create `/opt/netbox/docker-compose.override.yml`:

```yaml
# Local changes on top of upstream docker-compose.yml. Survives netbox-docker upgrades.

x-netbox-common: &netbox-common
  image: docker.io/netboxcommunity/netbox:v4.7.5-5.1.2     # pinned
  restart: unless-stopped
  environment:
    # Trust your internal CA for outbound HTTPS (webhooks, Git data sources, LDAPS, ...)
    SSL_CERT_FILE: /etc/netbox/tls/ca-bundle.pem
    REQUESTS_CA_BUNDLE: /etc/netbox/tls/ca-bundle.pem
  volumes:
    - ./tls/ca-bundle.pem:/etc/netbox/tls/ca-bundle.pem:ro

services:
  netbox:
    <<: *netbox-common
    # No "ports:" here on purpose: only nginx is published.
    healthcheck:
      # First boot creates the whole schema and can take well over the upstream 90s.
      # Without this, "docker compose up -d" gives up with "container netbox is unhealthy"
      # and nginx / netbox-worker never start. Lower it again after the first start if you like.
      start_period: 600s

  netbox-worker:
    <<: *netbox-common

  postgres:
    restart: unless-stopped

  redis:
    restart: unless-stopped

  redis-cache:
    restart: unless-stopped

  nginx:
    image: docker.io/library/nginx:1.30-alpine
    restart: unless-stopped
    depends_on:
      netbox:
        condition: service_healthy
    ports:
      - "443:443"
      - "80:80"
    volumes:
      - ./nginx/netbox.conf:/etc/nginx/conf.d/default.conf:ro
      - ./tls/netbox.kloud.lan-chain.pem:/etc/nginx/tls/netbox.kloud.lan-chain.pem:ro
      - ./tls/netbox.kloud.lan.key:/etc/nginx/tls/netbox.kloud.lan.key:ro
```

Notes:

- Compose merges `volumes:` lists from the base file and the override, so the upstream config/media/scripts mounts are kept and the CA bundle is added.
- If the CA-bundle mount gives a permission error, check that `tls/ca-bundle.pem` is world-readable (644). The NetBox container runs as the `netbox` user.
- The nginx container reads the key as root before dropping privileges, so `600` on `netbox.kloud.lan.key` is fine.

## 7. nginx reverse proxy config

```bash
mkdir /opt/netbox/nginx
```

Create `/opt/netbox/nginx/netbox.conf`:

```nginx
# Redirect plain HTTP to HTTPS
server {
    listen 80;
    listen [::]:80;
    server_name netbox.kloud.lan;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    http2 on;
    server_name netbox.kloud.lan;

    ssl_certificate     /etc/nginx/tls/netbox.kloud.lan-chain.pem;
    ssl_certificate_key /etc/nginx/tls/netbox.kloud.lan.key;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers off;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 25m;          # image attachments, bulk imports

    location / {
        proxy_pass         http://netbox:8080;
        proxy_set_header   Host              $http_host;
        proxy_set_header   X-Real-IP         $remote_addr;
        proxy_set_header   X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto $scheme;
        proxy_read_timeout 300s;        # long GraphQL / bulk API calls
    }
}
```

Prefer Caddy or Traefik? Both work the same way: proxy to `netbox:8080`, load your cert/key from files, and turn off their automatic ACME certificates.

## 8. First start

```bash
cd /opt/netbox
docker compose config --quiet && echo "compose files OK"
docker compose pull
docker compose up -d
docker compose ps            # wait until netbox shows "healthy" (first start runs migrations: 2-5 min)
docker compose logs -f netbox
```

Check TLS from the host:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' https://netbox.kloud.lan/login/   # expect 200
openssl s_client -connect netbox.kloud.lan:443 -servername netbox.kloud.lan </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

## 9. Create the admin (superuser)

```bash
docker compose exec netbox /opt/netbox/netbox/manage.py createsuperuser
```

Log in at `https://netbox.kloud.lan/` with that account.

## 10. API token for AVD / Ansible

Use a dedicated service account, not your admin login.

1. **Admin → Users → Add**: create user `svc-avd` (not staff, not superuser).
2. **Admin → Permissions → Add** an object permission, for example `avd-read`:
   - Actions: **view** only.
   - Object types: `dcim | *`, `ipam | *`, `extras | tag`, `tenancy | tenant` (add more as the exporter grows).
   - Also add `virtualization | cluster` and `virtualization | virtual machine`. The Ansible inventory plugin
     (`netbox.netbox.nb_inventory`) always reads clusters and virtual machines, even when the fabric has none.
     Without them, `make build` still works but prints
     `Permission denied: .../api/virtualization/virtual-machines/...` and `.../api/virtualization/clusters/...`.
   - Assign it to user `svc-avd`.
3. Log in as `svc-avd` (or, as admin, use **Admin → API Tokens → Add** for that user) and create a token:
   - Version **v2** (v1 tokens are deprecated since NetBox 4.6 and go away in 5.0).
   - **Write enabled: off** for the pilot (AVD only reads NetBox).
   - Optional: set an expiry and restrict *Allowed IPs* to the AVD jump host.
4. **Copy the token now.** v2 tokens are shown once. The full value looks like `nbt_<key>.<token>`.


Test it:

```bash
export NETBOX_API=https://netbox.kloud.lan
export NETBOX_TOKEN='nbt_XXXXXXXXXXXX.YYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYYY'
# ⚠️ LAB ONLY: real tokens, shown so you can see what a v2 token looks like (nbt_<key>.<token>).
# Pick ONE export. The last one run wins.
#   svc-avd → USE THIS ONE for AVD / Ansible (make build, ansible-inventory). Read-only service account (step 10).
#   daniel  → personal token, for manual tests only. scripts/netbox_seed.py needs a write-enabled token.
# svc-avd
export NETBOX_TOKEN='nbt_DEvFwVYHPWTo.Y61Q03ER75OcvJjNdgUqQHesPIKO79VxqrzidwbG'
# daniel
export NETBOX_TOKEN='nbt_FCioOM9myQzR.Fl1YYUGojEixMRJVwEbPEY8m4eu8SteSQUeW4UNK'
curl -sS -H "Authorization: Bearer $NETBOX_TOKEN" -H "Accept: application/json" \
  "$NETBOX_API/api/status/" | python3 -m json.tool | head
```

v2 tokens use the `Bearer` scheme. `Authorization: Token ...` is only for legacy v1 tokens.

Output:
```json
{
    "django-version": "6.1.3",
    "hostname": "a53c160ed405",
    "installed_apps": {
        "django_filters": "26.2",
        "django_prometheus": "2.4.0",
        "django_rq": "4.2.0",
        "django_tables2": "3.0.1",
        "drf_spectacular": "0.30.0",
        "drf_spectacular_sidecar": "2026.10.1",
        "mptt": "0.18.0",
        "rest_framework": "3.18.3",
        "social_django": "6.1.0",
        "taggit": "7.0.0",
        "timezone_field": "7.2.2"
    },
    "netbox-version": "4.7.5",
    "netbox-full-version": "4.7.5-Docker-5.1.2",
    "plugins": {},
    "python-version": "3.14.4",
    "rq-workers-running": 1
}
```

## 11. Make the AVD side trust your CA and use the v2 token

Your AVD dev container talks to NetBox in two ways, and both must trust your root CA.

**pynetbox (`scripts/netbox_export.py`)** uses Python `requests`. pynetbox 7.6 or later (the skeleton requires it) detects the `nbt_` prefix and sends `Bearer` automatically. The exporter trusts `certs/ca-bundle.pem` (public CAs + your root) when that file exists, or whatever `REQUESTS_CA_BUNDLE` points to. See `certs/README.md` in the skeleton for how to build the bundle.

Don't set `REQUESTS_CA_BUNDLE` in `devcontainer.json` to a file that may not exist yet: pip honours it too and the container's `postCreateCommand` would fail.

**`netbox.netbox.nb_inventory`** (already applied in the skeleton's `nb_inventory.yml`):

```yaml
plugin: netbox.netbox.nb_inventory
validate_certs: true
ca_path: certs/root-ca.pem                 # your internal root (or the bundle)
# A plain-string token is sent as "Token <value>", which v2 tokens reject.
# Use the dict form so the plugin sends "Bearer nbt_...".
api_endpoint: https://netbox.kloud.lan     # not templated by the plugin: plain string
token:
  type: Bearer
  # NETBOX_TOKEN env var if set, else the token in the shared vault.
  value: "{{ lookup('ansible.builtin.env', 'NETBOX_TOKEN') or (lookup('ansible.builtin.unvault', 'global_vars/avd-netbox-vault-enc.yml') | from_yaml).vault.netbox.netbox_token }}"
```

Store the `svc-avd` token in the shared vault as `vault.netbox.netbox_token`. The scripts (`scripts/nb_creds.py`) read the same vault entry and `api_endpoint`, so no environment variables are needed. The exports in step 10 are only for the `curl` test.

The CA certificate is public, so `certs/root-ca.pem` can be committed to the AVD repo. **Never commit the token or the server key.**

## 12. Backups

What to back up: the **PostgreSQL database** (everything you model), the **media volume** (image attachments), and the **config + secrets** (`env/`, `docker-compose.override.yml`, `nginx/`, `tls/`, `configuration/`). Redis holds nothing you need to keep.

`/opt/netbox/backup.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd /opt/netbox
DEST=/var/backups/netbox
STAMP=$(date +%F_%H%M)
mkdir -p "$DEST"

# 1. Database (consistent, online)
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' \
  > "$DEST/netbox-db_$STAMP.dump"

# 2. Media files
docker compose exec -T netbox tar -C /opt/netbox/netbox/media -czf - . \
  > "$DEST/netbox-media_$STAMP.tar.gz"

# 3. Config and secrets (contains passwords and the token pepper: protect this file)
tar -czf "$DEST/netbox-config_$STAMP.tar.gz" env docker-compose.override.yml nginx tls configuration

# Keep 14 days
find "$DEST" -name 'netbox-*' -mtime +14 -delete
```

```bash
chmod 700 /opt/netbox/backup.sh
# daily at 02:15
echo '15 2 * * * root /opt/netbox/backup.sh >> /var/log/netbox-backup.log 2>&1' | sudo tee /etc/cron.d/netbox-backup
```

Copy `/var/backups/netbox` off the host. A backup that lives only on the NetBox VM is not a backup.

### Restore

```bash
cd /opt/netbox
docker compose stop netbox netbox-worker nginx
docker compose exec -T postgres sh -c 'dropdb -U "$POSTGRES_USER" "$POSTGRES_DB" && createdb -U "$POSTGRES_USER" "$POSTGRES_DB"'
docker compose exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner' < /var/backups/netbox/netbox-db_<STAMP>.dump
docker compose start netbox netbox-worker
docker compose exec -T netbox tar -C /opt/netbox/netbox/media -xzf - < /var/backups/netbox/netbox-media_<STAMP>.tar.gz
docker compose start nginx
```

Restore needs the **same `API_TOKEN_PEPPER_1`** as when the backup was taken, or v2 tokens won't validate.

Test a restore once during the pilot, on a throwaway VM.

## 13. Upgrades

1. Read the [NetBox release notes](https://github.com/netbox-community/netbox/releases) and the [netbox-docker release notes](https://github.com/netbox-community/netbox-docker/releases) for every version you skip over.
2. Take a backup (`/opt/netbox/backup.sh`).
3. Move netbox-docker and the image tag together:

```bash
cd /opt/netbox
git fetch --tags
git checkout <new-netbox-docker-tag>                     # e.g. 5.1.3
sed -i 's|netbox:v4.7.5-5.1.2|netbox:v<new-netbox>-<new-netbox-docker>|' docker-compose.override.yml
docker compose pull
docker compose up -d                                       # migrations run automatically on start
docker compose logs -f netbox
```

4. Check the UI, then run `ansible-inventory -i nb_inventory.yml --graph` from the AVD dev container.

Watch for:

- **PostgreSQL major version changes** (for example 18 to 19) in a new `docker-compose.yml`. A new major cannot open the old data directory: dump with the old version, start the new one empty, restore. Or pin `postgres:18-alpine` in your override until you plan that move.
- **NetBox major version (5.0)**: v1 tokens are removed. You're already on v2 if you followed step 10.
- Diff upstream changes before applying: `git diff 5.1.2 <new-tag> -- docker-compose.yml env/`.

Rollback: `git checkout` the old tag, put the old image tag back, then **restore the database backup** (migrations are not reversible by just starting the old image).

## 14. Certificate renewal

```bash
cd /opt/netbox/tls
# put the new netbox.crt (and chain.pem if it changed) in place, then:
cat netbox.crt chain.pem > fullchain.pem
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

If your **root or intermediate** changes, rebuild `ca-bundle.pem` (step 4.2), run `docker compose up -d --force-recreate netbox netbox-worker`, and update `certs/` in the AVD repo.

Check expiry any time: `openssl x509 -enddate -noout -in /opt/netbox/tls/netbox.crt`.

## 15. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `netbox` stays `starting`/`unhealthy` on first boot | Migrations still running | Wait; watch `docker compose logs -f netbox`. Raise `start_period` in the override on slow disks. |
| `Waited 30s or more for the DB` | Wrong DB password, or the postgres volume was initialised with an older password | `DB_PASSWORD` must equal `POSTGRES_PASSWORD`. Postgres only reads the password on **first** init: if you changed it later, change it inside the DB (`ALTER USER netbox PASSWORD '...'`) or wipe the empty volume. |
| Login fails with **CSRF verification failed** | Missing `CSRF_TRUSTED_ORIGINS`, or proxy not passing `X-Forwarded-Proto` | Set `CSRF_TRUSTED_ORIGINS=https://<name>` and keep the proxy headers from step 7. |
| `400 Bad Request` | Host name not in `ALLOWED_HOSTS` | Add the exact name clients use. |
| `502 Bad Gateway` from nginx | NetBox not healthy yet, or wrong upstream | `docker compose ps`; upstream must be `http://netbox:8080`. |
| Browser warns about the cert | Root not trusted on the client, missing intermediate, or name not in SAN | Push the root via GPO/MDM; make sure `fullchain.pem` has leaf + intermediates; `openssl s_client -showcerts` to see what is served. |
| nginx: `key values mismatch` | Key and cert don't belong together | Compare hashes as in step 4.2. |
| Ansible: `CERTIFICATE_VERIFY_FAILED` | Dev container doesn't trust your root | Set `ca_path` in `nb_inventory.yml` and `REQUESTS_CA_BUNDLE` (step 11). Don't set `validate_certs: false` as a "fix". |
| API returns 403 with a v2 token that works in curl | Client sent `Token ...` instead of `Bearer ...` | Use the dict `token:` form in `nb_inventory.yml`; use a current pynetbox. |
| Ansible: `Permission denied: .../api/virtualization/virtual-machines/...` or `.../clusters/...` | The token's user can't view clusters or virtual machines; `nb_inventory` always reads them | Add `virtualization \| cluster` and `virtualization \| virtual machine` (view) to the `avd-read` permission (step 10). |
| All v2 tokens stopped working | `API_TOKEN_PEPPER_1` changed or lost | Restore the original pepper from your vault. If it is gone, issue new tokens. |
| Webhooks / Git data sources to internal HTTPS fail | NetBox container doesn't trust your CA | Check the `ca-bundle.pem` mount and the `REQUESTS_CA_BUNDLE`/`SSL_CERT_FILE` env in the override. |
| Background jobs (scripts, sync) never run | `netbox-worker` down | `docker compose logs netbox-worker`. |

Useful commands:

```bash
docker compose ps
docker compose logs --tail=200 netbox
docker compose exec netbox /opt/netbox/netbox/manage.py nbshell      # Python shell with NetBox models
docker compose exec netbox /opt/netbox/netbox/manage.py showmigrations | grep '\[ \]'
docker compose exec netbox env | grep -E 'CA_BUNDLE|SSL_CERT'
```

## 16. Quick checklist

- [ ] netbox-docker checked out at `5.1.2`, image pinned to `v4.7.5-5.1.2`
- [ ] All example passwords replaced; `SECRET_KEY` and `API_TOKEN_PEPPER_1` stored in the vault
- [ ] `ALLOWED_HOSTS` and `CSRF_TRUSTED_ORIGINS` set to the real name
- [ ] Cert, key, chain in `tls/`; `fullchain.pem` and `ca-bundle.pem` built; key/cert hashes match
- [ ] `docker compose up -d`; all services healthy; `https://` loads with no warning
- [ ] Superuser created; `svc-avd` user with view-only permission (including virtualization clusters and virtual machines) and a v2 read-only token
- [ ] AVD dev container trusts the root CA; `nb_inventory.yml` uses `ca_path` and the `Bearer` token dict
- [ ] Nightly backup running and copied off-host; one restore tested
