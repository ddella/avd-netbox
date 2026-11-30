"""NetBox URL + token for the helper scripts, without exported variables.

Order of precedence (first match wins):
    URL:   NETBOX_API env var  ->  api_endpoint in nb_inventory.yml
    Token: NETBOX_TOKEN env var ->  vault.netbox.netbox_token in the shared vault
        (decrypted with `ansible-vault view`, so it uses vault_identity_list from ansible.cfg)

Env vars still win, e.g. to pass a write token to netbox_seed.py for one run.
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

import yaml

REPO = Path(__file__).resolve().parent.parent
NB_INVENTORY = REPO / "nb_inventory.yml"
SHARED_VAULT = REPO / "global_vars" / "avd-netbox-vault-enc.yml"


def _url() -> str | None:
    if os.environ.get("NETBOX_API"):
        return os.environ["NETBOX_API"]
    if NB_INVENTORY.is_file():
        return (yaml.safe_load(NB_INVENTORY.read_text()) or {}).get("api_endpoint")
    return None


def _token() -> str | None:
    if os.environ.get("NETBOX_TOKEN"):
        return os.environ["NETBOX_TOKEN"]
    if not SHARED_VAULT.is_file():
        return None
    # Run from the repo root so ansible.cfg (vault_identity_list) is picked up.
    res = subprocess.run(
        ["ansible-vault", "view", str(SHARED_VAULT)],
        cwd=REPO, capture_output=True, text=True,
    )
    if res.returncode != 0:
        sys.exit(f"Cannot decrypt {SHARED_VAULT.relative_to(REPO)}: {res.stderr.strip()}")
    data = yaml.safe_load(res.stdout) or {}
    return ((data.get("vault") or {}).get("netbox") or {}).get("netbox_token")


def get_credentials() -> tuple[str, str]:
    url, token = _url(), _token()
    if not url:
        sys.exit("NetBox URL not found: set api_endpoint in nb_inventory.yml (or NETBOX_API)")
    if not token:
        sys.exit("NetBox token not found: add vault.netbox.netbox_token to the shared vault (or set NETBOX_TOKEN)")
    return url, token


if __name__ == "__main__":
    # `make check-env`: prove both values resolve, never print the token.
    u, t = get_credentials()
    print(f"NetBox: {u}  token: {t[:15]}... ({len(t)} chars)")
