# ILFMS on-prem install

ILFMS installs the same way PortSight does: one command downloads a Docker file, writes the settings with fresh secrets, pulls ready-built images and starts them. Sign-in is by e-mail and password until single sign-on is set up.

**How far this has been tried.** Everything on the server side was rehearsed on the development PC with locally built images: the installer, HTTP and HTTPS, creating the first administrator, loading a backup of the real data, password sign-in, backup, update and restore. Not tried anywhere yet: the GitHub job that builds and publishes the images (it can only run on GitHub), the real server, a real certificate, cron and Catalyst Center. Expect small corrections there.

## How it sits on the server

- Its own folder, `/opt/ilfms`, holding `docker-compose.yml`, `.env`, `certs/`, `backups/` and four scripts. Nothing in PortSight's or PortCraft's folders is touched.
- Three containers: the web server, the application and its own PostgreSQL. The database is not reachable from outside Docker.
- **One port.** The installer suggests 9443, because 443 (PortSight), 8443 (PortCraft) and 9080 (PortSight beta) are taken. The same port serves HTTP until a certificate is in `certs/`, and HTTPS from then on.

## 1. Publish a release (once per version, from the PC)

The server installs published images, so a version has to be published first.

**One-time set-up on GitHub**

1. Create a new repository named `ilfms-releases` with a README, so it has a `main` branch. The installer downloads its files from here without signing in, so it must be public. It only ever holds the installer scripts, the Docker file and this guide: no application code, no data.
2. Make a token that lets the release job write to that repository and nothing else:
   1. Signed in to GitHub, open <https://github.com/settings/personal-access-tokens/new>. (By hand: your profile picture, Settings, Developer settings at the bottom of the left menu, Personal access tokens, Fine-grained tokens, Generate new token.)
   2. Token name: `ilfms-releases`. Expiration: your choice; when it runs out, releases stop copying the installer files until you make a new one.
   3. Repository access: choose "Only select repositories" and pick `ilfms-releases`.
   4. Permissions: under Repository permissions find Contents and set it to "Read and write". Leave everything else alone (Metadata turns itself on).
   5. Press Generate token and copy the value, which starts `github_pat_`. GitHub shows it only this once.
3. Give the token to the release job:
   1. Open the `InventoryApp` repository, then Settings, Secrets and variables, Actions, New repository secret.
   2. Name: `RELEASES_TOKEN`. Secret: paste the token. Press Add secret.

   The token is a password. Paste it only into that box: not into a file, a message or a chat.

**Each release**

```bash
git tag v1.0.0
git push origin v1.0.0
```

The tag starts the "Publish release" job on GitHub. It runs the tests, builds the two images, pushes them as `1.0.0` and `latest`, and copies the installer files to `ilfms-releases`. Check under the repository's Actions tab that it went green.

If the tag was pushed before `RELEASES_TOKEN` existed, the images are published but the installer files are not. Add the secret, open that run under Actions, and choose Re-run all jobs.

**After the first release only: who may download the images**

New packages start private. Pick one:

- **Public, as PortSight does.** On GitHub open your profile, Packages, then each of `inventoryapp/backend` and `inventoryapp/frontend`: Package settings, Change visibility, Public. The server then needs no GitHub sign-in. The images contain the application's code and nothing else: no data, no secrets.
- **Private.** Leave them as they are (or switch them back: Package settings, Change visibility, Private). The server then has to sign in to GitHub's registry once, with a token that may only read packages:
  1. Make the token. GitHub's registry does not accept fine-grained tokens, so this one is a "classic" token: open <https://github.com/settings/tokens/new>, give it a note such as `ilfms server pull`, choose an expiration, tick only `read:packages`, press Generate token and copy the value, which starts `ghp_`.
  2. On the server, as the same user that will run the installer (put `sudo` in front if you will run the installer with `sudo`): `docker login ghcr.io -u <GitHub user name>`. When it asks for a password, paste the token; nothing shows as you paste. It should answer `Login Succeeded`.
  3. Docker keeps the sign-in in that user's `~/.docker/config.json`, so it is needed only once, until the token runs out. After that `./update.sh` fails at the download with "denied": make a new token and run the same command again.

## 2. Install on the server

Docker is already on that server. From any folder:

```bash
curl -fsSL https://raw.githubusercontent.com/shunsing22/ilfms-releases/main/install.sh | bash
```

It asks three things:

| Question | Answer |
|---|---|
| Install folder | `/opt/ilfms` (run the command with `sudo` rights for that folder, or choose one you own) |
| Port | 9443, or any free port |
| Server address | the name people type in the browser, without `http://` and without the port |

It then writes `.env` with new random secrets, downloads the images, starts ILFMS and prints the address. Running it again later keeps the existing `.env` and data.

Open the firewall for the port if the server has one, for example `sudo firewall-cmd --permanent --add-port=9443/tcp && sudo firewall-cmd --reload`.

## 3. Turn on HTTPS

Do this before anyone signs in with a real password. The web server needs two files:

- `/opt/ilfms/certs/cert.pem`: the certificate, followed by any intermediate certificates
- `/opt/ilfms/certs/key.pem`: its private key

A certificate covers a host name, not a port, so if ILFMS is reached by the same name as PortSight, PortSight's two files can be copied (adjust the path to where PortSight is installed):

```bash
cd /opt/ilfms
cp /opt/port-sight/certs/cert.pem /opt/port-sight/certs/key.pem certs/
chmod 600 certs/key.pem
docker compose restart frontend
docker compose logs frontend | grep entrypoint
```

The last line should say "Certificate found - serving HTTPS". If the two files do not belong together it says why and stays on HTTP. From then on `http://` on that port is redirected to `https://`. When the certificate is renewed, replace the files and restart `frontend` again.

## 4. First sign-in

There are two ways to start. Both can be used: try the first to see it working, then do the second when the data is ready.

**An empty install.** The first person to open the address is asked to create the administrator account (name, e-mail, a password of 12 characters or more). That page only exists while there are no accounts at all.

**With your data from the PC.** See the next section. The accounts come with the data.

## 5. Bring your data over from the PC

Each run replaces whatever is in the server's database. Keep cleaning up on the PC for as long as you like, and move the data when you are happy with it. After the final move, stop editing on the PC.

**The final move makes the server the master copy (D-120, 2026-12-20).** From then on clean-up is done on the server, a PC backup is never loaded here again, and the PC is refreshed from a server backup instead (section 8).

**a. On the PC, make your account your own (once).** Everything you have done so far is recorded under the demo account "Morgan Manager", and that account may not manage people. Sign out, sign in as `admin@example.edu` from the development list, open Admin, Members, and on the Morgan Manager row:

1. **Edit**: put in your real name and e-mail.
2. **Edit roles**: tick Tenant admin as well as Manager, so you can add people on the server.
3. **Set password**: choose your password and untick "Must change at next sign-in".

Your history, My changes and undo then stay with you on the server. Sign back in on the PC with your new e-mail and password, or pick the account from the development list as before.

**b. On the PC, take a backup:**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\backup-pilot.ps1
```

It writes `data\backups\daily\ilfms_pilot_<date>.dump`. Note the number of assets on the PC's asset list.

**c. Copy the file to the server and load it:**

```bash
cd /opt/ilfms
./restore.sh /path/to/ilfms_pilot_<date>.dump
```

It shows what it is about to replace and waits for you to type `yes`. It backs up the server's current database first, loads the file, starts the app and prints the number of assets, which must match the PC. A backup from an older version of ILFMS than the server runs is fine; from a newer one is not, so publish and update the server first if the PC is ahead.

**d. Sign in on the server** with your e-mail and the password you set on the PC. If that does not work:

```bash
docker compose exec backend python -m scripts.set_password <your e-mail>
```

It asks for the new password twice. This is also the way back in if an administrator's password is ever lost.

If step a was skipped altogether, put `BOOTSTRAP_ADMIN_EMAIL=<your e-mail>` and `BOOTSTRAP_ADMIN_ROLES=Tenant admin,Manager` in `.env`, run `docker compose up -d`, then the command above: that creates an administrator account, without your earlier history.

**e. Type the Cisco secret in again** (Lifecycle updates, settings). Passwords entered into the app on the PC were protected by the PC's key and cannot be read on the server.

Then deactivate the made-up `@example.edu` accounts under Admin, Members. They have no passwords, so nobody can sign in as them, but they should not stay active.

## 6. Add people

Admin, Members, Add member, then **Set password** on their row. Leave "Must change at next sign-in" ticked and give them the temporary password: the first thing they do is choose their own. Five wrong passwords in a row lock an account for 15 minutes; setting a new password unlocks it.

## 7. Catalyst Center

First check that the app can reach it (401 means "reachable, and it wants a password", which is the right answer):

```bash
docker compose exec backend python -c "import httpx; print(httpx.post('https://<catalyst center address>/dna/system/api/v1/auth/token', verify=False).status_code)"
```

Then in ILFMS open Catalyst Center check, Setup. Enter the address, user name and password, and press Test connection. Try a read-only Observer account first; if it is refused, the account needs a custom read-only role with API access. If the complaint is about the certificate, Catalyst Center is using one it made itself: untick "Check the certificate" to get going. Then press Check now and look at the three lists before adding anything.

This check was built from Cisco's documentation and has only met a stand-in. If something looks wrong (no devices, stacks not split into members, odd equipment types on new products, site names missing), note the message and the counts, never the password, and it can be corrected.

## 8. Backups

```bash
cd /opt/ilfms && ./backup.sh
```

writes `backups/ilfms_<date>.dump`, checks it can be read back, keeps the newest 30 and logs to `backups/backup.log`. Run it every day from cron (`crontab -e`):

```
15 12 * * * cd /opt/ilfms && ./backup.sh >/dev/null 2>&1
```

- The files are on the same disk as the database. Copy them off the server regularly, or put `BACKUP_DIR=/another/disk` in front of the command.
- A failed run is logged as `FAILED` with the reason.
- To put one back: `./restore.sh backups/ilfms_<date>.dump`.
- Once the server holds the master copy (D-120), set up the cron line above before doing any clean-up here: these files are then the only backups of the real data.
- To refresh the development PC with the server's data, copy a backup file to the PC and follow the README, "Refresh the PC from the server". Each refresh is also a copy kept off the server.

## 9. Updating

Publish the new version from the PC (step 1, "Each release"), then on the server:

```bash
cd /opt/ilfms && ./update.sh
```

It backs up the database (a file ending `_before-update.dump`, never removed automatically), refreshes the Docker file and scripts, downloads the new images and restarts. Database changes are applied by the start-up. `.env`, `certs/` and `backups/` are not touched.

**Which version is running:** from release 1.1.1 the app shows it at the bottom of the left menu ("Version 1.1.1"), and `./update.sh` prints the version it found and the version it left running. Releases up to 1.1.0 do not know their own number. For those, ask Docker: `docker inspect --format '{{ index .Config.Labels "org.opencontainers.image.version" }}' $(docker compose ps -q backend)`. The first update onto 1.1.1 still runs the old script, so the two version lines appear from the update after that.

To go back to an older version: set `ILFMS_VERSION=<that version>` in `.env`, then `./restore.sh` the `_before-update.dump` from that update, because the newer version may have changed the database.

## Later: single sign-on

Password sign-in and single sign-on work side by side. When Entra is available: Admin, Single sign-on, Add provider, with the "Public base URL" set to the address people use. The page shows the Entity ID and Reply URL to give to whoever sets up the Entra application. Each person's e-mail under Members must be the one Entra sends. Once everyone signs in that way, `LOCAL_LOGIN=false` in `.env` and `docker compose up -d` turns passwords off. Keep it on until then: it is the only way in.

## Things to know

- **Day-to-day commands**, from `/opt/ilfms`: `docker compose ps` (what is running), `docker compose logs -f backend` (what the app is saying), `docker compose restart backend`.
- **Never run `docker compose down -v`.** The `-v` deletes the database.
- **`.env` holds the secrets.** Keep a copy of `CREDENTIAL_ENCRYPTION_KEY` in a password manager. Without it the passwords typed into the app (Catalyst Center, Cisco, PortSight) have to be typed in again; nothing else is lost.
- **A second copy for testing** works the way PortSight's beta does: install again into another folder (`ILFMS_DIR=/opt/ilfms-test`) with another port. It gets its own database.
- **Nightly checks** (Cisco, PortSight, Catalyst Center) run inside the app at the hours set on their Setup screens, in US Eastern time unless `BUSINESS_TIMEZONE` is set in `.env`.
