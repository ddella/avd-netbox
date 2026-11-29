#!/usr/bin/env bash
# Sign every CSR in pki/csr/ with the intermediate CA in pki/, write pki/signed/<host>.crt.
# Step 2 of playbooks/eapi-cert.yml (step 1: CSRs, step 3: --tags import).
#
# Usage:  scripts/sign-csrs.sh            # sign new or changed CSRs, skip the rest
#         scripts/sign-csrs.sh --force    # re-sign everything
#         DAYS=365 scripts/sign-csrs.sh
#
# What the certificates get, whatever the CSR asks for:
#   basicConstraints=CA:FALSE, keyUsage=digitalSignature, extendedKeyUsage=serverAuth
#   + the subjectAltName from the CSR (IP + DNS names). A CSR cannot make itself a CA.
#
# ⚠️ pki/int-ca.key is your CA private key: keep it out of git (it is in .gitignore), chmod 600.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CSR_DIR="${CSR_DIR:-$REPO_DIR/pki/csr}"
OUT_DIR="${OUT_DIR:-$REPO_DIR/pki/signed}"
CA_CERT="${CA_CERT:-$REPO_DIR/pki/int-ca.crt}"
CA_KEY="${CA_KEY:-$REPO_DIR/pki/int-ca.key}"
ROOT_CA="${ROOT_CA:-$REPO_DIR/certs/root-ca.crt}"   # only used to verify the result
DAYS="${DAYS:-397}"                                  # max lifetime browsers accept for server certs
FORCE=false
[[ "${1:-}" == "--force" ]] && FORCE=true

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
die()   { red "ERROR: $*" >&2; exit 1; }

# --- Pre-checks ---------------------------------------------------------------
command -v openssl >/dev/null || die "openssl not found"
[[ -r "$CA_CERT" ]] || die "CA certificate not found: $CA_CERT"
[[ -r "$CA_KEY"  ]] || die "CA key not found: $CA_KEY"
[[ -r "$ROOT_CA" ]] || die "root CA not found: $ROOT_CA"
[[ "$(openssl x509 -in "$CA_CERT" -noout -pubkey)" == "$(openssl pkey -in "$CA_KEY" -pubout)" ]] \
  || die "$CA_KEY does not match $CA_CERT"
openssl verify -CAfile "$ROOT_CA" "$CA_CERT" >/dev/null || die "$CA_CERT is not signed by $ROOT_CA"
openssl x509 -in "$CA_CERT" -noout -checkend $((DAYS * 86400)) >/dev/null \
  || red "WARNING: the CA expires before the certificates would ($DAYS days): they will be cut short"
if [[ "$(stat -c '%a' "$CA_KEY")" != "600" && "$(stat -c '%a' "$CA_KEY")" != "400" ]]; then
  red "WARNING: $CA_KEY is mode $(stat -c '%a' "$CA_KEY"). Fix with: chmod 600 $CA_KEY"
fi

shopt -s nullglob
csrs=("$CSR_DIR"/*.csr)
(( ${#csrs[@]} > 0 )) || die "no CSR in $CSR_DIR (run: ansible-playbook playbooks/eapi-cert.yml)"
mkdir -p "$OUT_DIR"

# Extensions forced on every certificate. The CSR's SAN is added by -copy_extensions copy,
# but it cannot override these (extensions already set are not copied).
extfile="$(mktemp)"
trap 'rm -f "$extfile"' EXIT
cat > "$extfile" <<'EOF'
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
EOF

signed=0 skipped=0 failed=0
for csr in "${csrs[@]}"; do
  host="$(basename "$csr" .csr)"
  crt="$OUT_DIR/$host.crt"

  if ! openssl req -in "$csr" -noout -verify >/dev/null 2>&1; then
    red "✗ $host: invalid CSR (bad signature or format)"; failed=$((failed + 1)); continue
  fi
  san="$(openssl req -in "$csr" -noout -text | { grep -A1 'Subject Alternative Name' || true; } | tail -1 | sed 's/^ *//')"
  if [[ "$san" != *"IP Address:"* ]]; then
    red "✗ $host: CSR has no IP in its SAN (Ansible connects by IP)"; failed=$((failed + 1)); continue
  fi

  # Skip if already signed for the same key and still valid for 30 days
  if ! $FORCE && [[ -f "$crt" ]] \
     && [[ "$(openssl x509 -in "$crt" -noout -pubkey)" == "$(openssl req -in "$csr" -noout -pubkey)" ]] \
     && openssl x509 -in "$crt" -noout -checkend $((30 * 86400)) >/dev/null; then
    echo "= $host: already signed for this key, skipped (--force to re-sign)"; skipped=$((skipped + 1)); continue
  fi

  if openssl x509 -req -in "$csr" -CA "$CA_CERT" -CAkey "$CA_KEY" \
       -set_serial "0x$(openssl rand -hex 16)" -days "$DAYS" -sha256 \
       -copy_extensions copy -extfile "$extfile" -out "$crt.tmp" 2>/dev/null \
     && openssl verify -CAfile "$ROOT_CA" -untrusted "$CA_CERT" "$crt.tmp" >/dev/null; then
    mv "$crt.tmp" "$crt"; chmod 644 "$crt"
    green "✓ $host: $(openssl x509 -in "$crt" -noout -enddate | sed 's/notAfter=/valid until /') | $san"
    signed=$((signed + 1))
  else
    rm -f "$crt.tmp"; red "✗ $host: signing failed"; failed=$((failed + 1))
  fi
done

echo
echo "$signed signed, $skipped skipped, $failed failed -> $OUT_DIR"
(( failed == 0 )) || exit 1
(( signed == 0 )) || echo "Next: ansible-playbook playbooks/eapi-cert.yml --tags import"
