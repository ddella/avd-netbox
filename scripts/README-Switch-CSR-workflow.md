# Switch CSR workflow

The Ansible playbook [playbooks/eapi-cert.yml](playbooks/eapi-cert.yml) creates a CSR on each switch from its existing `eAPI.key` and imports the certificate your intermediate CA signs.

## ➜🟦➜🔶➜ **The workflow:**

```sh
# 1. One CSR per switch -> pki/csr/<host>.csr   (CN=<host>, SAN: IP, <host>, <host>.kloud.lan)
ansible-playbook playbooks/eapi-cert.yml

# 2. Sign each CSR on your PKI, keeping the SAN -> pki/signed/<host>.crt
DAYS=365 scripts/sign-csrs.sh

# 3. Check and import (replaces eAPI.crt, same name)
ansible-playbook playbooks/eapi-cert.yml --tags import

# 4. Deploy SSL profile to use the new certificate
make deploy
```

The import step only runs with `--tags import`. Before it imports anything for a switch, it checks the signed certificate against the files in `certs/`:
- The certificate is currently valid.
- Its SAN contains the switch's management IP, since Ansible connects by IP.
- It's signed by your chain, `int-ca.crt` → `root-ca.crt`.
- It matches the key the switch has now. The playbook generates a fresh CSR from `eAPI.key` and compares the public keys, which catches a lab redeployed since step 1.

It then imports the certificate and `int-ca.crt`, connects to eAPI over TLS, and reports which certificate is served and whether it verifies against your CA.

**Test results:**

| Test | Result |
|---|---|
| CSR from the real switch | ✅ `pki/csr/dc1-leaf1a.csr` written: CN=dc1-leaf1a, SAN with IP 172.31.255.21 and both DNS names. It's a real file in your repo now. |
| Certificate signed by a CA that isn't yours | ✅ refused: `not signed by your CA chain (int-ca.crt -> root-ca.crt)` |
| Certificate for a different key | ✅ refused: `does not match the switch's current eAPI.key (lab redeployed?...)` |
| Valid certificate | ✅ imported, under throwaway names, and the issuer was correct on the switch. I deleted both files afterwards, so `eAPI.crt` is untouched. |
| Switches without a signed certificate | ✅ skipped with a message, not failed |

**Chain certificate:** I added an optional `chain_certificate: int-ca.crt` to the SSL profile in [management-security.yml](group_vars/all/management-security.yml). AVD renders it as `chain certificate int-ca.crt`. It's commented out on purpose: enable it only after the import has run on all 8 switches. A fresh containerlab doesn't have `int-ca.crt`, so the profile would point to a file that isn't there.

**Before you start:**
- **Deploy the SSL profile first** (`make deploy`). Until then, the import works but eAPI still serves Arista's default certificate. The playbook detects this and tells you.
- **The `-days 397` in the example is only a suggestion.** Use your PKI's own validity and signing process, as long as the SAN from the CSR is kept.
- **CSRs and signed certificates are public data,** so committing `pki/` is fine.
- **After `containerlab destroy --cleanup`,** every switch gets a new key, so you have to run steps 1 to 3 again. The import step refuses old certificates, so a mismatch can't slip through.

---

# Verify

Once eAPI actually serves the signed certificate. Check with `curl` without `-k` and `--cacert`. `curl` uses the system trust store:

```bash
# Quick check: certificate details + verification result
curl -sv -o /dev/null https://172.31.255.21/command-api 2>&1 | grep -E "subject:|issuer:|SSL certificate verify"
#   subject: CN=dc1-leaf1a
#   issuer: ...CN=SubRootCA.com
#   SSL certificate verify ok.

# By name too, if dc1-leaf1a.kloud.lan resolves (it's in the SAN)
curl -sv -o /dev/null https://dc1-leaf1a.kloud.lan/command-api 2>&1 | grep "SSL certificate verify"

# A real eAPI call, fully verified
curl -sS -u admin https://172.31.255.21/command-api \
  -d '{"jsonrpc":"2.0","method":"runCmds","params":{"version":1,"cmds":["show version"]},"id":1}'
```
`-o /dev/null` hides the body. A plain GET to `/command-api` returns HTTP 405, which is normal, since eAPI only accepts POST.

**All 8 at once:**
```sh
for ip in 11 12 21 22 23 24 25 26; do
  printf "172.31.255.%s  " $ip
  curl -s -o /dev/null -w "%{ssl_verify_result}\n" https://172.31.255.$ip/command-api   # 0 = verified
done
```

The `--tags import` step runs the same verification at the end and prints whether eAPI now serves the CA-signed certificate.

**On other machines:** curl only trusted the intermediate here because it's in this container's trust store. The switch doesn't send `int-ca.crt` until you uncomment `chain_certificate` in `management-security.yml`. Until then, a machine that trusts only your root CA will reject the certificate. Uncomment it once the import has run on all 8 switches.
