# Start the lab: pilot runbook

This runbook brings up the pilot from a cold start, in order:

1. NetBox
2. The containerlab fabric (8 cEOS switches)
3. Building the configs with AVD
4. Onboarding the switches to CloudVision
5. Pushing the configuration
6. Validating the fabric

Each step ends with a check. Don't start the next step until that check passes.

| Where | What runs there |
|-------|-----------------|
| **Lab host** | Docker (NetBox) and containerlab |
| **Dev container** | Every `make` and `ansible-playbook` command |

Run `make help` to list all targets.

---

## 0. Before you start

You need:

- [ ] The dev container open in VS Code ("Dev Containers: Reopen in Container").
- [ ] Your age key, so Ansible can decrypt the vaults ([Docs/01_Ansible_Vault_Age.md](Docs/01_Ansible_Vault_Age.md)).
- [ ] The CloudVision **device onboarding token** in the shared vault as `vault.cvaas.onboarding_token`. This is not the service account token.
- [ ] Your CloudVision service account token in your personal vault, for `make cv-deploy`.
- [ ] `netbox.kloud.lan` resolving to the lab host, with `certs/root-ca.crt` trusted.

---

## 1. Check NetBox

On the lab host:

```bash
docker ps --format "table {{.Names}}\t{{.State}}\t{{.Status}}\t{{.Ports}}" --filter name=netbox
```

✅ All six containers are `running`, and the ones with a health check are `(healthy)`:

```text
NAMES                    STATE     STATUS                   PORTS
netbox-netbox-worker-1   running   Up 9 minutes (healthy)
netbox-nginx-1           running   Up 9 minutes             0.0.0.0:80->80/tcp, [::]:80->80/tcp, 0.0.0.0:443->443/tcp, [::]:443->443/tcp
netbox-netbox-1          running   Up 9 minutes (healthy)
netbox-postgres-1        running   Up 9 minutes (healthy)   5432/tcp
netbox-redis-cache-1     running   Up 9 minutes (healthy)   6379/tcp
netbox-redis-1           running   Up 9 minutes (healthy)   6379/tcp
```

If a container is missing or exited, start the stack from the netbox-docker directory with `docker compose up -d` ([netbox-docker-install.md](netbox-docker-install.md)).

---

## 2. Connect the dev container to NetBox

Nothing to export: Ansible and the scripts read the NetBox URL from `api_endpoint` in `nb_inventory.yml` and the read-only token from the shared vault (`vault.netbox.netbox_token` in `global_vars/avd-netbox-vault-enc.yml`). Check that both resolve:

```bash
make check-env      # prints the URL and the token length, never the token
```

The variables below are optional. If set, they **override** those values: `NETBOX_TOKEN` takes the place of the vault token (in `nb_inventory.yml` and in the scripts), and `NETBOX_API` takes the place of `api_endpoint` (in the scripts only). Use them to try another token, or to pass a write-enabled token to `scripts/netbox_seed.py`. They don't persist: set them again every time the dev container starts, and `unset NETBOX_TOKEN` to go back to the vault token.

```bash
# hostname of NetBox (Nginx proxy) + token for svc-avd (overrides the vault token)
# ⚠️ LAB ONLY: real read-only token of the svc-avd service account, the one to use for AVD / Ansible.
# A v2 token looks like nbt_<key>.<token>. See netbox-docker-install.md step 10.
export NETBOX_API=https://netbox.kloud.lan
export NETBOX_TOKEN='nbt_DEvFwVYHPWTo.Y61Q03ER75OcvJjNdgUqQHesPIKO79VxqrzidwbG'
```

To avoid putting the token in your shell history, run `source scripts/netbox-env.sh` instead. It prompts for the token.

Check the connection with `curl` (this one needs the variables exported):

```bash
curl -sS -H "Authorization: Bearer $NETBOX_TOKEN" -H "Accept: application/json" \
  "$NETBOX_API/api/status/" | python3 -m json.tool
```

✅ You get JSON with `netbox-version`.

| Error | Fix |
|-------|-----|
| `401` / `Invalid token` | Wrong token, or the variable is not exported. |
| SSL error | `certs/root-ca.crt` is not trusted. |

---

## 3. Install the dependencies

Skip this step if the dev container already installed them.

```bash
pip install -r requirements.txt
ansible-galaxy collection install -r requirements.yml
```

---

## 4. Check the inventory

```bash
make inventory
```

✅ The graph shows the 8 pilot switches: `dc1-spine1`, `dc1-spine2`, `dc1-leaf1a`, `dc1-leaf1b`, `dc1-leaf2a`, `dc1-leaf2b`, `dc1-leaf3a` and `dc1-leaf3b`.

If you get a `Permission denied` on virtualization clusters or VMs, the token is missing view permissions. See [netbox-docker-install.md](netbox-docker-install.md), step 10.

---

## 5. Start the fabric (containerlab)

On the lab host:

```bash
# make lab-up        # = sudo containerlab deploy -t clab/topology.clab.yml
containerlab deploy -t clab/topology.clab.yml
containerlab inspect -t clab/topology.clab.yml
```

> ‼️IMPORTANT‼️ I need to start the lab outside the Dev Container with: `containerlab deploy -t clab/topology.clab.yml`

✅ All 8 nodes are `running`, each with its management IP.

At boot, each switch creates its own `eAPI.key` and a self-signed `eAPI.crt`. The script retries for up to 5 minutes while the switch's PKI starts. A `not ready after 5 min` message means the switch is still booting: run `make lab-up` again.


### Configure Linux servers

Assigns IP addresses and hostname to Linux servers

```bash
# Sets hostname for LLDP daemon
clab/host_l3_config/set-hostname-dc1.sh
# Sets layer 3 Ethernet interfaces
clab/host_l3_config/l3_build_dc1.sh
```

---

## 6. Build the configurations

```bash
make build
```

This generates `intended/configs/<host>.cfg` and the documentation in `documentation/`, without touching the switches. The onboarding in step 7 reads its TerminAttr line from these files, so run `make build` first.

---

## 7. Onboard the switches to CloudVision

```bash
ansible-playbook playbooks/onboard-cv.yml -e "target_hosts=DC1" -e ansible_password=admin
# One switch:
#   ansible-playbook playbooks/onboard-cv.yml --limit dc1-leaf1a -e ansible_password=admin
```

> **Why `-e ansible_password=admin`?** A freshly started lab still has the initial login `admin` / `admin`. Ansible normally logs in with the password from the vault (`vault.users.admin.password`), and the switches only get that password after the first push in step 8. So until then, override it for the run with `-e ansible_password=admin`. Extra vars (`-e`) take precedence over the vault value.
>
> Don't use it after step 8: the switches then use the vault password, so run the command without `-e ansible_password=...` (or `make onboard-cv`, which can't pass `-e`).

For each switch, the playbook:

1. Writes the onboarding token to the switch.
2. Applies the `daemon TerminAttr` line generated by AVD: VRF `MGMT`, with `-disableaaa`, so CloudVision can push configs.
3. Restarts TerminAttr and checks that it is running.

✅ Every host reports TerminAttr running.

| Error | Fix |
|-------|-----|
| `HTTP Error 401` | Wrong password for the switch's current state: `-e ansible_password=admin` on a new lab, nothing after step 8. |
| Token expired | Generate a new onboarding token in CloudVision and update the vault. |
| VRF not found | Check `mgmt_interface_settings.vrf` in `group_vars/all/mgmt.yml` (case-sensitive: `MGMT`). |

### Accept the switches in CloudVision

> Tags them with `ddn_switches`.  

1. Go to **Provision ➜ Studios ➜ Inventory and Topology ➜ Network Updates ➜ Accept All Updates**.
2. **Submit** the workspace. This doesn't create a change control.

✅ All 8 switches are listed as streaming under **Devices ➜ Inventory**.

---

## 8. Push the configuration

Push through CloudVision (the pilot path):

```bash
make cv-deploy
```

This builds the configs again and creates a CloudVision workspace with them.

1. In CloudVision, open the workspace and review the config diffs.
2. **Submit** the workspace.
3. Approve and execute the change control.

✅ The change control completes, and the switches show no config diff in CloudVision.

<details>
<summary>Alternative: push directly over eAPI, without CloudVision</summary>

```bash
make deploy-check             # dry run: shows the diff, changes nothing
make deploy                   # asks for confirmation, then config replace + save
make deploy LIMIT=dc1-leaf1a  # one switch
```

Ansible logs in with the password AVD configures for its user (`vault.users.<user>.password`). If the two differ, the first deploy changes the password and fails halfway with `HTTP Error 401`. The running config is then not saved.

</details>

---

## 9. Validate the fabric

```bash
make validate
```

ANTA checks the operational state: interfaces, BGP and EVPN sessions, MLAG, and reachability.

✅ No failed tests. The reports are in `anta/`.

---

## 10. Optional: eAPI certificates signed by the internal CA

By default, eAPI serves a self-signed certificate. To serve certificates signed by the internal CA, follow [scripts/README-Switch-CSR-workflow.md](scripts/README-Switch-CSR-workflow.md):

```bash
ansible-playbook playbooks/eapi-cert.yml                 # 1. CSRs     -> pki/csr/
scripts/sign-csrs.sh                                     # 2. sign     -> pki/signed/
ansible-playbook playbooks/eapi-cert.yml --tags import   # 3. check + import
```

The CA private key (`pki/int-ca.key`) never leaves your workstation. Keep it at `chmod 600`.

After `make lab-down` and the next `make lab-up`, the switches have new keys, so run steps 1 to 3 again.

---

# ✋🏻🛑⛔️ Stop the lab

To stop the lab, clean up CloudVision first, then destroy the fabric. If you skip the cleanup, the next start finds old devices and configlets in CloudVision.

## 1. Decommission the switches in CloudVision

Before you start, check that all 8 switches are listed as streaming under **Devices ➜ Inventory**.

1. Go to **Inventory ➜ Device Registration ➜ Decommission and Replace Devices**.
2. Select the 8 switches (`dc1-*`).
3. Click **Decommission** and confirm.

✅ After 2 to 5 minutes, the 8 switches are gone from **Devices ➜ Inventory**.

## 2. Delete the AVD static configlets

`make cv-deploy` created one static configlet per switch, named `avd-6.5.0*`.

1. Go to **Provision ➜ Studios ➜ Static Configuration ➜ Configlet Library**.
2. Select all `avd-6.5.0*` configlets.
3. Delete them.
4. **Submit** the workspace.

✅ No `avd-6.5.0*` configlets are left in the Configlet Library.

## 3. Destroy the fabric

On the lab host, destroy the Containerlab switches:

```bash
make lab-down      # = containerlab destroy -t clab/topology.clab.yml --cleanup
```

`--cleanup` wipes the switch flash, including configs, eAPI keys and the CloudVision enrollment.

✅ `containerlab inspect -t clab/topology.clab.yml` lists no running nodes.

### Next start

Begin again at step 5. Because the switches were decommissioned, you must onboard them again (step 7) with a valid onboarding token.

---

## Quick troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `NetBox URL not found` / `NetBox token not found` | `api_endpoint` missing in `nb_inventory.yml`, or `netbox.netbox_token` missing in the shared vault | Step 2 |
| `Cannot decrypt global_vars/avd-netbox-vault-enc.yml` | age key not found by `scripts/vault_wrapper-client.sh` | Set `AGE_PRIVATE_KEY` ([Docs/01_Ansible_Vault_Age.md](Docs/01_Ansible_Vault_Age.md)) |
| `Permission denied` on `/virtualization/...` | Read-only token lacks view permissions | [netbox-docker-install.md](netbox-docker-install.md), step 10 |
| `HTTP Error 401` during `make deploy` | `ansible_password` ≠ password configured by AVD | See [group_vars/FABRIC/fabric_ansible_connectivity.yml](group_vars/FABRIC/fabric_ansible_connectivity.yml) |
| PKI `not ready after 5 min` at lab start | Switch still booting | `make lab-up` again |
| Switch not visible in CloudVision | TerminAttr not enrolled, or token expired | Step 7, check `show daemon TerminAttr` |
| CloudVision can't push config | `-disableaaa` missing on TerminAttr | `make build`, then step 7 again |
