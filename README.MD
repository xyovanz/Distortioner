# Distortioner
![Distorted cat](avatar.jpg)

Telegram bot for distorting pictures, stickers, voice messages and GIFs using Content Aware Scale.

Fork of the original Distortioner with per-user `/intensity`, optional `/ramp`, and admin `/update`.

## Usage
1. You'll need to install [ffmpeg](http://ffmpeg.org) and [ImageMagick](http://www.imagemagick.org/) with liquid-rescale enabled (liblqr + glib), or use Docker.
2. Create a bot with [@BotFather](https://t.me/BotFather), then set `DISTORTIONER_BOT_TOKEN`.
3. Set `DISTORTIONER_ADMIN_ID` (stats commands, `/maintenance`, `/queue`, `/status`, `/update`).
4. Build with `go build` in `app/`, or use Docker below.

### User commands
- Send media / text, or reply with `/distort`
- `/intensity` — show current strength (1–100, default 50)
- `/intensity <n>` — set strength
- `/sound` — show audio mode (`distort` default, or `bassboost`)
- `/sound distort|bassboost` — set voice/video audio effect
- `/ramp` — toggle progressive frame distortion (per-user; off by default)
- `/ramp <from> <to>` — set progressive endpoints and enable
- `/ramp off` — disable progressive ramp
- `/unbanrequest [message]` — ask admin to lift a ban (once per 24 hours)

### Admin commands
- `/daily`, `/weekly`, `/monthly` — usage stats, including active / new / total users
- `/user <id|@username>` — user card: names, first/last seen, requests per day/week/month/all time, settings, ban status and history, with Ban/Unban buttons
- `/topusers [day|week|month]` — most active users (default: week)
- `/queue` — video queue size
- `/status` — version, uptime, queue, maintenance
- `/maintenance` — toggle maintenance mode
- `/ban <id|@username> [reason]` — persistent ban; banning again with a new reason replaces it
- `/unban <id|@username> [reason]` — lift a ban (the user is notified)
- `/bannedusers` — bans with names, dates and reasons
- `/ban`, `/unban` and `/user` also work as a reply to a forwarded message, a `/start` alert or a user card
- `/start` alerts and unban requests have buttons: 🚫 Spam / NSFW / Other, ✅ Unban, 👤 Info

Banned users get the "you are banned" reply (with the reason) at most once per hour. Every ban, unban, reason change and unban request is kept in the `ban_log` table. Per-user stats only cover requests made after this version is deployed: older rows store just the chat.
- `/update` — request a rebuild and restart from the branch configured on the host (admin DM only)

## Docker support
Fill out `distortioner.env`, then build and run locally:

```Bash
# After pulling new code, rebuild without cache if layers stay CACHED:
docker build --no-cache -t distortioner:local .
sudo docker stop distortioner; sudo docker rm distortioner
sudo docker run -d --restart unless-stopped \
   --name distortioner \
   --env-file distortioner.env \
   -v /path/to/database/directory:/app/data \
   distortioner:local
sudo docker logs -f distortioner
```

The bot writes SQLite under `/app/data` (cwd `/app`). The volume mount must be `…:/app/data`.

Or after publishing your own image:

```Bash
sudo docker run -d --restart unless-stopped \
   --name distortioner \
   --env-file distortioner.env \
   -v /path/to/database/directory:/app/data \
   ghcr.io/xyovanz/distortioner:latest
```

### Keep `/update` without exposing Docker to the bot

In the admin's private chat, `/update` queues a request for a systemd timer
on the Docker host. The bot does not choose the deployed Git ref or run shell
commands. `/update master` also works when the host's configured branch is
`master`. The host builds while the old container is live, then starts the
replacement and falls back to the previous container if startup fails.

**One-time migration for an existing install** (run on the Docker host):

1. Put the trusted checkout at `/opt/Distortioner` and pull the new code there.
   Keep the checkout, its parent and the env files host-owned and unwritable by
   the bot. If the checkout lives elsewhere, use that path in both
   `WorkingDirectory` and `ExecStart` in the systemd service.
2. In the host-only `distortioner.env` set your existing bot token/admin ID,
   `DISTORTIONER_DATA_DIR=/absolute/path/to/existing/data`, and optionally
   `DISTORTIONER_UPDATE_BRANCH=master`. Keep the same data path, back it up
   first, and make it writable by UID/GID 10001 (including SQLite's companion
   files; use ownership or an ACL). Verify UID 10001 can write to the dedicated
   request directory as well. The host requires Docker, Git, curl and flock;
   for a private repo configure a host Git deploy key. Never put that key in
   the container.
3. The following commands create the request bind mount, install the timer,
   and recreate the bot once with the new mounts:

```bash
sudo install -d -m 0700 -o 10001 -g 10001 /var/lib/distortioner-update/request
sudo install -m 0644 deploy/distortioner-update.service deploy/distortioner-update.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo ./update.sh
sudo systemctl enable --now distortioner-update.timer
```

4. Run `/status`, then `/update` in the admin DM. On an unchanged branch the
   expected reply is “up to date”. Inspect `journalctl -u distortioner-update`
   for host-side errors. The replacement should have only the data and request
   mounts, not the checkout or Docker socket.

Manual updates still work with `sudo ./update.sh`; the optional branch
argument is reserved for the host operator. To disable Telegram updates,
disable the timer and remove the request mount and
`DISTORTIONER_UPDATE_REQUEST_DIR` from the container. For the manual Docker
examples above, the data directory must also be writable by UID/GID 10001.

## What gets collected
The bot can see all group messages when privacy mode is off (needed for `/distort`). Only chat IDs and media types are stored for stats — not message text.

Temporary media files live in `DISTORTIONER_TMP_DIR` (default: `<system temp>/distortioner`, i.e. `/tmp/distortioner` in Docker) and are deleted after processing; leftovers from a crash are removed on startup. Mounting it as tmpfs (`--tmpfs /tmp/distortioner`) keeps video frames off the disk at the cost of RAM. Set `DISTORTIONER_KEEP_FAILED=1` to keep files when a job fails (debugging).

## TODO
* Distort animated stickers (.tgs / Lottie)
* For stickers create and maintain a separate sticker pack for ease of use
* Localization, refactoring, more tests
