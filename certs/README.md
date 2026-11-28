# certs/

Public CA certificates the dev container needs to trust the internal NetBox HTTPS certificate.

| File | What it is | Commit? |
|---|---|---|
| `root-ca.crt` | Your internal root CA (PEM). Used by `nb_inventory.yml` (`ca_path`). | Yes, it is public |
| `int-ca.crt` | Your internal intermediate CA (PEM). | Yes, it is public |
| `ca-bundle.pem` | Public CAs + your root and intermediates. Used by pynetbox via `REQUESTS_CA_BUNDLE`. | Yes, it is public |

Build the bundle on a Linux/macOS workstation:

```bash
# Debian/Ubuntu host bundle shown
cp certs/*.crt /usr/local/share/ca-certificates/
update-ca-certificates

cat certs/int-ca.crt certs/root-ca.crt > ca-bundle.pem
```

> ‼️IMPORTANT‼️ Never put private keys or tokens here (`*.key`, `*.p12`, `*.pfx` are git-ignored).  
