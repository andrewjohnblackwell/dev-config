# Local Dev Caddy Config

This folder is the single source of truth for the **Caddy** reverse proxy
that serves all my local development URLs. Caddy listens on host ports
`80`/`443` and proxies each `*.test` hostname to the Docker container that
runs that project.

```
~/dev-config/caddy/
├── Caddyfile              # main config (imports sites/*.caddy)
├── sites/                 # one .caddy file per project
│   └── belstra-milling.caddy
├── reload.sh              # validate + hot-reload (zero downtime)
├── README.md              # this file
└── .gitignore
```

`/usr/local/etc/Caddyfile` is a **symlink** to `./Caddyfile`, so Homebrew's
`brew services` command finds it where it expects.

---

## TL;DR cheatsheet

| Task | Command |
|---|---|
| Add a new project | Create `sites/<name>.caddy`, add to `/etc/hosts`, run `./reload.sh` |
| Remove a project | Delete `sites/<name>.caddy`, run `./reload.sh` |
| Hot-reload after edits | `./reload.sh` |
| Validate without reloading | `./reload.sh --check` |
| Start Caddy (after reboot) | `sudo brew services start caddy` |
| Stop Caddy | `sudo brew services stop caddy` |
| Restart Caddy (heavier; rarely needed) | `sudo brew services restart caddy` |
| See what's running on 80/443 | `sudo lsof -nP -iTCP:80 -sTCP:LISTEN` |
| Tail Caddy's stdout | `tail -f /usr/local/var/log/caddy.log` |
| Tail a site's access log | `tail -f /usr/local/var/log/caddy/<site>.log` |

---

## How requests flow

```
Browser
  └→ https://belstra-milling.test
       └→ /etc/hosts maps to 127.0.0.1
            └→ Caddy on host port 443 (terminates TLS with local CA cert)
                 └→ reverse_proxy → 127.0.0.1:8081 (Docker host port)
                      └→ Apache inside belstra_app container
                           └→ PHP-FPM → WordPress
```

---

## Step-by-step: add a new project

Assume you have a new project living in Docker that exposes its web server
on host port `8082`. You want it reachable at `https://my-new-app.test`.

### 1. Pick a unique host port

Each project's Docker container must publish its web server on a **unique
host port**. Convention: `8081`, `8082`, `8083`, …

In that project's `docker-compose.yml`:

```yaml
services:
  app:
    ports:
      - "8082:80"   # host:container
```

### 2. Create a site snippet

```bash
cat > ~/dev-config/caddy/sites/my-new-app.caddy <<'EOF'
my-new-app.test, www.my-new-app.test {
    reverse_proxy 127.0.0.1:8082 {
        header_up Host {host}
        header_up X-Real-IP {remote_host}
    }
    encode gzip zstd
}
EOF
```

If the project sends WordPress (or any framework) absolute URLs based on
the `Host` header, the `header_up Host {host}` line is important — it
preserves the public-facing hostname so the app generates the right URLs.

### 3. Add the hostname to `/etc/hosts`

```bash
echo "127.0.0.1 my-new-app.test www.my-new-app.test" | sudo tee -a /etc/hosts
```

### 4. Hot-reload Caddy

```bash
~/dev-config/caddy/reload.sh
```

This validates the config first. If valid, it tells the running Caddy to
reload over its admin API (`localhost:2019`) — no dropped connections.

### 5. Visit it

Open `https://my-new-app.test` in your browser. You should get the
green padlock automatically (because Caddy's local CA is trusted by your
keychain).

> First time on a new browser? Quit & reopen it after running
> `sudo caddy trust`, otherwise it won't see the trusted root yet.

---

## Step-by-step: remove a project

```bash
rm ~/dev-config/caddy/sites/my-new-app.caddy
~/dev-config/caddy/reload.sh
```

(Optionally clean up `/etc/hosts` too — open `sudo nano /etc/hosts` and
delete the line. Not strictly required since DNS just won't be used.)

---

## Step-by-step: edit an existing project

```bash
nano ~/dev-config/caddy/sites/belstra-milling.caddy
# ... make your changes ...
~/dev-config/caddy/reload.sh
```

---

## Trusting Caddy's local CA (one-time per machine)

For browsers to accept `https://*.test` certs without warnings, you must
trust the CA Caddy generates. Run this **once**, while Caddy is running:

```bash
sudo XDG_DATA_HOME="/usr/local/var/lib" HOME="/usr/local/var/lib" \
  /usr/local/opt/caddy/bin/caddy trust
```

Then **fully quit and reopen** any browsers that were open — they cache
the trusted root list at startup.

To verify it worked:

```bash
curl -I https://belstra-milling.test
# Should return HTTP/2 200 with no -k flag and no TLS warnings.
```

---

## Common templates

### Plain reverse proxy (most projects)
```caddy
myapp.test {
    reverse_proxy 127.0.0.1:8082
    encode gzip zstd
}
```

### WordPress / Bedrock (preserves Host header)
```caddy
myapp.test, www.myapp.test {
    reverse_proxy 127.0.0.1:8082 {
        header_up Host {host}
        header_up X-Real-IP {remote_host}
    }
    encode gzip zstd
}
```

### Static file server (no Docker)
```caddy
docs.test {
    root * /Users/andrewblackwell/Code/my-docs/dist
    file_server
    encode gzip zstd
}
```

### Node/Next/Vite app on port 3000
```caddy
api.test {
    reverse_proxy 127.0.0.1:3000
}
```

### HTTP only (skip TLS for one site)
```caddy
http://nohttps.test {
    reverse_proxy 127.0.0.1:8083
}
```

### Per-path proxy (e.g., split frontend/backend)
```caddy
app.test {
    handle /api/* {
        reverse_proxy 127.0.0.1:4000
    }
    handle {
        reverse_proxy 127.0.0.1:3000
    }
}
```

---

## Troubleshooting

### "Connection refused" when visiting the URL
Caddy isn't running. Check with:
```bash
sudo brew services list | grep caddy
ps aux | grep "[c]addy"
```
Start it: `sudo brew services start caddy`

### "Caddyfile invalid" / reload fails
Run `./reload.sh --check` to see the parse error. Most common cause: a
duplicate hostname in two different `sites/*.caddy` files.

### Browser shows "Not Secure" / cert warning
You haven't trusted Caddy's local CA, or you trusted it before Caddy was
running. Run the trust command in the section above, then restart the
browser.

### Site returns 502 / 504
The backend (Docker container) is down or on the wrong port. Verify with:
```bash
curl -I http://127.0.0.1:8082    # adjust port
docker ps
```

### `caddy trust` says "connection refused"
Caddy must be running before `caddy trust` works (it fetches the CA cert
from the running instance's admin API on port 2019). Start Caddy first,
then run trust.

### Reboot: Caddy didn't auto-start
You started it with `sudo brew services start caddy`, which uses a
system-level LaunchDaemon. It *should* start at boot. If it doesn't,
re-run `sudo brew services start caddy` to recreate the daemon.

### Port 80 or 443 is already taken
Something else grabbed the port before Caddy started. Find it:
```bash
sudo lsof -nP -iTCP:80 -sTCP:LISTEN
sudo lsof -nP -iTCP:443 -sTCP:LISTEN
```
Common culprits: Apache (`apachectl stop`), nginx (`brew services stop nginx`),
Laravel Valet (`valet stop`), Docker container with `:80` mapping.

---

## Backing this up

This folder is a git repo (or should be). Push it to a private repo so
you can clone it on a new Mac:

```bash
cd ~/dev-config
git remote add origin git@github.com:yourname/dev-config.git
git push -u origin main
```

On a new machine:
```bash
git clone git@github.com:yourname/dev-config.git ~/dev-config
ln -sf ~/dev-config/caddy/Caddyfile /usr/local/etc/Caddyfile
sudo brew services start caddy
sudo XDG_DATA_HOME=/usr/local/var/lib HOME=/usr/local/var/lib \
  /usr/local/opt/caddy/bin/caddy trust
```

---

## Reference

- Caddy v2 docs: https://caddyserver.com/docs/
- Caddyfile syntax: https://caddyserver.com/docs/caddyfile
- Auto HTTPS: https://caddyserver.com/docs/automatic-https
- `reverse_proxy` directive: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
