#!/usr/bin/env bash
# scripts/vault-encrypt.sh — re-encrypt an Ansible Vault from its cleartext source in .secrets/
#
# Usage:  scripts/vault-encrypt.sh [global|personal|all] [--force]
#         make vault-encrypt [VAULT=global|personal|all]          (default: all)
#
#   global    .secrets/avd-netbox-vault.yml          -> global_vars/avd-netbox-vault-enc.yml           (id avd-netbox)
#   personal  .secrets/avd-netbox-vault-personal.yml -> global_vars/avd-netbox-vault-personal-enc.yml  (id avd-netbox-personal)
#
# The vault password comes from vault_identity_list in ansible.cfg (scripts/vault_wrapper-client.sh
# + your age/SSH key), exactly like the manual 'ansible-vault encrypt --encrypt-vault-id ...'.
#
# Safety checks, in order:
#   1. The source is valid YAML, has no duplicate keys (ansible.cfg: duplicate_dict_key = error)
#      and has a top-level 'vault:' key.
#   2. Unchanged source -> nothing written. Vault encryption is salted, so re-encrypting identical
#      content would still produce a git diff. --force re-encrypts anyway (e.g. after a password change).
#   3. Encrypts to a temp file, decrypts it back and compares with the source, and only then
#      replaces the target (mode 600). A failed run never leaves a broken or half-written vault.
# Cleartext is never written outside .secrets/.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO"   # ansible.cfg and the wrapper's .secrets/ paths are relative to the repo root

declare -A SRC=(  [global]=".secrets/avd-netbox-vault.yml"
                  [personal]=".secrets/avd-netbox-vault-personal.yml" )
declare -A DST=(  [global]="global_vars/avd-netbox-vault-enc.yml"
                  [personal]="global_vars/avd-netbox-vault-personal-enc.yml" )
declare -A VID=(  [global]="avd-netbox"
                  [personal]="avd-netbox-personal" )

usage() { sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

TARGET="all"; FORCE=0
for arg in "$@"; do
  case "$arg" in
    global|personal|all) TARGET="$arg" ;;
    --force|-f)          FORCE=1 ;;
    -h|--help)           usage 0 ;;
    *) echo "Unknown argument: $arg" >&2; usage 1 ;;
  esac
done
[[ "$TARGET" == all ]] && NAMES=(global personal) || NAMES=("$TARGET")

validate_yaml() {  # $1 = cleartext file
  python3 - "$1" <<'PY'
import sys, yaml

class NoDupLoader(yaml.SafeLoader):
    pass

def no_dups(loader, node, deep=False):
    seen = set()
    for key_node, _ in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in seen:
            raise yaml.constructor.ConstructorError(
                None, None, f"duplicate key '{key}'", key_node.start_mark)
        seen.add(key)
    return loader.construct_mapping(node, deep)

NoDupLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, no_dups)
path = sys.argv[1]
try:
    with open(path) as f:
        data = yaml.load(f, Loader=NoDupLoader)
except yaml.YAMLError as e:
    sys.exit(f"invalid YAML in {path}:\n{e}")
if not isinstance(data, dict) or not isinstance(data.get("vault"), dict):
    sys.exit(f"{path}: no top-level 'vault:' mapping (playbooks and nb_inventory.yml read vault.*)")
PY
}

encrypt_one() {
  local name="$1" src="${SRC[$1]}" dst="${DST[$1]}" vid="${VID[$1]}"
  echo "🔐 ${name}: ${src} -> ${dst} (vault id ${vid})"

  [[ -f "$src" ]] || { echo "   ❌ source not found: $src" >&2; return 1; }
  if head -1 "$src" | grep -q '^\$ANSIBLE_VAULT'; then
    echo "   ❌ $src is already encrypted: it must be the CLEARTEXT source" >&2; return 1
  fi
  validate_yaml "$src" || return 1

  if [[ -f "$dst" && $FORCE -eq 0 ]]; then
    if cmp -s "$src" <(ansible-vault view "$dst" 2>/dev/null); then
      echo "   ✅ already up to date, nothing written (use --force to re-encrypt anyway)"
      return 0
    fi
  fi

  local tmp
  tmp="$(mktemp "${dst}.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -f '$tmp'" RETURN
  ansible-vault encrypt "$src" --encrypt-vault-id "$vid" --output - > "$tmp"

  if ! head -1 "$tmp" | grep -q "^\$ANSIBLE_VAULT;1\.2;AES256;${vid}\$"; then
    echo "   ❌ unexpected vault header in output, target NOT replaced" >&2; return 1
  fi
  if ! cmp -s "$src" <(ansible-vault view "$tmp"); then
    echo "   ❌ round-trip check failed (decrypted != source), target NOT replaced" >&2; return 1
  fi

  chmod 600 "$tmp"
  mv -f "$tmp" "$dst"
  echo "   ✅ encrypted and verified"
}

rc=0
for n in "${NAMES[@]}"; do
  encrypt_one "$n" || rc=1
done
exit $rc
