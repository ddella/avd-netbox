# Demo: add a VLAN in NetBox and let AVD build the configuration

**Audience:** customer network team · **Duration:** about 20 minutes · **Fabric:** DC1 pilot (2 spines, 6 leaves in 3 MLAG pairs, EVPN/VXLAN)

This demo shows the day-2 workflow the pilot was built for. The operator describes *what* they want in NetBox. AVD works out *how*, on every switch that needs it.

![Workflow: NetBox (source of truth), netbox_export.py, network_services.yml in Git, AVD build, configs and diff, deploy, ANTA](demo-add-vlan-workflow.svg)

**The example change:** a new database segment for the PROD VRF.

| Field | Value |
|---|---|
| VLAN | 130, `PROD_DB` |
| Tenant / VRF | `TENANT_A` / `PROD` (L3 VNI 10) |
| Subnet | 10.10.130.0/24 |
| Anycast gateway | 10.10.130.1 |
| L2 VNI | 10130 (base 10000 + VLAN ID, nothing to type) |
| Server access | add VLAN 130 to the server1 trunk (leaf1a/leaf1b) |

All config snippets below are real output from the pilot skeleton, built with AVD 6.5.0 (lab values). Your management IPs and router IDs may differ.

---

## 0. Before the demo (10 minutes, the day before)

Run these in the dev container, on a clean branch of the pilot repo.

```bash
git switch main && git pull
git switch -c demo/add-vlan-130
export NETBOX_API=https://netbox.example.com
export NETBOX_TOKEN=nbt_...          # read-only token is enough for the export

python scripts/netbox_export.py --site dc1   # regenerate from NetBox as it is today
make build
git status                                    # must show no changes
```

`git status` should be clean. That proves that NetBox, Git and the generated configs agree *before* the change, so the only diff in the demo will be the new VLAN.

> **Watch out:** the starter exporter does not write `vtep_diagnostic` blocks. If your committed `network_services.yml` still has them, the first export removes them and Loopback10/20 drop out of the configs. Either add them to the exporter first, or do one "align with NetBox" commit before the demo so it does not show up in the middle of it.

Also check the lab or fabric is healthy, so validation at the end is green: `make validate`.

---

## 1. Add the VLAN in NetBox (the source of truth)

Three objects. The exporter turns "VLAN + prefix in a VRF" into a routed SVI; a VLAN with no prefix would become a pure L2 VLAN.

**a. VLAN** (IPAM ➜ VLANs ➜ Add)

| Field | Value |
|---|---|
| Site | DC1 |
| VID | 130 |
| Name | PROD_DB |
| Status | Active |
| Tenant | TENANT_A |
| AVD VNI override (`avd_vni`) | leave empty, so the VNI is 10130 |

**b. Prefix** (IPAM ➜ Prefixes ➜ Add)

| Field | Value |
|---|---|
| Prefix | 10.10.130.0/24 |
| VRF | PROD |
| VLAN | 130 (PROD_DB) |
| Tenant | TENANT_A |
| Status | Active |

**c. Anycast gateway IP** (IPAM ➜ IP Addresses ➜ Add). Optional: without it the exporter uses the first host of the prefix, which is the same here.

| Field | Value |
|---|---|
| Address | 10.10.130.1/24 |
| VRF | PROD |
| Role | Anycast |
| Status | Active |

**Talking point:** the operator never typed a VNI, a route target, a route distinguisher or a switch name. Those are derived.

<details>
<summary>Same change through the NetBox API (for automation-minded audiences)</summary>

```python
import os, pynetbox
nb = pynetbox.api(os.environ["NETBOX_API"], token=os.environ["NETBOX_TOKEN"])  # write token
site   = nb.dcim.sites.get(slug="dc1")
tenant = nb.tenancy.tenants.get(slug="tenant-a")
prod   = nb.ipam.vrfs.get(name="PROD")
vlan = nb.ipam.vlans.create(vid=130, name="PROD_DB", site=site.id, tenant=tenant.id, status="active")
nb.ipam.prefixes.create(prefix="10.10.130.0/24", vrf=prod.id, vlan=vlan.id, tenant=tenant.id, status="active")
nb.ipam.ip_addresses.create(address="10.10.130.1/24", vrf=prod.id, role="anycast", status="active")
```
</details>

---

## 2. Export NetBox into the AVD variables

```bash
make export-check                             # preview, writes nothing
python scripts/netbox_export.py --site dc1    # writes group_vars/NETWORK_SERVICES/network_services.yml
git diff group_vars/
```

The whole change in Git is four lines:

```diff
--- a/group_vars/NETWORK_SERVICES/network_services.yml
+++ b/group_vars/NETWORK_SERVICES/network_services.yml
@@ -27,6 +27,10 @@
       name: PROD_APP
       enabled: true
       ip_address_virtual: 10.10.120.1/24
+    - id: 130
+      name: PROD_DB
+      enabled: true
+      ip_address_virtual: 10.10.130.1/24
   l2vlans:
   - id: 3401
     name: L2_ONLY_3401
```

**Talking point:** this file is generated and committed. Every NetBox change becomes a small, readable diff that can be reviewed in a pull request.

### Give a server access to the new VLAN

Server ports are still described in Git during the pilot (`connected_endpoints.yml` comes from NetBox cables in the next phase). Add 130 to server1's trunk:

```diff
--- a/group_vars/CONNECTED_ENDPOINTS/connected_endpoints.yml
+++ b/group_vars/CONNECTED_ENDPOINTS/connected_endpoints.yml
@@ -11,7 +11,7 @@ servers:
       - endpoint_ports: [eth1, eth2]
         switch_ports: [Ethernet5, Ethernet5]
         switches: [dc1-leaf1a, dc1-leaf1b]
-        vlans: 110,120,210,220
+        vlans: 110,120,130,210,220
         native_vlan: 4092
         mode: trunk
```

---

## 3. Build the configurations (offline)

```bash
make build        # ansible-playbook build.yml: eos_designs + eos_cli_config_gen
git status
```

Nothing touches a switch. AVD rewrites `intended/structured_configs/`, `intended/configs/` and the fabric documentation under `documentation/`.

```
modified:   intended/configs/dc1-leaf1a.cfg      (+15 VLAN, +1/-1 trunk)
modified:   intended/configs/dc1-leaf1b.cfg      (+15 VLAN, +1/-1 trunk)
modified:   intended/configs/dc1-leaf2a.cfg      (+15)
modified:   intended/configs/dc1-leaf2b.cfg      (+15)
modified:   intended/configs/dc1-leaf3a.cfg      (+15)
modified:   intended/configs/dc1-leaf3b.cfg      (+15)
                                    spine1, spine2: unchanged
```

**Talking point:** one VLAN in NetBox became 6 coordinated switch changes. The spines are untouched because, in an EVPN/VXLAN fabric, they only carry the underlay and the overlay sessions. AVD knows that and leaves them alone.

---

## 4. Read the generated config diff

```bash
git diff intended/configs/dc1-leaf1a.cfg
```

Real output for `dc1-leaf1a`:

```diff
@@ -25,6 +25,9 @@
 vlan 120
    name PROD_APP
 !
+vlan 130
+   name PROD_DB
+!
 vlan 210
    name DEV_WEB
 !
@@ -77,7 +77,7 @@
    description SERVER_server1_bond0
    no shutdown
    switchport trunk native vlan 4092
-   switchport trunk allowed vlan 110,120,210,220
+   switchport trunk allowed vlan 110,120,130,210,220
    switchport mode trunk
    switchport
    mlag 5
@@ -137,6 +140,12 @@
    vrf PROD
    ip address virtual 10.10.120.1/24
 !
+interface Vlan130
+   description PROD_DB
+   no shutdown
+   vrf PROD
+   ip address virtual 10.10.130.1/24
+!
 interface Vlan210
    description DEV_WEB
    no shutdown
@@ -183,6 +192,7 @@
    vxlan udp-port 4789
    vxlan vlan 110 vni 10110
    vxlan vlan 120 vni 10120
+   vxlan vlan 130 vni 10130
    vxlan vlan 210 vni 10210
    vxlan vlan 220 vni 10220
    vxlan vlan 3401 vni 13401
@@ -280,6 +290,11 @@
       route-target both 10120:10120
       redistribute learned
    !
+   vlan 130
+      rd 10.255.0.3:10130
+      route-target both 10130:10130
+      redistribute learned
+   !
    vlan 210
       rd 10.255.0.3:10210
       route-target both 10210:10210
```

What AVD derived from four lines of intent:

| Block | Where it came from |
|---|---|
| `vlan 130` / `name PROD_DB` | VLAN ID and name from NetBox |
| `interface Vlan130` in `vrf PROD` with `ip address virtual` | the prefix's VRF and the anycast IP; the same gateway on all 6 leaves |
| `vxlan vlan 130 vni 10130` | `mac_vrf_vni_base` 10000 + VLAN ID |
| `router bgp` ➜ `vlan 130` RD and RT | RD = this leaf's router ID (Loopback0) : VNI, RT = VNI:VNI |
| trunk on Port-Channel5 | the server1 entry in `connected_endpoints.yml` |

Show one other leaf to make the point that values are computed per switch. On `dc1-leaf3a` the block is identical except the route distinguisher:

```diff
+   vlan 130
+      rd 10.255.0.7:10130
+      route-target both 10130:10130
+      redistribute learned
```

Open `documentation/fabric/` or `documentation/devices/dc1-leaf1a.md` as well: the VLAN, SVI and VXLAN tables already list VLAN 130.

---

## 5. Review and merge (GitOps)

```bash
git add group_vars/ intended/ documentation/
git commit -m "Add VLAN 130 PROD_DB (PROD) from NetBox; trunk to server1"
git push -u origin demo/add-vlan-130
```

Open a pull request. The reviewer sees the 4-line intent change and the generated config diff side by side, and CI can run `make build` again to check that the committed configs match the intent.

---

## 6. Deploy (optional in the demo)

Dry run first. Limit to the leaves; the spines have no change anyway.

```bash
ansible-playbook deploy.yml --check --diff --limit LEAFS   # = make deploy-check, limited
ansible-playbook deploy.yml --diff --limit LEAFS           # push (eAPI, config replace)
```

The `--check --diff` output compares the intended config with the running config on each switch, so it shows the same lines as step 4. If it shows *more* than that, someone changed a switch by hand: stop and investigate. That is drift detection for free.

Running configs are backed up to `config_backup/` before the push.

**With CloudVision instead of eAPI:** `ansible-playbook deploy-cvp.yml --limit LEAFS` creates a workspace and a change control that is *not* executed, so the change is reviewed and run from CloudVision.

---

## 7. Validate with ANTA (optional in the demo)

```bash
make validate     # ansible-playbook validate.yml (arista.avd.anta_runner)
```

`anta_runner` builds the test catalog from the new structured configs, so its checks (BGP/EVPN sessions, MLAG, interface state and more) follow the new intent without any edit. Reports are written under `anta/`.

To prove the VLAN-to-VNI binding explicitly, add this to `anta/user_catalogs/pilot_extra_tests.yml` before running:

```yaml
anta.tests.vxlan:
  - VerifyVxlanVniBinding:
      bindings:
        10130: 130
```

End-to-end check in the lab: give server1 an address on VLAN 130 and ping the gateway.

```bash
# containerlab host
docker exec -it clab-avd-pilot-server1 bash -c \
  "ip link add link bond0 name bond0.130 type vlan id 130 && ip addr add 10.10.130.11/24 dev bond0.130 && ip link set bond0.130 up && ping -c3 10.10.130.1"
```

---

## Fallback: no NetBox (edit the YAML directly)

If NetBox is unreachable during the demo, or to show what AVD needs underneath, make the same change by hand in `group_vars/NETWORK_SERVICES/network_services.yml`, under `TENANT_A` ➜ `vrfs` ➜ `PROD` ➜ `svis`:

```yaml
          - id: 130
            name: PROD_DB
            enabled: true
            ip_address_virtual: 10.10.130.1/24
```

Then continue at step 3 (`make build`). The generated configs are byte-for-byte the same as through NetBox.

For a pure Layer 2 VLAN (no gateway, no VRF), add it under `l2vlans` instead:

```yaml
    l2vlans:
      - id: 3402
        name: L2_ONLY_3402
```

> If `network_services.yml` is already generated by the exporter, a hand edit is overwritten by the next export. After the demo, put the VLAN into NetBox too (or revert the hand edit) so the two stay in sync.

---

## Roll back

Delete the VLAN, prefix and IP in NetBox, re-export, build and deploy. Or simply `git revert` the merge commit, `make build`, `make deploy`. AVD removes everything it added, because the deploy replaces the whole config.

---

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| VLAN 130 not in the exported file | The VLAN has no tenant, or is not on site DC1. The exporter skips both. |
| VLAN 130 exported under `l2vlans` instead of as an SVI | The prefix has no VRF, is not linked to the VLAN, or its VRF has no `avd_vrf_vni`. |
| Gateway is not .1 | No anycast IP exists, and the prefix's first host is not what you wanted; add the IP with role Anycast. |
| `git diff` shows Loopback10/20 removed | `vtep_diagnostic` not in the exporter yet; see step 0. |
| Deploy diff shows unrelated lines | Manual changes on the switch (drift). Investigate before pushing. |
| Server cannot reach the gateway | VLAN not on the server trunk: check `connected_endpoints.yml` and the server's VLAN subinterface. |
