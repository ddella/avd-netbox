# Create repo

Create the repository on both GitLab and GitHub via the GUI.

## Push an existing folder

### Go to your folder

```bash
cd avd-netbox
```

### Configure the Git repository

```bash
git init --initial-branch=main --object-format=sha1
# ✋🏻🛑⛔️ Check what will be pushed and adjust your .gitignore ⛔️🛑✋🏻
git add .
git commit -m "Initial commit"
```

### Configure remote repo

```bash
# Push to BOTH. Add the first URL again here too:
# once any push URL is set, the fetch URL is no longer used for pushing.
git remote add origin git@gitlab.com:ddella/avd-netbox.git
git remote set-url --add --push origin git@gitlab.com:ddella/avd-netbox.git
git remote set-url --add --push origin git@github.com:ddella/avd-netbox.git

git remote -v
```

### Push

```bash
git push -u origin main
```

## 👉 Things to watch

- **Create both projects empty.** In the web pages, leave "Initialize with README", .gitignore and license unchecked. If either site already made a first commit, your push to it will be rejected. In that case, either delete and recreate that project empty, or force the first push once with `git push -u origin main --force`, which overwrites what the site created.
- **Fetching from GitHub too (optional).** `origin` only pulls from GitLab. To see GitHub's state as well, add a second remote: `git remote add github git@github.com:USER/REPO.git`, then run `git fetch github`.
- **If one push fails,** for example after someone edits on the GitHub site, Git still pushes to the other host. Read the output for each host.
- **SSH keys:** make sure `ssh -T git@gitlab.com` and `ssh -T git@github.com` both work. If you'd rather use HTTPS, use the `https://` URLs instead.

---

# Reuse it for every new project

Add this function to your `~/.bashrc` or `~/.zshrc`:

```bash
dualremote() {
  local gl="git@gitlab.com:$1.git" gh="git@github.com:$1.git"
  git remote add origin "$gl"
  git remote set-url --add --push origin "$gl"
  git remote set-url --add --push origin "$gh"
  git remote -v
}
```

Then inside a new repo, run `dualremote USER/REPO` and `git push -u origin main`. This assumes your username and repo name are the same on both sites. If they differ, pass both paths as two arguments instead.
