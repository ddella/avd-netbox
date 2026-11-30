# Workflow for Ansible Vault

This workflow details how to create and manage an Ansible Vault. You must be inside the DevContainer to execute these commands, as the environment requires `ansible-vault` and `age`. This assumes that all Ansible Vault passwords are encrypted with a different master password, which is then encrypted with the SSH public keys of every member of the team, or just your personal SSH public key. Only one private key is needed to decrypt the password.

We will create two Ansible Vaults with the **same** top-level key. Every Ansible Vault will be structured as a Python dictionary:

* Global Vault with all the secrets for the switches.
* User-specific Vault with the CloudVision token.

> 📌 Since they have the **same** top-level key, the two vaults will be merged at runtime.  
> 📌 This workflow assumes the SSH private key is not encrypted.  

## Create Secret Directory

Create a dedicated directory to store the following components:

* The wrapper script designed to decrypt the Ansible Vault master password(s).
* The encrypted Ansible Vault master password(s).
* This script can utilize a user's SSH key pair to encrypt/decrypt the master password (this document).
* It can integrate with Azure Key Vault (not implemented yet).
* It can integrate with CyberArk (not implemented yet).

```bash
mkdir .secrets
```

> 📌 The encrypted Ansible Vault file will ultimately be created within the `global_vars` directory.

### Source Control (.gitignore)

Ensure your `.gitignore` file contains at least the following entries. You must prevent the `.secrets/` directory and any file matching `*vault*` from leaking into source control, even if they are securely encrypted.

```text
.secrets/
*.age
```

## 🔐 Generate Personal SSH Keys (Optional)

You may use existing SSH keys or generate new ones specifically for a project. You can choose either `ed25519` or `rsa` algorithms to encrypt the master Ansible Vault password.

> 📌 The use of the `ed25519` algorithm is highly recommended.
> This workflow assumes the `${HOME}/.ssh` directory is properly mapped to the host inside your DevContainer.

```bash
# Select the directory to store your keys
SSH_DIRECTORY="${HOME}/.ssh"
ssh-keygen -q -t ed25519 -N "" -C "My SSH Key for Ansible Vault" -f "${SSH_DIRECTORY}/id_ed25519_avd" <<<y >/dev/null 2>&1
# ssh-keygen -q -t rsa -b 2048 -N "" -C "My SSH Key for Ansible Vault" -f "${SSH_DIRECTORY}/rsa_avd" <<<y >/dev/null 2>&1
```

## Create a File with Public SSH Keys

Compile a text file containing all the public keys authorized to encrypt the master password. This file does not require strict protection as it solely contains public keys. The Ansible master password will be encrypted against every public key listed in this file, meaning only **one** corresponding private key is required for successful decryption.

> 📌 The recommended filename is `team_ssh_pub_keys.txt`.

This file contains all the public keys used to encrypt the master password for Ansible Vault. It is safe to transfer those keys via an unsecured medium.

```text
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGH1+AzG4ewffbeJCaBO8G7zE/pTCAxkOeRoUEocuWvH alice@avd.example.com
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC9SIgGTLAt2ApqDlfy8CTnzRpiCv/GvqrqIqfMhtOXW bob@avd.example.com
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGtm1KWcPeloH1XEQGv4dVLlX9D+xlLOlnhZy2+gSKcu eve@avd.example.com
[...]
```

## 🤝 Naming Convention

Standard naming conventions are:

| Cleartext file | Encrypted file | Usage | Environment |
| --- | --- | --- | --- |
| avd-netbox-vault.yml | avd-netbox-vault-enc.yml | Switches secrets | Netbox Pilot |
| avd-netbox-vault-personal.yml | avd-netbox-vault-personal-enc.yml | User's CV token | Netbox Pilot |

---

# 🌐 🏛️ Global Vault

This creates a new Ansible Vault that contains all the secrets for this repo. This is the global Ansible Vault that will be needed by AVD. The master password to decrypt this vault will be encrypted with the public keys of all authorized members.

> 📌 This is usually executed by only one member of the team.


## Step 1: 🔐 Encrypt the Ansible Master Password

First, create a temporary file containing the cleartext Ansible Vault master password. This is the password used by `ansible-vault encrypt ...`.

```bash
CLEARTEXT_PASSWORD=".secrets/avd-netbox-vault.txt"
openssl rand 256 | tr -dc 'A-Za-z0-9!@#$%&*' | head -c 20 > "${CLEARTEXT_PASSWORD}"
```

> ⛔ Do not use `echo -n "my-super-secret" > .secrets/avd-netbox-vault.txt`, as the cleartext password will be recorded in your shell history.

Encrypt the Ansible master password file using `age` with the public keys of all members of the team. Only **one** private key is needed to decrypt the password.

```bash
ENCRYPTED_FILE=".secrets/avd-netbox-vault.age"
PUBLIC_KEYS_FILE=".secrets/team_ssh_pub_keys.txt"
age -R ${PUBLIC_KEYS_FILE} ${CLEARTEXT_PASSWORD} | base64 -w 0 > ${ENCRYPTED_FILE}
# ❗🗑️ **Important:** Securely remove the file containing the cleartext password once encryption is complete.
shred -u -v -n 3 ${CLEARTEXT_PASSWORD}
```

⚠️ TODO: We have to delete the cleartext password; can we keep the master password in CyberArk or any other vault?

## Step 2: 🔓 Decrypt the Ansible Master Password (Optional)

To verify the encryption was successful, attempt to decrypt the password using your SSH private key.

```bash
PRIVATE_KEY="$HOME/.ssh/id_ed25519_avd"
base64 -d ${ENCRYPTED_FILE} | age -d -i ${PRIVATE_KEY}
```

> 📌 The output must successfully display the password that was encrypted in the previous step.


## 🏛️ Step 3: Create the Ansible Vault File

Create the initial unencrypted Ansible Vault file from the master template `ansible-vault-secrets-template.yml`. Save the file in the `.secrets/` directory.

```bash
cp <ansible-vault-secrets-template.yml> .secrets/avd-netbox-vault.yml
```

Edit the file `.secrets/avd-netbox-vault.yml` and *modify/add/change/delete* the necessary keys.

> 🚫 Do not modify the top-level key `vault`.

## 🎁 Step 4: Create the Wrapper Script

If you intend to test the wrapper script directly via a shell, you must set the `AGE_PRIVATE_KEY` environment variable to match the private key whose public counterpart was used to encrypt the Ansible Vault master password. If you don't set the variable, the standard file `$HOME/.ssh/id_ed25519` or `$HOME/.ssh/id_rsa` will be used.

* `export AGE_PRIVATE_KEY="$HOME/.ssh/id_ed25519_avd"`

The script is executed by Ansible Vault with 2 parameters:
* `scripts/vault_wrapper-client.sh --vault-id avd-netbox`


```bash
#!/usr/bin/env zsh

### Default vault id
VAULT_ID="default"

### Parse the arguments Ansible passes
# Ex. 'ansible.cfg': vault_identity_list = avd-netbox@.secrets/vault_wrapper-client.sh 
# ARG1: "--vault-id"
# ARG2: "avd-netbox"
if [[ "$1" == "--vault-id" ]]; then
  VAULT_ID="$2"
fi

# ---------------------------------------------------------
# DYNAMIC PRIVATE KEY SELECTION
# ---------------------------------------------------------
### Check if the user defined a custom path via an Environment Variable
# Set the env. variable: export AGE_PRIVATE_KEY="/home/avd/.ssh/id_ed25519_avd"
if [[ -n "${AGE_PRIVATE_KEY:-}" ]]; then
  IDENTITY_FILE="$AGE_PRIVATE_KEY"

### Otherwise, fallback to checking standard default SSH paths
elif [[ -f "$HOME/.ssh/id_ed25519" ]]; then
  IDENTITY_FILE="$HOME/.ssh/id_ed25519"
elif [[ -f "$HOME/.ssh/id_rsa" ]]; then
  IDENTITY_FILE="$HOME/.ssh/id_rsa"
else
  # If no key is found, throw an error to standard error (so Ansible sees it)
  echo "Error: No default SSH key found. Please 'export AGE_PRIVATE_KEY'." >&2
  exit 1
fi
# ---------------------------------------------------------

# ---------------------------------------------------------
# DEBUG ONLY
# ---------------------------------------------------------
echo "ARG1=[${1}] - ARG2/VAULT_ID=[${VAULT_ID}] - SSH Private Key=[${AGE_PRIVATE_KEY}]" > $0.log

# ---------------------------------------------------------
# DECRYPTION BASED ON THE VAULT-ID
# ---------------------------------------------------------
# Return the correct password based on the vault-id
if [[ "$VAULT_ID" == "dev" ]]; then
  base64 -d .secrets/.vault-secret-dev.age | age -d -i "$IDENTITY_FILE"
elif [[ "$VAULT_ID" == "prod" ]]; then
  base64 -d .secrets/.vault-secret-prod.age | age -d -i "$IDENTITY_FILE"

### Global Secrets for `avd-netbox`
elif [[ "$VAULT_ID" == "avd-netbox" ]]; then
  base64 -d .secrets/.vault-secret-non-prod.age | age -d -i "$IDENTITY_FILE"
### Personal Secrets for `avd-netbox`
elif [[ "$VAULT_ID" == "avd-netboxtoken" ]]; then
  base64 -d .secrets/.vault-secret-non-prod-personal.age | age -d -i "$IDENTITY_FILE"

### 🤔 Not sure we want this 🤔
else
  echo -n "default_password"
fi

# Capture the exit code of the pipeline
EXIT_CODE=$?

# Act on a non-zero exit code
if [ $EXIT_CODE -ne 0 ]; then
  # Print error to STDERR (>&2) so it doesn't corrupt Ansible's password read
  echo "ERROR: Failed to decrypt the vault password. Your private key used was [$IDENTITY_FILE]." >&2
  echo "Have you forgotten to set the location of your private key with the command: export AGE_PRIVATE_KEY=$HOME/.ssh/id_ed25519_project" >&2
  # Exit with the captured failing exit code
  exit $EXIT_CODE
fi
```

### 🧪 Verification

To test the wrapper script, you can run it manually and provide the following parameters:

* `--vault-id`
* `<repo>` (e.g., `avd-netbox`, `avd-netboxtoken`)

Example verification for `avd-netbox`:

```bash
export AGE_PRIVATE_KEY="$HOME/.ssh/id_ed25519_avd"
scripts/vault_wrapper-client.sh --vault-id avd-netbox
```

It should print the unencrypted password to `stdout`.

> 📌 If you are utilizing a non-standard SSH key, you must explicitly specify it by exporting the `AGE_PRIVATE_KEY` environment variable.

## Step 5: ansible.cfg (Optional)

Ansible only automatically loads `ansible.cfg` if it is located within your current working directory. If you run the `ansible-vault` command from a separate folder, you must define the configuration path explicitly:

```bash
export ANSIBLE_CONFIG="ansible.cfg"
```

Your `ansible.cfg` should look like this:

```ini
[defaults]
vault_identity_list = avd-netbox@scripts/vault_wrapper-client.sh
```

> 📌 This is for the `avd-netbox` environment.

## Step 6: Encrypt the Ansible Vault

Use the following commands to create the encrypted version of the global Ansible Vault file from your unencrypted source:

```bash
# Point to a completely different configuration file
export VAULT_FILE_CLEAR=".secrets/avd-netbox-vault.yml"
export VAULT_FILE_ENC="global_vars/avd-netbox-vault-enc.yml"
export VAULT_ID="avd-netbox"
# Encrypting with Vault IDs
ansible-vault encrypt ${VAULT_FILE_CLEAR} --encrypt-vault-id ${VAULT_ID} --output ${VAULT_FILE_ENC}
```

### Shortcut: `make vault-encrypt`

After you edit a cleartext source in `.secrets/`, re-encrypt with the script instead of the commands above:

```bash
make vault-encrypt                  # both vaults; only the ones whose source changed are rewritten
make vault-encrypt VAULT=global     # .secrets/avd-netbox-vault.yml          -> global_vars/avd-netbox-vault-enc.yml
make vault-encrypt VAULT=personal   # .secrets/avd-netbox-vault-personal.yml -> global_vars/avd-netbox-vault-personal-enc.yml
make vault-encrypt FORCE=1          # re-encrypt even if unchanged (e.g. after changing the vault password)
```

`scripts/vault-encrypt.sh` checks the source (valid YAML, no duplicate keys, a top-level `vault:` key), skips a vault whose content has not changed (encryption is salted, so a re-encrypt would otherwise show a diff for nothing), encrypts to a temp file, decrypts it back to compare with the source, and only then replaces the encrypted file.

* The encrypted Ansible Vault must reside in the directory `<repo name>/global_vars` and is defined globally.
* See the naming convention for the encrypted Ansible Vault.

> ❗ Because Ansible Vault encrypt invokes the wrapper script to perform the vault encryption, the process will fail if any preceding steps were executed incorrectly.

## 🔎 Step 7: Read the Ansible Vault

Decrypt the vault and send the output to `stdout`.

```bash
ansible-vault decrypt ${VAULT_FILE_ENC} --output -
```

* Because of the configuration, `vault_identity_list = avd-netbox@.secrets/vault_wrapper-client.sh, avd-netboxtoken@.secrets/vault_wrapper-client.sh`, the wrapper script is called with either `--vault-id avd-netbox` or `--vault-id avd-netboxtoken` depending on the first line of the encrypted vault.
  * `$ANSIBLE_VAULT;1.2;AES256;avd-netbox`
  * `$ANSIBLE_VAULT;1.2;AES256;avd-netboxtoken`
* The wrapper script has multiple conditions and executes this code for `avd-netbox`:
  ```bash
  ### Global Secrets for `avd-netbox`
  elif [[ "$VAULT_ID" == "avd-netbox" ]]; then
    base64 -d .secrets/.vault-secret-non-prod.age | age -d -i "$IDENTITY_FILE"
  ```

* The wrapper script has multiple conditions and executes this code for `avd-netboxtoken`:
  ```bash
  ### Personal CVaaS token for `avd-netbox`
  elif [[ "$VAULT_ID" == "avd-netboxtoken" ]]; then
    base64 -d .secrets/.vault-secret-non-prod-personal.age | age -d -i "$IDENTITY_FILE"
  ```

## 🔎 Step 8: Bogus Workspace

Run the playbook `playbooks/verify_cvaas_auth.yml`. It will create a bogus Workspace, set some TAGS with values from both Vault and abandon it in CVaaS. This will test the end-to-end access to CVaaS.

```bash
ansible-playbook -i localhost, -c local -e "user=xyz" playbooks/verify_cvaas_auth.yml
```

# 🎬 Edit Ansible Vault

You should be able to edit any of the Ansible Vault files with the command:

```bash
# Global Vault
ansible-vault edit global_vars/avd-netbox-enc.yml
# Personal Vault
ansible-vault edit global_vars/avd-netbox-personal-enc.yml
```

# 🧩 Templates

## Ansible Vault - Token

This is an example of an Ansible Vault template that contains the **personal API token**.

```yaml
---
### Create the encrypted Ansible vault file

### Step 1: Create a YAML file: ".secrets/avd-netbox-token.yml"

### Step 2: Encrypt the YAML created in the step above
# VAULT_FILE=".secrets/avd-netbox-token.yml"
# OUTPUT_FILE="global_vars/avd-netbox-personal-enc.yml"
# ansible-vault encrypt ${VAULT_FILE} --output ${OUTPUT_FILE}

### Step 3: Decrypt the Vault
# ansible-vault view ${OUTPUT_FILE} | cat

### Step 4: Delete the non encrypted vault
# rm -f ${VAULT_FILE}

vault:
  ############################################################
  # METADATA
  ############################################################
  metadata:
    personal_token:
      version: "2026-09-01"
      environment: "avd-netbox"            # PROD | avd-netbox | SANDBOX
      purpose: "TOKEN"                  # SECRETS | TOKEN
      description: "Personal CloudVision API Token."
      owner: "daniel@arista.com"     # Crucial for personal vaults
      last_rotated: "2026-09-01"
      token_expiry: "2026-12-01"        # Tells when the script will break

  ############################################################
  # CVASS / AUTHENTICATION
  ############################################################
  cvp_token:
    service_token: MY_PERSONAL_CLOUD_VISION_TOKEN
```

## Ansible Vault - Secrets

This is an example of an Ansible Vault template that contains the **secrets**.

```yaml
---
############################################################
# - All keys must be strictly lowercase.
# - Use dashes (-) instead of underscores (_) for any values that will end up in the EOS config.
# - Keep underscores (_) for values in YAML files that are not rendered in the EOS config.
############################################################

### Create the encrypted Ansible vault file

### Step 1: Create a YAML file: ".secrets/avd-netbox.yml"

### Step 2: Encrypt the YAML created in the step above
# VAULT_FILE=".secrets/avd-netbox.yml"
# OUTPUT_FILE="global_vars/avd-netbox-enc.yml"
# ansible-vault encrypt ${VAULT_FILE} --output ${OUTPUT_FILE}

### Step 3: Decrypt the Vault
# ansible-vault view ${OUTPUT_FILE} | cat

### Step 4: Delete the non encrypted vault
# rm -f ${VAULT_FILE}

vault:

  ############################################################
  # METADATA
  ############################################################
  metadata:
    shared_secrets:
      version: "2026-09-01"
      environment: "avd-netbox"            # PROD | avd-netbox | SANDBOX
      purpose: "SECRETS"                # SECRETS | TOKEN
      description: "Core infrastructure and device passwords for the non-prod AVD fabric."
      maintainer: "network-automation-team"
      last_rotated: "2026-09-01"
      rotation_frequency: "90 days"     # Optional: usefull for auditing???

  ############################################################
  # AAA / AUTHENTICATION
  ############################################################

  aaa:
    tacacs:
      servers:
        server1:
          key: TACACS_SERVER1_KEY
        server2:
          key: TACACS_SERVER2_KEY

    radius:
      servers:
        server1:
          key: RADIUS_SERVER1_KEY
        server2:
          key: RADIUS_SERVER2_KEY

    enable:
      password: EOS_ENABLE_PASSWORD_HASH


  ############################################################
  # USERS & ACCESS
  ############################################################

  users:
    admin:
      password: EOS_ADMIN_PASSWORD
      sha512_password: EOS_ADMIN_SHA512_PASSWORD
    cvpadmin:
      password: EOS_CVPADMIN_PASSWORD
    daniel:
      ssh_keys:
        primary: |
          ssh-ed25519 AAAA... my_name@arista.com
        secondary: |
          ssh-ed25519 AAAA... my_name_2@arista.com

  eapi:
    username: EOS_EAPI_USERNAME
    password: EOS_EAPI_PASSWORD


  ############################################################
  # SNMP
  ############################################################

  snmpv2:
    community1: SNMP_V2_PUBLIC
    community2: SNMP_V2_PUBLIC

  snmpv3:
    user1:
      auth: SNMP_USER1_AUTH_KEY
      priv: SNMP_USER1_PRIV_KEY
    user2:
      auth: SNMP_USER2_AUTH_KEY
      priv: SNMP_USER2_PRIV_KEY


  ############################################################
  # ROUTING / BGP / EVPN
  ############################################################

  bgp:
    dc_1:
      underlay_password: BGP_UNDERLAY_PASSWORD
      overlay_password: BGP_OVERLAY_PASSWORD
      mlag_password: BGP_MLAG_PASSWORD
      evpn_route_server_password: BGP_EVPN_RS_PASSWORD   # optional
    dc_2:
      underlay_password: BGP_UNDERLAY_PASSWORD
      overlay_password: BGP_OVERLAY_PASSWORD
      mlag_password: BGP_MLAG_PASSWORD
      evpn_route_server_password: BGP_EVPN_RS_PASSWORD   # optional

  ############################################################
  # SECURITY (MACsec / IPsec / NTP auth)
  ############################################################

  macsec:
    mka_key: MACSEC_MKA_KEY   # optional

  ipsec:
    profile1:
      key: IPSEC_PROFILE1_KEY   # optional

  ntp:
    auth_keys:
      key1: NTP_AUTH_KEY        # optional
      key2: NTP_AUTH_KEY        # optional


  ############################################################
  # CVP / CLOUDVISION
  ############################################################

  cvp:
    username: CVP_USERNAME            # optional if using tokens only
    password: CVP_PASSWORD

    service_token: "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpX..."
    onboarding_token: "eyJhbGciOiJSUzI1NiIsInR5cCI..."


  ############################################################
  # ZTP / ONBOARDING
  ############################################################

  ztp:
    default_password: EOS_ZTP_PASSWORD   # optional


  ############################################################
  # SYSLOG / TLS / CERTIFICATES
  ############################################################

  syslog:
    tls_key: SYSLOG_TLS_PRIVATE_KEY   # optional

  certificates:
    https_private_key: |
      -----BEGIN ENCRYPTED PRIVATE KEY-----
      ...
      -----END ENCRYPTED PRIVATE KEY-----
```

### 🕹️ Run the Playbook

This Playbook will print some variables from both Ansible Vault. Because the `ansible.cfg` is already configured to use the `vault_wrapper-client.sh` script, you can run the playbook normally. Ansible will automatically detect the vault ID and execute the wrapper script to fetch the passwords:

```bash
ansible-playbook -i localhost, -c local -e "user=DDN" playbooks/verify_cvaas_auth.yml
```

This Playbook will:

* Create a bogus Workspace on CVaaS
* Create TAGS
  * The LABEL and VALUE are taken from both Vaults
* Abandon the Workspace

You can open the Abandon Workspace and verify the TAGS.

```bash
ansible-playbook -i localhost, playbooks/verify_cvaas_auth.yml
```

```bash
ansible-playbook -i localhost, -c local -e "user=DDN" playbooks/verify_cvaas_auth.yml
```

---
---
---

# 🛠️⚙️🔧  Troubleshoot

## 🎁 Step 1: Test wrapper script

Verify that the wrapper prints the Ansible Vault password on `stdout` without any line feed or special character by executing it directly:

```bash
.secrets/vault_wrapper-client.sh --vault-id avd-netbox
.secrets/vault_wrapper-client.sh --vault-id avd-netboxtoken
```

> ✅ The output should be the cleartext password used to encrypt the Vault: `my_secret_password%`.  
> ❌ This, `age: error: no identity matched any of the recipients`, indicates you supplied a wrong private key or you are not allowed to see decrypt the file.  
> ❌ This, `default_password%`, indicates the vault id doesn't exist or has not been configured in the script.  
> ❌ This, `ERROR: Failed to decrypt the vault password. Your private key used was [/home/avd/.ssh/id_ed25519]`, indicates the script used the default private key. Check if this key pair was used to encrypt the password and set the varibale `export AGE_PRIVATE_KEY=/home/avd/.ssh/id_ed25519_project`.  

## 🔓 Step 2: Decrypt the Ansible Vault password

If the preceding step failed, try to decrypt it by specifying your SSH **private**. The password has been encrypted with your SSH public key, only the private key can decrypt it:

```bash
SECRET_FILE=".secrets/.vault-secret-non-prod.age"
IDENTITY_FILE="$HOME/.ssh/id_ed25519_example"
base64 -d "${SECRET_FILE}" | age -d -i "${IDENTITY_FILE}"
```

```bash
SECRET_FILE=".secrets/.vault-secret-non-prod-personal.age"
IDENTITY_FILE="$HOME/.ssh/id_ed25519_example"
base64 -d "${SECRET_FILE}" | age -d -i "${IDENTITY_FILE}"
```

> ✅ The output should be the cleartext password used to encrypt the Vault
> ❌ This error, `age: error: no identity matched any of the recipients`, indicate you supplied a wrong private key or you are not allowed to see decrypt the file:

You can check if `age` was used to encrypt the file with:

```bash
SECRET_FILE=".secrets/.vault-secret-non-prod.age"
base64 -d "${SECRET_FILE}" | age-inspect --json
```

## ⚙️ Step 3: `ansible.cfg`

If you're testing in a lab make sure you have an `ansible.cfg` file with this:

```ini
[defaults]
vault_identity_list = avd-netbox@.secrets/vault_wrapper-client.sh, avd-netboxtoken@.secrets/vault_wrapper-client.sh
```

> Adjust `avd-netbox@...` and `avd-netboxtoken@...` with the correct value

## 📍 Step 4: Location of `ansible.cfg`

Check that the value of `ANSIBLE_CONFIG` can locate the `ansible.cfg` file:

```bash
echo "${ANSIBLE_CONFIG}"
# Adjust if needed
# export ANSIBLE_CONFIG="${PWD}/ansible.cfg"
# or remove it
# unset ANSIBLE_CONFIG
```
