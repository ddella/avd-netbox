# AVD 6.5 + NetBox PoC skeleton

Repository skeleton for the Arista AVD pilot described in `avd-netbox-pilot-plan.md`:
one site (DC1), **2 spines + 6 leaves (3 MLAG pairs)**, L3LS EVPN/VXLAN with eBGP underlay and overlay.
It starts with static YAML (lab first), then moves the inventory and the network services to **NetBox as source of truth**.

The group_vars follow Arista's `single-dc-l3ls` example for AVD 6.5.0, adapted to 8 switches.
The inputs were checked with `pyavd 6.5.0`: no schema errors or deprecation warnings, and all 8 configs build.

## Topology

![DC1 lab topology: 2 spines, 3 MLAG leaf pairs and 3 hosts](L3L3-2PINES-3LEAFS-3HOSTS.svg)

## Pinned versions

| Component | Version | Where it is pinned |
|---|---|---|
| AVD (`arista.avd` collection + `pyavd`) | **6.5.0** | `.devcontainer/devcontainer.json` image tag |
| Dev container image | `registry.gitlab.com/ddella/avd-containers/acme-avd6.5.0-python3.14` | official Arista "universal" image |
| ansible-core | supplied by the image (AVD 6.5 supports 2.16 to 2.21) | image |
| `netbox.netbox` collection | `>=3.24,<4.0` (phase 2) | `requirements.yml` |
| `pynetbox` | `>=7.6,<8` (phase 2) | `requirements.txt` |
| `pytz` | any (phase 2, needed by `nb_inventory`) | `requirements.txt` |
| cEOS-lab | `ceos:4.36.3M` **placeholder** | `clab/topology.clab.yml` |
| NetBox | 4.x (plan assumption A4) | your instance |

To upgrade AVD later, change only the image tag (for example `python3.14-avd-v6.6.0`), rebuild the container, and run `build.yml` to review the config diff.

> **AVD 6.x changes to know:** the `eos_validate_state` role was **removed** in AVD 6. Its replacement is `arista.avd.anta_runner` (used in `validate.yml`). Arista also labels the dev container images "early preview": they are fine for a PoC, so pin the tag and do not use `latest`.

## Repository layout

```
.
├── .devcontainer/                    # AVD 6.5 dev container (devcontainer.json, setup and cert scripts)
├── ansible.cfg                       # inventory = NetBox (nb_inventory.yml), global_vars vault plugin
├── Makefile                           # make help: build / deploy-check / deploy / cv-deploy / validate ...
├── requirements.yml / requirements.txt  # extras not in the image (netbox.netbox, pynetbox, pytz)
├── nb_inventory.yml                  # NetBox dynamic inventory (active, see ansible.cfg)
├── inventory_groups.yml              # maps NetBox roles -> AVD groups (FABRIC, DC1, SPINES, LEAFS ...)
├── inventory.yml                     # static fallback inventory (8 switches, clab IPs)
├── README.md                         # this file
├── README-Start_lab.md               # pilot runbook: start, onboard to CloudVision, deploy, stop
├── README-Netbox-Install.md          # NetBox (netbox-docker) install, tokens and permissions
├── group_vars/
│   ├── all/                          # one file per feature: aaa, cloudvision, eapi, mgmt, ntp,
│   │                                 #   management-security (SSL profile eAPI), snmp, logging ...
│   ├── FABRIC/
│   │   ├── fabric_variables.yml      # fabric-wide AVD settings
│   │   ├── fabric_ansible_connectivity.yml  # eAPI connection (password = AVD-configured user)
│   │   └── fabric_device_global_tags.yml    # CloudVision tags
│   ├── DC1/dc1.yml                   # site settings (mgmt gateway)
│   ├── SPINES/                       # spine node definitions + CloudVision tags (all/)
│   ├── LEAFS/                        # leaf node_groups = MLAG pairs + CloudVision tags (all/)
│   ├── NETWORK_SERVICES/network_services.yml        # tenants, VRFs, VLANs (later from NetBox)
│   └── CONNECTED_ENDPOINTS/connected_endpoints.yml  # servers (later from NetBox cables)
├── host_vars/                        # empty on purpose: avoid per-host vars (plan goal G1)
├── global_vars/                      # vaults encrypted with age (shared + personal), not in git
├── common_tasks/load_vaults.yml      # loads and merges the shared and personal vaults
├── custom_templates/cv_tags/         # custom CloudVision tag template
├── playbooks/
│   ├── build.yml                     # eos_designs + eos_cli_config_gen -> intended/, documentation/
│   ├── deploy.yml                    # eos_config_deploy_eapi (config replace, pre/post backups)
│   ├── onboard-cv.yml                # onboard switches to CVaaS (token + TerminAttr -disableaaa)
│   ├── cv-deploy.yml                 # cv_deploy: push configs to a CloudVision workspace
│   ├── deploy-cvp.yml                # optional CloudVision deploy (workspace + change control, not executed)
│   ├── verify_cvaas_auth.yml         # check the CloudVision service account token
│   ├── validate.yml                  # anta_runner (ANTA state validation)
│   ├── eapi-cert.yml                 # eAPI certificate CSR workflow (csr / --tags import)
│   └── encrypt_*.yml                 # helpers: encrypt BGP / NTP / TACACS keys, sha512 passwords
├── scripts/
│   ├── netbox-env.sh                 # optional: exports NETBOX_API, prompts for NETBOX_TOKEN (overrides the vault)
│   ├── nb_creds.py                   # NetBox URL + token for the scripts (env vars, else nb_inventory.yml + vault)
│   ├── netbox_seed.py                # seeds NetBox with the pilot devices
│   ├── netbox_export.py              # PHASE 2 starter: NetBox -> network_services.yml
│   ├── sign-csrs.sh                  # signs pki/csr/*.csr with the intermediate CA
│   ├── README-Switch-CSR-workflow.md # eAPI certificate workflow, step by step
│   └── vault_wrapper-client.sh       # age client for ansible-vault (vault_identity_list)
├── certs/                            # internal root / intermediate CA, NetBox cert (public certs only)
├── pki/                              # eAPI certificate workflow
│   ├── csr/                          # CSRs from the switches (eapi-cert.yml)
│   ├── signed/                       # signed certificates (sign-csrs.sh), not in git
│   └── int-ca.crt / int-ca.key       # intermediate CA: the key never leaves this machine, not in git
├── anta/user_catalogs/               # extra ANTA tests merged into the AVD catalog
├── clab/                             # cEOS lab (containerlab)
│   ├── topology.clab.yml             # 8 cEOS nodes; boot creates eAPI.key / eAPI.crt
│   ├── templates/ceos-cfg.j2         # startup config template
│   ├── init-configs/<host>/ceos-config  # per-node serial / system MAC
│   └── set-deterministic-macs.sh
├── Docs/                             # how-tos (repo, vault with age, ...)
└── .secrets/                         # cleartext vault sources, not in git
```

Generated at build/run time (not in git): `intended/` (structured configs + EOS configs), `documentation/` (fabric and device docs), `config_backup/`, `anta/avd_catalogs/`, `anta/reports/`.

## Defaults chosen for the open design points

These are still under discussion. The skeleton works with the default in each row, and the alternatives need little change.

| Open point | Default in this skeleton | Alternatives / what changes |
|---|---|---|
| **Where AVD runs** | Engineer laptop or a Linux jump host, inside the **dev container**. The same image can later run in CI. | CI runner (GitHub Actions / GitLab CI) using the same image tag for build and diff on every PR. Deploys still run from a host that can reach the OOB network. AWX/AAP needs an execution environment built from the same versions. |
| **Secrets** | **Ansible Vault**: one file, `group_vars/FABRIC/vault.yml`, referenced as `vault_*` vars. NetBox token is in the shared vault (`vault.netbox.netbox_token`); the NetBox URL is `api_endpoint` in `nb_inventory.yml`. `NETBOX_TOKEN` / `NETBOX_API` env vars override them when set. | CI secrets that inject the vault password. A secrets manager (HashiCorp Vault, 1Password, etc.) through an Ansible lookup plugin replaces the `vault_*` values only. |
| **Directory structure** | Flat, Arista-example style: inventory, group_vars and playbooks at the repo root, one group_vars folder per AVD group. | `inventories/lab` and `inventories/pilot` side by side, each with its own inventory + group_vars and shared playbooks. This is worth doing when lab and hardware need different values (platform, interfaces, IPs). |
| **Static vs dynamic inventory** | **Static** `inventory.yml` for the lab and first builds. `nb_inventory.yml` is ready for phase 2. | NetBox dynamic inventory (phase 4 below). Fabric intent (tenants/VLANs/endpoints) moves to NetBox through the exporter, which writes YAML into Git so PRs show readable diffs (plan option C). |

## Step-by-step PoC guide

### Step 0. Prerequisites

- Docker (Docker Desktop, or Docker Engine on Linux) and VS Code with the **Dev Containers** extension.
- For the lab: a Linux host or VM with Docker and [containerlab](https://containerlab.dev), about 16 to 20 GB RAM free, and the cEOS-lab image from arista.com (Software Downloads, account needed).
- For phase 4: a NetBox 4.x instance and an API token (read-only is enough).

### Step 1. Open the dev container

```bash
git init avd-netbox && cd avd-netbox      # copy this skeleton in, then commit it
code .
# VS Code command palette -> "Dev Containers: Reopen in Container"
```

The first start pulls `registry.gitlab.com/ddella/avd-containers/acme-avd6.5.0-python3.14` and runs `postCreateCommand` (installs `netbox.netbox`, `pynetbox` and `pytz`). Check it:

```bash
ansible-galaxy collection list arista.avd   # -> 6.5.0
python -c "import pyavd; print(pyavd.__version__)"   # -> 6.5.0
ansible-inventory --graph                   # FABRIC ➜ DC1 ➜ SPINES / LEAFS, 8 hosts
```

> `runArgs: --network=host` is set so the container can reach the lab management network on the same Linux host. If your lab or switches are reachable through normal routing, you can remove it.

### Step 2. Bring up the virtual lab (optional, recommended)

On the lab host (not inside the dev container):

```bash
docker import cEOS64-lab-4.36.3M.tar.xz ceos:4.36.3M    # use the EOS version chosen for the pilot
# edit clab/topology.clab.yml if your image tag differs
sudo containerlab deploy -t clab/topology.clab.yml
```

This starts 8 cEOS switches with management IPs `172.16.1.11-12` (spines) and `172.16.1.101-106` (leaves), the same IPs as `inventory.yml`, plus 3 Linux test servers. The switches boot with containerlab's default config plus the lab user `arista/arista` (`init-configs/ceos-base.partial.cfg`), with eAPI enabled.

Cabling matches the AVD defaults in `fabric_variables.yml`:

| Link | Interfaces |
|---|---|
| Spine1 to leaves | spine1 Ethernet1-6 to leaf Ethernet1 (leaf1a, 1b, 2a, 2b, 3a, 3b) |
| Spine2 to leaves | spine2 Ethernet1-6 to leaf Ethernet2 |
| MLAG peer-link | leafXa Ethernet3-4 to leafXb Ethernet3-4 |
| Servers | server1 to leaf1a/1b Ethernet5 (LACP), server2 to leaf2a/2b Ethernet5 (LACP), server3 to leaf3a Ethernet5 (access VLAN 110) |

### Step 3. Build configs and documentation (offline)

```bash
make build  # = ansible-playbook build.yml
```

Review the outputs:

- `intended/configs/<host>.cfg`: the full EOS config per switch.
- `intended/structured_configs/<host>.yml`: AVD's structured data.
- `documentation/fabric/FABRIC-documentation.md` plus topology and P2P CSVs, and `documentation/devices/<host>.md`.

Run the build twice: `git status` should show no changes the second time (plan goal G2). Commit `intended/` and `documentation/` if you want config diffs in pull requests (recommended for the pilot; they are not git-ignored).

### Step 4. Deploy to the lab

```bash
make deploy-check # dry run with diff, nothing is pushed
make deploy       # config replace over eAPI; running configs backed up to config_backup/
```

To start with one switch: `ansible-playbook deploy.yml --check --diff --limit dc1-leaf1a`.

> The deploy is a **full config replace**. The login user (`vault_ansible_user`) is part of the generated config, so Ansible keeps its access. If you change that user, change it in the vault, build, and check the diff before deploying.

### Step 5. Validate

```bash
make validate # = ansible-playbook validate.yml (anta_runner)
```

`anta_runner` builds a per-switch test catalog from the structured configs (interfaces, LLDP neighbors vs. intended cabling, MLAG, BGP underlay/EVPN sessions, loopback reachability, etc.) and adds `anta/user_catalogs/*.yml`. Reports go to `anta/reports/` (Markdown, CSV, JSON). The task fails if any test fails, which is the abort signal in the plan's rollback section.

Data-plane check from the test servers (on the lab host):

```bash
docker exec -it clab-avd-netbox-server1 ping -c3 10.10.110.12  # L2 over VXLAN, server2
docker exec -it clab-avd-netbox-server1 ping -c3 10.10.110.13  # L2 to server3 on leaf3a
docker exec -it clab-avd-netbox-server1 ping -c3 10.10.110.1   # anycast gateway
```

Then try the day-2 scenarios (plan phase 5) in the lab: add a VLAN in `network_services.yml`, build, check, deploy, validate.

Before using `VerifyEOSVersion` in `anta/user_catalogs/pilot_extra_tests.yml`, set the EOS version you chose for the pilot.

### Step 6. NetBox integration (phase 2 of the build-out)

Do this in two steps: inventory first, then intent.

**6a. Model the pilot in NetBox**

What NetBox needs for the pilot:

- Site `dc1`, manufacturer `arista`, platform `eos`, device roles with slugs `spine` and `leaf`, tag `avd-pilot`.
- The 8 devices with **names identical to the AVD node names** (`dc1-spine1` ... `dc1-leaf3b`), primary IPv4 = management IP, tag `avd-pilot`.
- Custom fields (plan section 4.4): `avd_node_id` (Device, integer), `avd_node_group` (Device, text), `avd_vni` (VLAN, integer), `avd_vrf_vni` (VRF, integer).
- Tenant `TENANT_A`, VRFs `PROD` and `DEV` with `avd_vrf_vni`, VLANs 110/120/210/220/3401 on site `dc1` with prefixes assigned to VLAN + VRF (gateway IP with role "anycast", or the first host is used). These are only needed for 6c and are listed there.

The fastest way to load this is NetBox's bulk import: open the object list, click **Import**, paste the CSV, and submit. Import in the order below, because each import refers to objects created by the ones before it. The names, IDs and IPs match the skeleton's lab and group_vars.

**Inventory objects (needed for 6b)**

**1. Sites** (Organization ➜ Sites ➜ Import)
```csv
name,slug,status
DC1,dc1,active
```

You can enter the configuration via API call. POST it to the REST API with a token that has write permission. The `curl` examples use `$NETBOX_API` and `$NETBOX_TOKEN`, so export them first (`source scripts/netbox-env.sh`).

```bash
curl -X POST "$NETBOX_API/api/dcim/sites/" \
  -H "Authorization: Bearer $NETBOX_TOKEN" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json" \
  --cacert certs/root-ca.pem \
  -d '{"name": "DC1", "slug": "dc1", "status": "active"}'
```

> 🚀 See the script `scripts/netbox_seed.py` to populate netbox.  

**2. Manufacturers** (Devices ➜ Manufacturers ➜ Import)
```csv
name,slug
Arista,arista
```

**3. Platforms** (Devices ➜ Platforms ➜ Import)
```csv
name,slug,manufacturer
EOS,eos,Arista
```

**4. Device roles** (Devices ➜ Device Roles ➜ Import)
```csv
name,slug,color
spine,spine,2196f3
leaf,leaf,4caf50
```

**5. Tags** (Customization ➜ Tags ➜ Import)
```csv
name,slug
avd-pilot,avd-pilot
```

**6. Device custom fields** (Customization ➜ Custom Fields ➜ Import)
```csv
name,label,type,object_types,search_weight,filter_logic,weight
avd_node_id,AVD node ID,integer,dcim.device,1000,exact,100
avd_node_group,AVD node group,text,dcim.device,1000,exact,100
```

**7. Device type** (Devices ➜ Device Types ➜ Import). CSV works for the type itself. YAML is only needed if you also want to import interface templates.
```csv
manufacturer,model,slug,u_height
Arista,cEOSLab,ceoslab,1
```

**8. Devices** (Devices ➜ Devices ➜ Import). `cf_avd_node_id` and `cf_avd_node_group` match the `id` and `group` values in `group_vars/SPINES/spines.yml` and `group_vars/LEAFS/leafs.yml`.
```csv
name,role,manufacturer,device_type,platform,site,status,tags,cf_avd_node_id,cf_avd_node_group
dc1-spine1,spine,Arista,cEOSLab,EOS,DC1,active,avd-pilot,1,DC1_SPINE,SN-dc1-spine1
dc1-spine2,spine,Arista,cEOSLab,EOS,DC1,active,avd-pilot,2,DC1_SPINE,SN-dc1-spine2
dc1-leaf1a,leaf,Arista,cEOSLab,EOS,DC1,active,avd-pilot,1,DC1_LEAF1,SN-dc1-leaf1a
dc1-leaf1b,leaf,Arista,cEOSLab,EOS,DC1,active,avd-pilot,2,DC1_LEAF1,SN-dc1-leaf1b
dc1-leaf2a,leaf,Arista,cEOSLab,EOS,DC1,active,avd-pilot,3,DC1_LEAF2,SN-dc1-leaf2a
dc1-leaf2b,leaf,Arista,cEOSLab,EOS,DC1,active,avd-pilot,4,DC1_LEAF2,SN-dc1-leaf2b
dc1-leaf3a,leaf,Arista,cEOSLab,EOS,DC1,active,avd-pilot,5,DC1_LEAF3,SN-dc1-leaf3a
dc1-leaf3b,leaf,Arista,cEOSLab,EOS,DC1,active,avd-pilot,6,DC1_LEAF3,SN-dc1-leaf3b
```

**9. Management interfaces** (Devices ➜ Interfaces ➜ Import)
```csv
device,name,type,mgmt_only
dc1-spine1,Management0,1000base-t,true
dc1-spine2,Management0,1000base-t,true
dc1-leaf1a,Management0,1000base-t,true
dc1-leaf1b,Management0,1000base-t,true
dc1-leaf2a,Management0,1000base-t,true
dc1-leaf2b,Management0,1000base-t,true
dc1-leaf3a,Management0,1000base-t,true
dc1-leaf3b,Management0,1000base-t,true
```

**10. Primary IPs** (IPAM ➜ IP Addresses ➜ Import). `is_primary` sets the device's primary IPv4, which `nb_inventory` uses as `ansible_host`.
```csv
address,status,device,interface,is_primary
172.16.1.11/24,active,dc1-spine1,Management0,true
172.16.1.12/24,active,dc1-spine2,Management0,true
172.16.1.101/24,active,dc1-leaf1a,Management0,true
172.16.1.102/24,active,dc1-leaf1b,Management0,true
172.16.1.103/24,active,dc1-leaf2a,Management0,true
172.16.1.104/24,active,dc1-leaf2b,Management0,true
172.16.1.105/24,active,dc1-leaf3a,Management0,true
172.16.1.106/24,active,dc1-leaf3b,Management0,true
```

For real hardware, use the actual model (for example `7050X3`), `Management1`, and your OOB IPs.

> **These NetBox objects must exist with exactly these slugs before 6b.** `nb_inventory.yml` filters on them. If one is missing, NetBox rejects the query with `Select a valid choice. <slug> is not one of the available choices.` and the inventory is empty.
>
> | Object | Slug | Used by |
> |---|---|---|
> | Site | `dc1` | `device_query_filters: site` |
> | Manufacturer | `arista` | `device_query_filters: manufacturer` |
> | Tag | `avd-pilot` (assigned to the 8 devices) | `device_query_filters: tag` |
> | Device roles | `spine`, `leaf` | `group_by: device_roles` ➜ `inventory_groups.yml` |
>
> The slug is what counts, not the display name (a site named "DC1" usually gets slug `dc1`). Check under Organization ➜ Sites, Devices ➜ Manufacturers, Customization ➜ Tags and Devices ➜ Device Roles. If your NetBox already uses other slugs, change the filters in `nb_inventory.yml` (and the role group names in `inventory_groups.yml`) to match instead.

**6b. Switch the inventory to NetBox**

Set the NetBox URL in `nb_inventory.yml` (`api_endpoint: https://netbox.kloud.lan`) and put the read-only v2 token (`nbt_...`) in the shared vault as `vault.netbox.netbox_token`, then re-encrypt `global_vars/avd-netbox-vault-enc.yml`. No environment variables are needed. Inventory plugins run before Ansible loads any vars, so `nb_inventory.yml` decrypts the vault itself with the `unvault` lookup. Run `make check-env` to confirm that both values resolve.

Put your internal root CA in `certs/root-ca.pem` and build `certs/ca-bundle.pem` (see `certs/README.md`) **before** opening the dev container. `nb_inventory.yml` reads the root through `ca_path`, and `scripts/netbox_export.py` uses `certs/ca-bundle.pem` automatically (or `REQUESTS_CA_BUNDLE` if you set it). NetBox 4.5+ v2 tokens are sent as `Bearer`; `nb_inventory.yml` is already set up for that. Server-side setup is in `README-Netbox-Install.md`.

In `ansible.cfg`, swap the `inventory =` lines:

```ini
inventory = nb_inventory.yml,inventory_groups.yml
```

> The `nb_inventory` plugin needs the Python package `pytz`, which is not in the AVD image. It is in `requirements.txt`, so a rebuilt container has it. In a container created from an older copy of the skeleton, run `pip install --user pytz` once.

Check: `make inventory` (`ansible-inventory --graph`) must show the same tree as before (FABRIC ➜ DC1 ➜ SPINES/LEAFS with 8 hosts). Then `make build` and confirm that `intended/` has **no diff** compared with the static-inventory build. That is the proof that the move to NetBox did not change anything.

> `nb_inventory` may print warnings such as `Found variable using reserved name: serial` or `... reserved name: tags`. They are harmless. NetBox host vars with those names are simply not usable as Ansible variables, and AVD does not use them.

**6c. Generate network services from NetBox**

First load the tenant, VRFs, VLANs and prefixes. They match `group_vars/NETWORK_SERVICES/network_services.yml`, so the exporter output can be compared with the hand-written file. Import in this order.

**1. VLAN and VRF custom fields** (Customization ➜ Custom Fields ➜ Import)
```csv
name,label,type,object_types,search_weight,filter_logic,weight
avd_vrf_vni,AVD VRF VNI,integer,ipam.vrf,1000,exact,100
avd_vni,AVD VNI override,integer,ipam.vlan,1000,exact,100
```

**2. Tenant** (Organization ➜ Tenants ➜ Import)
```csv
name,slug
TENANT_A,tenant-a
```

**3. VRFs** (IPAM ➜ VRFs ➜ Import)
```csv
name,tenant,cf_avd_vrf_vni
PROD,TENANT_A,10
DEV,TENANT_A,20
```

**4. VLANs** (IPAM ➜ VLANs ➜ Import). Leave `avd_vni` empty so the VNI is base + VLAN id (10110, 10120, ...), as in the hand-written file.
```csv
vid,name,site,tenant,status
110,PROD_WEB,DC1,TENANT_A,active
120,PROD_APP,DC1,TENANT_A,active
210,DEV_WEB,DC1,TENANT_A,active
220,DEV_APP,DC1,TENANT_A,active
3401,L2_ONLY_3401,DC1,TENANT_A,active
```

**5. Prefixes** (IPAM ➜ Prefixes ➜ Import). Each prefix turns its VLAN into an SVI in that VRF. VLAN 3401 has no prefix, so it stays L2 only.
```csv
prefix,vrf,tenant,vlan_site,vlan,status
10.10.110.0/24,PROD,TENANT_A,DC1,110,active
10.10.120.0/24,PROD,TENANT_A,DC1,120,active
10.20.210.0/24,DEV,TENANT_A,DC1,210,active
10.20.220.0/24,DEV,TENANT_A,DC1,220,active
```

**6. Anycast gateways** (IPAM ➜ IP Addresses ➜ Import). Optional. Without them, the exporter uses the first IP of each prefix, which here gives the same result.
```csv
address,vrf,role,status
10.10.110.1/24,PROD,anycast,active
10.10.120.1/24,PROD,anycast,active
10.20.210.1/24,DEV,anycast,active
10.20.220.1/24,DEV,anycast,active
```

If an import complains about a column, the column names may differ slightly in your NetBox version. Open the import page's **Field Options** tab to see the exact names.

Then generate the file:

```bash
make inventory                              # should list the 8 hosts
make export-check                           # preview the YAML from NetBox
python scripts/netbox_export.py --site dc1  # write group_vars/NETWORK_SERVICES/network_services.yml
git diff                                    # compare with the hand-written version
make build
```

What to expect in `git diff`: the tenant, VRF, VLAN and SVI values should be the same. The comments are gone, the formatting changes and VRFs are sorted by name (DEV before PROD), because the file is now generated. The starter exporter also does not write the `vtep_diagnostic` blocks yet, so those lines are removed and the diagnostic loopbacks (Loopback10/20) disappear from the configs after `make build`. Add them back in the exporter, or accept the change, before you commit.

`scripts/netbox_export.py` is a **starter**. It covers tenants, VRFs, VLANs and SVIs. Next steps, in order:

1. `connected_endpoints.yml` from NetBox cables (leaf port to server interface, mode, VLANs).
2. Node data (`id`, `bgp_as`, MLAG groups, `mgmt_ip`) from devices and custom fields, so `spines.yml`/`leafs.yml` only keep pools and defaults.
3. A completeness check (every pilot device has role, node id, mgmt IP, cabled uplinks) that runs in CI before the build.

Rule for the team: once a file is generated, it is never edited by hand. The file header says so.

### Step 7. Move to the 8 physical switches

Checklist of what changes from lab to hardware:

- [ ] `platform:` in `spines.yml` / `leafs.yml`: set the real model (e.g. `7050X3`, `7280R3`).
- [ ] Remove `mgmt_interface: Management0` from both files (hardware uses Management1).
- [ ] `default_interfaces` in `fabric_variables.yml`: real uplink/MLAG/downlink ports per platform.
- [ ] `inventory.yml` (or NetBox) and `mgmt_ip`: real OOB IPs. `mgmt_gateway` in `dc1.yml`.
- [ ] DNS/NTP servers in `fabric_variables.yml` (currently placeholders).
- [ ] `vault.yml`: real users, hashes and BGP passwords, then **encrypt** it (below).
- [ ] `ansible_httpapi_validate_certs: true` once the switches have trusted eAPI certificates.
- [ ] Servers in `connected_endpoints.yml` (or NetBox) matching the real cabling.
- [ ] Pair 3 border role (external routing) once open question Q3 is answered.
- [ ] Deploy in a window with console access: `deploy-check` on all, `deploy --limit` one spine, validate, then the rest.

### Optional: deploy through CloudVision

If CloudVision is available (plan assumption A3), uncomment `cv_settings` in `fabric_variables.yml`, put a service-account token in `vault_cv_token`, set `cv_server` in `deploy-cvp.yml`, and run `ansible-playbook deploy-cvp.yml`. As configured, it submits the workspace and creates a change control **without running it**, so the change is reviewed and approved in CloudVision.

## IP, ASN and VLAN plan used in the skeleton

| Item | Value |
|---|---|
| Management (OOB) | 172.16.1.0/24, gateway .1; spines .11-.12, leaves .101-.106 |
| Loopback0 (router-id / EVPN) | 10.255.0.0/27 (spines .1-.2, leaves .3-.8) |
| Loopback1 (VTEP) | 10.255.1.0/27 |
| Underlay P2P /31 | 10.255.255.0/26 |
| MLAG peer / L3 peer | 10.255.1.64/27, 10.255.1.96/27 |
| ASNs | spines 65000; leaf pairs 65101, 65102, 65103 |
| Tenant `TENANT_A`, L2 VNI base 10000 | VRF `PROD` (L3 VNI 10): VLAN 110, 120; VRF `DEV` (L3 VNI 20): VLAN 210, 220; L2-only VLAN 3401 |

All values are placeholders. Replace them with the final pilot plan (plan next step 2).

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| `pytz must be installed to use this plugin` (phase 2) | Run `pip install --user -r requirements.txt` (or rebuild the container). |
| `Select a valid choice. dc1 / arista / avd-pilot is not one of the available choices` (phase 2) | The site, manufacturer or tag slug in `nb_inventory.yml` does not exist in NetBox. Create it (see the note before 6b) or change the filter to your existing slug. |
| `ansible-inventory --graph` shows hosts under `ungrouped` (phase 2) | NetBox role slugs are not `spine`/`leaf`, or the devices are missing the `avd-pilot` tag. |
| eAPI timeouts to the lab | The dev container cannot reach 172.16.1.0/24. Keep `--network=host`, or add a route. |
| `validate.yml` fails before running tests | Run `make build` first. `anta_runner` reads `intended/structured_configs/`. |
| Deploy locks Ansible out | The login user in the vault does not match a user in `aaa_settings`. Use the console, fix the vault, rebuild. |
| Deprecation warnings after an AVD upgrade | Run `make build` and follow the message. AVD 7 will remove keys that are deprecated in 6.x. |
