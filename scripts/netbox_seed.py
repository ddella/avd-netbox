#!/usr/bin/env python3
"""Seed NetBox with the pilot objects from README section 6, through the API.

Creates, or updates when the values differ, the same objects as the README CSV
imports, with the same values:

  6a/6b (inventory): site, manufacturer, platform, device roles, tag, device
                    custom fields, device type, 8 devices, management
                    interfaces, management IPs and primary IPv4.
  6c (services):     VRF/VLAN custom fields, tenant, VRFs, VLANs, prefixes,
                    anycast gateway IPs.

Idempotent: every object is looked up by slug or name (or a natural key such as
device + interface name) and created only if it is missing. Running it twice
changes nothing the second time. It never deletes anything.

Needs a NetBox token with WRITE permission (the read-only token used by
nb_inventory.yml and netbox_export.py is not enough). The URL and token come
from scripts/nb_creds.py like netbox_export.py, so pass a write token with
NETBOX_TOKEN, which overrides the vault token. Also needs certs/ca-bundle.pem
(or REQUESTS_CA_BUNDLE) for the internal CA.

Usage (inside the dev container):
  python scripts/netbox_seed.py --dry-run     # show what would change, write nothing
  python scripts/netbox_seed.py               # create / update
  python scripts/netbox_seed.py --only inventory   # just the 6a/6b objects

The values below are the lab values. For the hardware pilot, change DEVICE_TYPE,
MGMT_INTERFACE and the management IPs (see README step 7).
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

import pynetbox
from pynetbox.core.response import Record

from nb_creds import get_credentials

REPO_ROOT = Path(__file__).resolve().parent.parent
CA_BUNDLE = REPO_ROOT / "certs" / "ca-bundle.crt"  # public CAs + internal root (see certs/README.md)

# ---------------------------------------------------------------------------
# Data: keep in sync with README section 6 and the group_vars.
# ---------------------------------------------------------------------------
SITE = {"name": "DC1", "slug": "dc1", "status": "active"}
MANUFACTURER = {"name": "Arista", "slug": "arista"}
PLATFORM = {"name": "EOS", "slug": "eos"}
ROLES = [
    {"name": "spine", "slug": "spine", "color": "2196f3"},
    {"name": "leaf", "slug": "leaf", "color": "4caf50"},
]
TAG = {"name": "avd-pilot", "slug": "avd-pilot"}
DEVICE_TYPE = {"model": "cEOSLab", "slug": "ceoslab", "u_height": 1}
MGMT_INTERFACE = "Management0"  # Management1 on hardware

CF_COMMON = {"search_weight": 1000, "filter_logic": "exact", "weight": 100}
DEVICE_CUSTOM_FIELDS = [
    {"name": "avd_node_id", "label": "AVD node ID", "type": "integer", "object_types": ["dcim.device"]},
    {"name": "avd_node_group", "label": "AVD node group", "type": "text", "object_types": ["dcim.device"]},
]
SERVICE_CUSTOM_FIELDS = [
    {"name": "avd_vrf_vni", "label": "AVD VRF VNI", "type": "integer", "object_types": ["ipam.vrf"]},
    {"name": "avd_vni", "label": "AVD VNI override", "type": "integer", "object_types": ["ipam.vlan"]},
]

# name, role, avd_node_id, avd_node_group, management IP, serial
# Lab serials match SERIALNUMBER in clab/init-configs/<name>/ceos-config.
# For hardware, use the serial from "show version".
DEVICES = [
    ("dc1-spine1", "spine", 1, "DC1_SPINE", "172.31.255.11/24", "SN-dc1-spine1"),
    ("dc1-spine2", "spine", 2, "DC1_SPINE", "172.31.255.12/24", "SN-dc1-spine2"),
    ("dc1-leaf1a", "leaf", 1, "DC1_LEAF1", "172.31.255.21/24", "SN-dc1-leaf1a"),
    ("dc1-leaf1b", "leaf", 2, "DC1_LEAF1", "172.31.255.22/24", "SN-dc1-leaf1b"),
    ("dc1-leaf2a", "leaf", 3, "DC1_LEAF2", "172.31.255.23/24", "SN-dc1-leaf2a"),
    ("dc1-leaf2b", "leaf", 4, "DC1_LEAF2", "172.31.255.24/24", "SN-dc1-leaf2b"),
    ("dc1-leaf3a", "leaf", 5, "DC1_LEAF3", "172.31.255.25/24", "SN-dc1-leaf3a"),
    ("dc1-leaf3b", "leaf", 6, "DC1_LEAF3", "172.31.255.26/24", "SN-dc1-leaf3b"),
]

TENANT = {"name": "TENANT_A", "slug": "tenant-a"}
VRFS = [("PROD", 10), ("DEV", 20)]
# vid, name, vrf (None = L2 only), prefix, anycast gateway
VLANS = [
    (110, "PROD_WEB", "PROD", "10.10.110.0/24", "10.10.110.1/24"),
    (120, "PROD_APP", "PROD", "10.10.120.0/24", "10.10.120.1/24"),
    (210, "DEV_WEB", "DEV", "10.20.210.0/24", "10.20.210.1/24"),
    (220, "DEV_APP", "DEV", "10.20.220.0/24", "10.20.220.1/24"),
    (3401, "L2_ONLY_3401", None, None, None),
]


# ---------------------------------------------------------------------------
# Generic get-or-create-or-update
# ---------------------------------------------------------------------------
class Planned:
    """Stand-in for an object that would be created in --dry-run mode."""

    id = None

    def __init__(self, label: str):
        self.label = label


class Seeder:
    def __init__(self, nb: pynetbox.api, dry_run: bool):
        self.nb = nb
        self.dry_run = dry_run
        self.counts = {"created": 0, "updated": 0, "unchanged": 0}

    @staticmethod
    def _current(rec: Record, key: str):
        """Return a record's field in the same shape as the values we send."""
        v = getattr(rec, key, None)
        if isinstance(v, dict):
            return v.get("value", v.get("id"))
        if isinstance(v, Record):
            # Choice fields (status, type, role...) come back as objects with .value
            return v.value if hasattr(v, "value") else v.id
        if isinstance(v, list):
            return sorted(
                x.id if isinstance(x, Record) else x.get("id") if isinstance(x, dict) else x for x in v
            )
        return v

    def _diff(self, rec: Record, data: dict) -> dict:
        changes = {}
        for key, want in data.items():
            if key == "custom_fields":
                have = rec.custom_fields or {}
                cf = {k: v for k, v in want.items() if have.get(k) != v}
                if cf:
                    changes["custom_fields"] = cf
                continue
            have = self._current(rec, key)
            cmp_want = sorted(want) if isinstance(want, list) else want
            if have != cmp_want:
                changes[key] = want
        return changes

    def ensure(self, endpoint, label: str, lookup: dict, data: dict):
        """Get the object matching `lookup`, create it if missing, update fields that differ."""
        found = None
        if all(v is not None for v in lookup.values()):  # None = parent only planned (dry run)
            matches = list(endpoint.filter(**lookup))
            if len(matches) > 1:
                print(f"  ! {label}: {len(matches)} matches for {lookup}, using the first")
            found = matches[0] if matches else None

        if found is None:
            self.counts["created"] += 1
            print(f"  + create {label}")
            if self.dry_run:
                return Planned(label)
            return endpoint.create(data)

        changes = self._diff(found, data)
        if not changes:
            self.counts["unchanged"] += 1
            print(f"  = ok     {label}")
            return found
        self.counts["updated"] += 1
        print(f"  ~ update {label}: {', '.join(sorted(changes))}")
        if not self.dry_run:
            found.update(changes)
        return found


# ---------------------------------------------------------------------------
# Seeding steps
# ---------------------------------------------------------------------------
def seed_custom_fields(s: Seeder, fields: list[dict]) -> None:
    for cf in fields:
        s.ensure(s.nb.extras.custom_fields, f"custom field {cf['name']}", {"name": cf["name"]}, {**cf, **CF_COMMON})


def seed_inventory(s: Seeder) -> dict:
    nb = s.nb
    print("6a/6b: inventory objects")
    site = s.ensure(nb.dcim.sites, f"site {SITE['slug']}", {"slug": SITE["slug"]}, SITE)
    mfr = s.ensure(nb.dcim.manufacturers, f"manufacturer {MANUFACTURER['slug']}", {"slug": MANUFACTURER["slug"]}, MANUFACTURER)
    platform = s.ensure(
        nb.dcim.platforms, f"platform {PLATFORM['slug']}", {"slug": PLATFORM["slug"]}, {**PLATFORM, "manufacturer": mfr.id}
    )
    roles = {r["slug"]: s.ensure(nb.dcim.device_roles, f"device role {r['slug']}", {"slug": r["slug"]}, r) for r in ROLES}
    tag = s.ensure(nb.extras.tags, f"tag {TAG['slug']}", {"slug": TAG["slug"]}, TAG)
    seed_custom_fields(s, DEVICE_CUSTOM_FIELDS)
    dtype = s.ensure(
        nb.dcim.device_types,
        f"device type {DEVICE_TYPE['slug']}",
        {"slug": DEVICE_TYPE["slug"]},
        {**DEVICE_TYPE, "manufacturer": mfr.id},
    )

    for name, role, node_id, node_group, mgmt_ip, serial in DEVICES:
        dev = s.ensure(
            nb.dcim.devices,
            f"device {name}",
            {"name": name, "site_id": site.id},
            {
                "name": name,
                "role": roles[role].id,
                "device_type": dtype.id,
                "platform": platform.id,
                "site": site.id,
                "serial": serial,
                "status": "active",
                "tags": [tag.id] if tag.id is not None else [],
                "custom_fields": {"avd_node_id": node_id, "avd_node_group": node_group},
            },
        )
        intf = s.ensure(
            nb.dcim.interfaces,
            f"interface {name} {MGMT_INTERFACE}",
            {"device_id": dev.id, "name": MGMT_INTERFACE},
            {"device": dev.id, "name": MGMT_INTERFACE, "type": "1000base-t", "mgmt_only": True},
        )
        ip = s.ensure(
            nb.ipam.ip_addresses,
            f"IP {mgmt_ip} on {name}",
            {"address": mgmt_ip, "vrf_id": "null"},
            {
                "address": mgmt_ip,
                "status": "active",
                "assigned_object_type": "dcim.interface",
                "assigned_object_id": intf.id,
            },
        )
        if isinstance(dev, Planned) or isinstance(ip, Planned):
            print(f"  + set    primary IPv4 of {name} -> {mgmt_ip}")
        elif s._current(dev, "primary_ip4") != ip.id:
            print(f"  ~ update primary IPv4 of {name} -> {mgmt_ip}")
            s.counts["updated"] += 1
            if not s.dry_run:
                dev.update({"primary_ip4": ip.id})
    return {"site": site}


def seed_services(s: Seeder, site) -> None:
    nb = s.nb
    print("6c: network services objects")
    seed_custom_fields(s, SERVICE_CUSTOM_FIELDS)
    tenant = s.ensure(nb.tenancy.tenants, f"tenant {TENANT['name']}", {"slug": TENANT["slug"]}, TENANT)

    vrfs = {}
    for name, vni in VRFS:
        vrfs[name] = s.ensure(
            nb.ipam.vrfs,
            f"VRF {name}",
            {"name": name},
            {"name": name, "tenant": tenant.id, "custom_fields": {"avd_vrf_vni": vni}},
        )

    for vid, name, vrf, prefix, gateway in VLANS:
        vlan = s.ensure(
            nb.ipam.vlans,
            f"VLAN {vid} {name}",
            {"vid": vid, "site_id": site.id},
            {"vid": vid, "name": name, "site": site.id, "tenant": tenant.id, "status": "active"},
        )
        if vrf is None:
            continue  # L2 only: no prefix, no SVI
        vrf_id = vrfs[vrf].id
        s.ensure(
            nb.ipam.prefixes,
            f"prefix {prefix} ({vrf})",
            {"prefix": prefix, "vrf_id": vrf_id},
            {"prefix": prefix, "vrf": vrf_id, "tenant": tenant.id, "vlan": vlan.id, "status": "active"},
        )
        s.ensure(
            nb.ipam.ip_addresses,
            f"anycast IP {gateway} ({vrf})",
            {"address": gateway, "vrf_id": vrf_id},
            {"address": gateway, "vrf": vrf_id, "role": "anycast", "status": "active"},
        )


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dry-run", action="store_true", help="show what would be created/updated, change nothing")
    ap.add_argument("--only", choices=["inventory", "services"], help="seed only the 6a/6b or the 6c objects")
    args = ap.parse_args()

    url, token = get_credentials()  # env vars, else nb_inventory.yml + shared vault
    # pynetbox >= 7.6 detects v2 tokens (nbt_...) and sends "Bearer" automatically.
    nb = pynetbox.api(url, token=token)
    # Trust the internal CA: REQUESTS_CA_BUNDLE wins if set, else certs/ca-bundle.pem if present.
    if not os.environ.get("REQUESTS_CA_BUNDLE") and CA_BUNDLE.is_file():
        nb.http_session.verify = str(CA_BUNDLE)

    s = Seeder(nb, args.dry_run)
    if args.dry_run:
        print("DRY RUN: nothing is written to NetBox\n")
    try:
        if args.only in (None, "inventory"):
            site = seed_inventory(s)["site"]
        else:
            site = nb.dcim.sites.get(slug=SITE["slug"])
            if site is None:
                sys.exit(f"Site '{SITE['slug']}' not found: run with --only inventory first")
        if args.only in (None, "services"):
            seed_services(s, site)
    except pynetbox.RequestError as e:
        sys.exit(f"NetBox refused a request: {e.error}")

    c = s.counts
    verb = "would be " if args.dry_run else ""
    print(f"\n{c['created']} {verb}created, {c['updated']} {verb}updated, {c['unchanged']} unchanged")


if __name__ == "__main__":
    main()
