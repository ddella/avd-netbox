# NetBox Structure Design: Multi-Country Customer

How to model a customer with sites in several countries, several cities per country and several campuses per city in NetBox, so that it works as the source of truth for Arista AVD.

| | |
|---|---|
| **Applies to** | NetBox 4.7.x (see `netbox-docker-install.md`), AVD 6.5 |
| **Related** | `avd-netbox-pilot-plan.md` (section 4.4 mapping), `poc-skeleton/` (`nb_inventory.yml`, `scripts/netbox_seed.py`) |
| **Status** | Draft for review |

---

## 1. Design principles

1. **Geography lives in DCIM objects, not in names alone.** Country, city, campus and building are real NetBox objects, so you can filter, report and group by them. Names repeat the information only to help humans.
2. **One campus = one NetBox Site = one AVD fabric.** This is the unit that AVD builds, deploys and validates.
3. **Slugs are stable keys.** Ansible groups, filters and scripts use slugs. Pick them once and never rename them.
4. **Physical links are Cables; links you rent are Circuits.** NetBox can then trace any path end to end.
5. **Model only what something consumes.** For the pilot that means what AVD, ANTA and the operations team read. Do not model every patch cord on day one.

---

## 2. Geography hierarchy

```
Region (country)            e.g. Canada [ca]
└── Region (city / metro)   e.g. Montreal [ca-mtl]
    └── Site (campus)       e.g. Montreal Campus 1 [ca-mtl-c1]
        └── Location (building)        e.g. Building A [ca-mtl-c1-bla]
            └── Location (floor/room)  e.g. Floor 2 MDF [ca-mtl-c1-bla-f2-mdf]
                └── Rack               e.g. ca-mtl-c1-bla-f2-r01
```

| Customer term | NetBox object | Notes |
|---|---|---|
| Country | **Region** (top level) | Slug = ISO 3166 alpha-2 code: `ca`, `fr`, `de`. |
| City / metro ("location" in the customer's words) | **Region** nested under the country | Slug = `<country>-<city code>`: `ca-mtl`, `fr-par`. Use an IATA or UN/LOCODE city code so it is not invented per person. |
| Campus | **Site** | One Site per campus. Holds the physical and shipping address, GPS coordinates, time zone, tenant and ASNs. |
| Building | **Location** (top level in the site) | NetBox Locations nest, so a building can contain floors. |
| Floor, MDF, IDF, computer room | **Location** nested under the building | Racks and devices attach here. |
| Rack | **Rack** | Belongs to a Location. Use Rack Roles: `network`, `server`, `patching`. |

> **Naming collision:** NetBox has an object called *Location*, but it means building or room, not city. In this design, the customer's "location" (city) is a nested **Region**. Say this explicitly in the customer workshop to avoid confusion.

### 2.1 Site Groups (non-geographic)

Use **Site Groups** for groupings that cut across geography, for example:

- `campus-hq`, `campus-branch`, `datacenter` (site type)
- `wave-1`, `wave-2` (migration waves)

Site Groups also nest. Keep it to one axis (site type) at first.

### 2.2 Tenancy

| Object | Use |
|---|---|
| **Tenant Group** | The customer, if you (as integrator) host several customers in one NetBox. Otherwise skip. |
| **Tenant** | Business unit or network tenant, e.g. `TENANT_A` from the pilot. Assign to Sites, Devices, VRFs, Prefixes and VLANs. |

If the NetBox instance belongs to the customer alone, Tenants map to the AVD `tenants:` in `network_services.yml` (the pilot already does this with `TENANT_A`).

### 2.3 Site fields to fill in

| Field | Example | Why |
|---|---|---|
| Name / Slug | `Montreal Campus 1` / `ca-mtl-c1` | Slug is the AVD fabric key. |
| Region | `Montreal` | Gives country and city. |
| Group | `campus-hq` | Site type. |
| Status | `planned` → `active` | Filters in `nb_inventory.yml`. |
| Tenant | customer or BU | Ownership. |
| Facility | customer's own site code, e.g. `MTL-HQ` | Keeps the customer's legacy ID searchable. |
| Time zone | `America/Toronto` | Change windows, NTP/clock config. |
| Physical / shipping address, lat/long | | RMA shipments, maps. |
| ASNs | `65100` | Optional, see section 6.4. |

---

## 3. Naming conventions

Agree these before anything is created. Hostnames become AVD node names and EOS hostnames, so they must be lowercase, unique, and DNS safe (letters, digits, hyphens).

| Object | Pattern | Example |
|---|---|---|
| Country region | `<cc>` | `ca` |
| City region | `<cc>-<city>` | `ca-mtl` |
| Site (campus) | `<cc>-<city>-c<n>` | `ca-mtl-c1` |
| Location (building) | `<site>-<bldg>` | `ca-mtl-c1-bla` |
| Location (room) | `<building>-<floor>-<room>` | `ca-mtl-c1-bla-f2-mdf` |
| Rack | `<room-short>-r<nn>` | `ca-mtl-c1-bla-f2-r01` |
| Switch | `<site>-<role><n>[a\|b]` | `ca-mtl-c1-spine1`, `ca-mtl-c1-leaf1a` |
| Patch panel | `<rack>-pp<nn>` | `ca-mtl-c1-bla-f2-r01-pp01` |
| Circuit ID | provider's own circuit ID | `BELL-MTL-123456` |
| Cable label | `<site>-<nnnnn>` | `ca-mtl-c1-00042` |

The switch pattern is the pilot pattern (`dc1-spine1`, `dc1-leaf1a`) with the site slug in front. MLAG pairs keep the `a` / `b` suffix, which AVD node groups (`DC1_LEAF1`) already follow. AVD node group names become `<SITE>_LEAF<n>` in upper case with underscores, e.g. `CA_MTL_C1_LEAF1`.

**Pilot impact:** the lab uses site slug `dc1`. Decide before the hardware pilot whether `dc1` becomes the real campus slug (for example `ca-mtl-c1`). Renaming later means changing `inventory.yml`, `group_vars/SPINES|LEAFS`, `nb_inventory.yml`, `inventory_groups.yml` and `scripts/netbox_seed.py`, so do it once, early. See section 9.

---

## 4. Data Center Inventory Management (DCIM)

### 4.1 Manufacturers, device types, platforms

| Object | Value | How |
|---|---|---|
| Manufacturer | `Arista` (`arista`) | Plus every other vendor present (firewalls, routers, patch panels). |
| Device Type | e.g. `DCS-7050SX3-48YC8`, `CCS-720XP-48ZC2` | Import from the community **netbox-community/devicetype-library** with its import script, so every interface, console and power port is pre-built. Do not hand-build Arista types. |
| Module Type | Linecards for modular chassis (7300, 7500R, 7800R) | Also in devicetype-library. |
| Platform | `EOS` (`eos`), manufacturer Arista | Matches the pilot seed script. Add NAPALM/netmiko driver only if you use them. |

For the lab, keep the hand-made `cEOSLab` device type that `netbox_seed.py` creates, and give it the `eos` platform.

### 4.2 Device roles

Roles become Ansible groups through `nb_inventory` (`device_roles_<slug>`) and then AVD node types through `inventory_groups.yml`. Keep role slugs equal to what AVD needs.

| Role slug | AVD node type | Used for |
|---|---|---|
| `spine` | `spine` | Spines (pilot) |
| `leaf` | `l3leaf` | L3 leaves, MLAG pairs (pilot) |
| `border-leaf` | `l3leaf` | Leaves with external routing (pilot pair 3 if Q3 says yes) |
| `l2leaf` | `l2leaf` | Campus access switches under an L3 leaf |
| `core` | `spine` or `l3spine` | Campus core in an L2LS design |
| `router`, `firewall` | (not AVD) | Edge devices, modelled for cabling and IPAM |
| `patch-panel` | (not AVD) | Patching, see section 5.3 |
| `server` | (not AVD, connected endpoint) | Servers on leaf ports |

Rule: only devices with platform `eos` **and** tag `avd-managed` (or `avd-pilot` during the pilot) are pulled into Ansible.

### 4.3 Devices

Each device gets:

| Field | Required | Example |
|---|---|---|
| Name | yes | `ca-mtl-c1-leaf1a` |
| Site, Location, Rack, Position, Face | yes | `ca-mtl-c1`, `ca-mtl-c1-bla-f2-mdf`, `r01`, U40, front |
| Role, Device Type, Platform | yes | `leaf`, `DCS-7050SX3-48YC8`, `eos` |
| Status | yes | `planned` → `staged` → `active` |
| Serial, Asset tag | yes | From the delivery note. Needed for ZTP/RMA. |
| Tenant | optional | |
| Primary IPv4 | yes | Management IP on `Management1` (`Management0` in cEOS) |
| Tags | yes | `avd-pilot` now, `avd-managed` later |
| Custom fields | yes for AVD | `avd_node_id`, `avd_node_group` (already in the seed script) |

**MLAG pairs:** keep the `avd_node_group` custom field, as in the pilot. Do not use NetBox Virtual Chassis for MLAG: MLAG is two independent switches, and Virtual Chassis would merge their interfaces under one device.

### 4.4 Optics and other components

| Need | NetBox object | Recommendation |
|---|---|---|
| Transceivers (SFP, QSFP) | **Inventory Item** with role `optic`, linked to its interface (component) | Serial, part ID (`SFP-10G-SR`) and manufacturer. Simple, works on fixed switches. Can be filled automatically later from `show inventory`. |
| Linecards, supervisors, PSUs, fans in a chassis | **Module** in a **Module Bay** | Comes with the device type. Required for modular chassis, optional for fixed switches. |
| Licences, support contracts | Custom fields on Device, or the Contracts plugin | Out of scope for the pilot. |

Optics are optional for the pilot. Add them once the hardware arrives if the operations team wants serials in NetBox.

---

## 5. Links

### 5.1 Inside a campus: Cables

Every physical connection inside a site is a **Cable** between two interfaces (or between an interface and a front/rear port).

| Link | A side | B side | Notes |
|---|---|---|---|
| Leaf uplink | `ca-mtl-c1-leaf1a` Ethernet49/1 | `ca-mtl-c1-spine1` Ethernet1/1 | AVD can derive `uplink_interfaces` / `uplink_switch_interfaces` from these. |
| MLAG peer-link | `leaf1a` Ethernet55/1-56/1 | `leaf1b` Ethernet55/1-56/1 | Two cables. Ports must match `mlag_interfaces`. |
| Server | leaf port | server interface | Feeds `connected_endpoints`. |
| OOB management | `Management1` | OOB switch port | Optional for the pilot. |

Cable fields to fill: **label** (from section 3), **type** (`smf`, `mmf-om4`, `dac-passive`, `cat6`), **color**, **length**, **status** (`planned` / `connected`). Use status `planned` for cables designed but not patched yet, so NetBox can be the cabling plan for the install team.

### 5.2 Between campuses and cities: Circuits

For links you rent from a carrier (MPLS, DIA, wavelength, leased dark fibre):

| Object | Example |
|---|---|
| **Provider** | `Bell`, `Verizon` |
| **Provider Account** | Customer's account number with that provider |
| **Circuit Type** | `wavelength`, `dark-fibre-leased`, `mpls`, `internet` |
| **Circuit** | CID `BELL-MTL-123456`, commit rate, status, tenant |
| **Circuit Termination A / Z** | A = Site `ca-mtl-c1`, Z = Site `ca-mtl-c2` (or a Provider Network for MPLS/Internet) |
| **Cable** | From the termination to the router or border-leaf interface (or the demarc patch panel) |

Group related circuits with **Circuit Groups** (e.g. `mtl-metro-ring`) and set a priority, so primary and backup paths are visible.

### 5.3 Dark fibre the customer owns

When the customer owns the fibre between buildings or campuses, model it physically instead of as a circuit:

```
leaf1a Eth49/1 ──cable── PP-A front 1 ║ PP-A rear ══ trunk cable ══ PP-B rear ║ PP-B front 1 ──cable── spine1 Eth1/1
                         (building A)                                 (building B)
```

- Each patch panel is a **Device** with role `patch-panel` and a device type that has **Front Ports** mapped to **Rear Ports** (devicetype-library has common panels; otherwise make one per panel model).
- The building-to-building trunk is one **Cable** between rear ports.
- NetBox **cable trace** then shows the full path from `leaf1a` to `spine1` through both panels.

### 5.4 Logical links

- Point-to-point L3 links (underlay /31s, WAN /31s) are **Prefixes** with role `p2p` plus **IP Addresses** on the interfaces. For the AVD fabric itself, AVD allocates these from `uplink_ipv4_pool`, so you only need the pool prefix in NetBox, not every /31.
- Use the **L2VPN** objects only if you need to document EVPN services for non-AVD devices. AVD generates its own.

---

## 6. IPAM

### 6.1 Addressing hierarchy

Allocate by geography, so a prefix tells you where it is.

| Level | Size | Example | NetBox object |
|---|---|---|---|
| Customer | /8 | `10.0.0.0/8` | **Aggregate** (RIR `RFC1918`) |
| Country | /12 | `10.16.0.0/12` (CA), `10.32.0.0/12` (FR) | **Prefix**, status `container`, scope = Region `ca` |
| City | /14 | `10.16.0.0/14` (MTL) | **Prefix**, container, scope = Region `ca-mtl` |
| Campus | /16 | `10.16.0.0/16` (`ca-mtl-c1`) | **Prefix**, container, scope = Site `ca-mtl-c1` |
| Role inside campus | various | see below | **Prefix**, with a **Prefix Role** |

Per-campus split (example for `10.16.0.0/16`):

| Prefix | Role | AVD key |
|---|---|---|
| `10.16.0.0/27` | `loopback` | `loopback_ipv4_pool` |
| `10.16.1.0/27` | `vtep` | `vtep_loopback_ipv4_pool` |
| `10.16.1.64/27` | `mlag-peer` | `mlag_peer_ipv4_pool` |
| `10.16.1.96/27` | `mlag-peer-l3` | `mlag_peer_l3_ipv4_pool` |
| `10.16.255.0/26` | `p2p` | `uplink_ipv4_pool` |
| `10.16.250.0/24` | `management` (VRF `MGMT`) | `mgmt_ip`, `mgmt_gateway` |
| `10.16.16.0/20` | `user-services` (container) | SVI subnets for this campus |

The pilot's lab pools (`10.255.x.x`, `172.16.1.0/24`) can stay as they are in the lab. Use this layout for the real campus.

In NetBox 4.2 and later, Prefixes and VLAN Groups use a **scope** (Region, Site Group, Site or Location) instead of only a Site. Use it as shown above.

### 6.2 VRFs

| VRF | Scope | Notes |
|---|---|---|
| `MGMT` | Global object, used at every site | OOB management. Mark "enforce unique". |
| Tenant VRFs (`PROD`, `DEV`, ...) | Global objects | One NetBox VRF per routing domain, not per site. Custom field `avd_vrf_vni` (already in the seed script). |
| Global table (no VRF) | | Avoid for production data. Use it only for the aggregate and container prefixes. |

Add **Route Targets** to VRFs if you want NetBox to document them. AVD can also derive them from `vrf_vni`.

### 6.3 VLANs

- One **VLAN Group** per Site, scope = Site, with a **VID range** (e.g. `2-3999`). Name: `<site>-vlans`.
- VLAN IDs are unique per campus, not globally. The same VID can mean different things in Montreal and Paris.
- If a VLAN must be stretched across campuses with the same VID and VNI (rare, discouraged), put it in a VLAN Group scoped to the city Region instead.
- Custom field `avd_vni` on VLAN for VNI overrides (already in the seed script). Otherwise AVD uses `mac_vrf_vni_base + VLAN id`.
- Link each VLAN to its Prefix (Prefix → VLAN) and the anycast gateway IP (role `anycast`), as `netbox_seed.py` already does.

### 6.4 ASNs

Use NetBox **ASN Ranges** and **ASNs** (IPAM), private 4-byte or 2-byte:

| Range | Use |
|---|---|
| `65000-65099` | Spines, one ASN per campus |
| `65100-65999` | Leaf pairs |
| `4200000000-4294967294` | If 2-byte private ASNs run out across countries |

Assign the spine ASN to the Site. For leaf pairs, keep the per-node-group ASN in `group_vars` during the pilot (as now), or add the `avd_bgp_asn` custom field from the plan once the exporter writes it.

---

## 7. Sample tree: fictional customer "Northwind Logistics"

Two countries, three cities, four campuses. Only the Montreal campus 1 is the AVD pilot.

```
Tenant: northwind
│
├── Region: Canada [ca]
│   ├── Region: Montreal [ca-mtl]
│   │   ├── Site: Montreal Campus 1 [ca-mtl-c1]        group: campus-hq   ★ AVD pilot fabric
│   │   │   ├── Location: Building A [ca-mtl-c1-bla]
│   │   │   │   ├── Location: Floor 2 MDF [ca-mtl-c1-bla-f2-mdf]
│   │   │   │   │   ├── Rack r01: ca-mtl-c1-spine1, ca-mtl-c1-leaf1a, ca-mtl-c1-leaf1b, pp01
│   │   │   │   │   └── Rack r02: ca-mtl-c1-spine2, ca-mtl-c1-leaf2a, ca-mtl-c1-leaf2b, pp01
│   │   │   │   └── Location: Floor 1 IDF [ca-mtl-c1-bla-f1-idf]
│   │   │   └── Location: Building B [ca-mtl-c1-blb]
│   │   │       └── Location: Floor 0 MDF [ca-mtl-c1-blb-f0-mdf]
│   │   │           └── Rack r01: ca-mtl-c1-leaf3a, ca-mtl-c1-leaf3b, pp01
│   │   │                         (owned dark fibre bla-f2-r01-pp01 ⇄ blb-f0-r01-pp01)
│   │   └── Site: Montreal Campus 2 [ca-mtl-c2]        group: campus-branch
│   └── Region: Toronto [ca-yyz]
│       └── Site: Toronto Campus 1 [ca-yyz-c1]          group: campus-branch
└── Region: France [fr]
    └── Region: Paris [fr-par]
        └── Site: Paris Campus 1 [fr-par-c1]            group: campus-hq

Circuits
├── BELL-MTL-123456   wavelength   ca-mtl-c1 ⇄ ca-mtl-c2      group: mtl-metro
├── BELL-MTL-123457   wavelength   ca-mtl-c1 ⇄ ca-mtl-c2      group: mtl-metro (backup)
├── ROGERS-ON-998877  mpls         ca-yyz-c1 → provider network "Rogers MPLS"
└── ORANGE-FR-445566  mpls         fr-par-c1 → provider network "Orange MPLS"

IPAM
├── Aggregate 10.0.0.0/8 (RFC1918)
│   ├── 10.16.0.0/12  container  scope: Region ca
│   │   ├── 10.16.0.0/14  container  scope: Region ca-mtl
│   │   │   ├── 10.16.0.0/16  container  scope: Site ca-mtl-c1   (pilot pools, section 6.1)
│   │   │   └── 10.17.0.0/16  container  scope: Site ca-mtl-c2
│   │   └── 10.20.0.0/14  container  scope: Region ca-yyz
│   └── 10.32.0.0/12  container  scope: Region fr
├── VRFs: MGMT, PROD, DEV
├── VLAN Groups: ca-mtl-c1-vlans, ca-mtl-c2-vlans, ca-yyz-c1-vlans, fr-par-c1-vlans
└── ASNs: 65000 (ca-mtl-c1 spines), 65101-65103 (ca-mtl-c1 leaf pairs)
```

---

## 8. Mapping to AVD

### 8.1 Fabric boundaries

| NetBox | AVD / Ansible group | Notes |
|---|---|---|
| (all AVD sites) | `FABRIC` | `fabric_name`, fabric-wide settings |
| Site `ca-mtl-c1` | `DC1` in the pilot; `CA_MTL_C1` later | One Site = one AVD fabric (or one DC inside a fabric). Site-level settings (`mgmt_gateway`, DNS) |
| Region `ca`, `fr` | `regions_ca`, `regions_fr` | Country-level settings: NTP, DNS, banners, time zone, local AAA servers |
| Role `spine` / `leaf` | `SPINES` / `LEAFS` via `device_roles_spine` / `device_roles_leaf` | Node types |
| Tag `avd-pilot` / `avd-managed` | filter | What Ansible manages |

If several campuses in the same city should be **one** EVPN fabric (shared spines, stretched services), put them under a Site Group per fabric and group by that instead. Default to one fabric per campus: smaller blast radius, simpler rollback.

### 8.2 `nb_inventory.yml` once there is more than one site

The pilot file filters on `site: dc1` and groups by `device_roles`. For a multi-site rollout:

```yaml
plugin: netbox.netbox.nb_inventory
# token, validate_certs, ca_path: unchanged from the pilot file

device_query_filters:
  - platform: eos
  - tag: avd-managed
  - status: active
  - status: staged

group_by:
  - sites          # sites_ca-mtl-c1, sites_fr-par-c1 ...
  - regions        # regions_ca, regions_ca-mtl ...
  - device_roles   # device_roles_spine, device_roles_leaf ...
```

`inventory_groups.yml` then maps each `sites_<slug>` group to its AVD fabric group, the same way it maps `device_roles_spine` to `SPINES` today. Check the exact group names with `ansible-inventory --graph` after the change.

> Ansible flags hyphens in group names as invalid characters (a warning, or a conversion to `_`, depending on the `TRANSFORM_INVALID_GROUP_CHARS` setting). Check the graph output and use the names it actually produces in `inventory_groups.yml`.

### 8.3 What stays in Git

Same rule as the pilot plan, section 4.1: NetBox holds inventory, cabling, IPAM, VLANs, VRFs and per-device IDs. Git `group_vars` keep fabric design settings that NetBox does not model well (BGP timers, `default_interfaces`, platform settings, AAA). Country-level settings can move to NetBox **Config Contexts** assigned to Regions later, if you want them in NetBox.

---

## 9. Rollout steps

| Step | Who | Output |
|---|---|---|
| 1. Agree naming (section 3) and the region/city/campus list with the customer | Network architect + customer | Signed-off naming table |
| 2. Create Regions, Site Groups, Tenants, Sites, Locations | NetBox admin (CSV import or script) | Geography in NetBox |
| 3. Import Arista device types from devicetype-library; create Platform, Roles, Tags, Custom Fields | NetBox admin | Ready for devices |
| 4. Create Aggregate, container Prefixes, VRFs, VLAN Groups, ASN Ranges | NetBox admin | IPAM skeleton |
| 5. Pilot site: create the 8 switches, racks, cables, management IPs | Pilot team (`netbox_seed.py`, extended) | Pilot site complete |
| 6. Switch `nb_inventory.yml` to the real site slug and check `ansible-inventory --graph` | Pilot team | Same tree as `inventory.yml` |
| 7. Other sites: import from the customer's existing inventory (spreadsheets, CMDB, `show inventory`/LLDP via a discovery tool) | Later phase | All sites |

**Before step 5, decide:** keep `dc1` as the pilot slug, or rename to the real campus slug now. Recommendation: rename now, because every later file will use the real name and the lab is cheap to re-seed. That means updating `SITE`, `DEVICES` and VLAN/node-group names in `scripts/netbox_seed.py`, plus the matching `group_vars` and inventory files.

---

## 10. Open questions for the customer

1. Full list of countries, cities and campuses, with addresses. Does the customer already use site codes (keep them in the Site **Facility** field)?
2. Is any campus a data centre rather than an office campus? That changes the AVD design (L3LS EVPN vs L2LS campus) and the roles used.
3. Which inter-campus links are carrier circuits and which are owned fibre?
4. Existing IP plan: does it already follow geography, or do we document it as is and only use the new layout for new sites?
5. Should VLAN IDs be harmonised across campuses (same VID = same purpose everywhere), even though NetBox scopes them per site?
6. Who owns NetBox data entry per country after the pilot?
