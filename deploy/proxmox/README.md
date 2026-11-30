# Running Ad Astra on a Proxmox LXC

This runs Ad Astra all the time on a small Debian 13 container, so you don't have to start it on your PC. The app has
**no login of its own**, so keep it on your LAN or VPN, or put an authenticating proxy (for example Cloudflare Access) in
front of it before you publish it anywhere.

## 1. Create the container (on the Proxmox host)

Debian 13 is needed because the app requires Python 3.12+ (Debian 12 ships 3.11).

```bash
pveam update && pveam download local debian-13-standard_13.6-1_amd64.tar.zst
pct create <CTID> local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst \
  --hostname adastra --unprivileged 1 --features nesting=1 \
  --cores 2 --memory 1024 --swap 512 --rootfs local-lvm:8 \
  --net0 name=eth0,bridge=vmbr0,ip=<IP>/24,gw=<GATEWAY> --nameserver <DNS> --onboot 1
pct start <CTID>
```

## 2. Install the app (inside the container, as root)

```bash
pct push <CTID> deploy/proxmox/install.sh /root/install.sh   # or copy it any other way
pct exec <CTID> -- bash /root/install.sh                     # ADASTRA_REF=<branch> to deploy another branch
```

The app then runs at `http://<IP>:8765`. It starts on boot and restarts if it crashes.

| What | Where |
| --- | --- |
| Code, venv, frontend build | `/opt/adastra` |
| Database, backups, image cache | `/var/lib/adastra/data` |
| HoYoLAB cookies | `/var/lib/adastra/.env` (mode 600, owner `adastra`) |
| Port | `/etc/default/adastra` (`PORT=8765`) |
| Service | `systemctl status adastra`, logs with `journalctl -u adastra -f` |

## 3. Connect HoYoLAB

Either open **Settings → Connect HoYoLAB** in the app, or copy your existing `.env` into place yourself:

```bash
pct push <CTID> .env /var/lib/adastra/.env
pct exec <CTID> -- sh -c 'chown adastra:adastra /var/lib/adastra/.env && chmod 600 /var/lib/adastra/.env'
pct exec <CTID> -- systemctl restart adastra
```

The file holds account cookies: never commit it, paste it into chats, or print it in logs.

## 4. Move an existing database (optional)

Back up `data/tracker.db` on your PC first, and close the local app so the file is not being written. Then:

```bash
pct exec <CTID> -- systemctl stop adastra
pct push <CTID> tracker.db /var/lib/adastra/data/tracker.db
pct exec <CTID> -- sh -c 'rm -f /var/lib/adastra/data/tracker.db-wal /var/lib/adastra/data/tracker.db-shm; chown adastra:adastra /var/lib/adastra/data/tracker.db; chmod 640 /var/lib/adastra/data/tracker.db'
pct exec <CTID> -- systemctl start adastra    # pending migrations run on this start
```

## Updating

```bash
pct exec <CTID> -- /usr/local/sbin/adastra-update            # pulls the checked-out branch
pct exec <CTID> -- /usr/local/sbin/adastra-update <branch>   # or switch branch
```

It backs up the database first (`pre-update`), reinstalls Python packages, rebuilds the frontend and restarts the
service.

## Backups

- `adastra-backup.timer` makes a consistent SQLite copy every day at 03:30 into
  `/var/lib/adastra/data/backups/server/`, and the newest 14 are kept. Run `pct exec <CTID> -- /usr/local/sbin/adastra-backup` for one now.
- To get a copy off the server: `pct pull <CTID> /var/lib/adastra/data/backups/server/<file> ./tracker.db` on the
  host, then copy it from there.
- A Proxmox backup job (`vzdump <CTID>`) for the whole container covers the code, `.env` and the database too.

## Wish import from the game

**Wishes → Import from game** reads the wish link from the game's cache, which only exists on the PC that runs
Genshin. On the server use **Wishes → Paste wish link** instead: run the `copy-wish-link.ps1` script it offers on
your PC, then paste the link it copies.
