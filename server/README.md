# Server: maintainer operations

This is the runbook for Rami's existing deployment, not a portable installer.
For a new server, start with [the self-hosting guide](../docs/self-hosting.md).
The scripts contain live domains, an SSH alias, Keychain services and backup paths;
adapt a separate inventory before running them. The live config also includes
unrelated reverse-proxy routes and Apple push credentials by reference.

The Matrix server (Synapse) and the bridges run on the Oracle machine (`ssh oracle`).
[matrix-docker-ansible-deploy](https://github.com/spantaleev/matrix-docker-ansible-deploy)
(the playbook) installs them. Ansible runs it from the Mac. Every change on the server
goes through the playbook or a playbook in this folder; manual commands there only read.

| Path | What it is |
|---|---|
| `setup.sh` | Installs Ansible (uv), gets the playbook at its pinned commit and its roles, and writes `vars.yml` from the Keychain. Safe to run again. |
| `playbook.sh` | Runs the playbook's `setup.yml` against our inventory. Takes the usual `ansible-playbook` flags. |
| `register-user.sh` | Registers a Matrix user with a random password that only the Keychain keeps. |
| `pull-backup.sh` | Copies the server's dumps, media and signing key to the Mac (`~/Backups/multiplexer-server`). Only reads on the server. |
| `install-backup-pull.sh` | Runs `pull-backup.sh` every day at 21:30 with launchd. Run it again after a change to `pull-backup.sh`. |
| `remove-unused-sessions.py` | Signs out a user's sessions that have no name and were never used (`uv run`). |
| `inventory/hosts` | The server: `matrix.ramimaalouf.com`, reached through `Host oracle` in `~/.ssh/config`. |
| `inventory/host_vars/matrix.ramimaalouf.com/config.yml` | All settings. In git, no secrets. |
| `inventory/host_vars/matrix.ramimaalouf.com/vars.yml` | Server secrets, including configured APNs key material. Gitignored; `setup.sh` writes it. Its shape: `vars.example.yml`. |
| `vendor/` | The playbook checkout. Gitignored. |
| `notes/` | What we found on the server (`inventory.md`, T0.1). |

## Set up the Mac

```sh
./server/setup.sh
ansible -i server/inventory/hosts all -m ping   # answers "pong"
```

- For a new server only, the first run is `./server/setup.sh --create-secrets`. It makes
  the two secrets in the Keychain. Without the flag, a missing secret stops the script, so
  a server that runs never gets new secrets by mistake.
- Ansible 2.21 cannot ask about an unknown SSH host key. If Ansible says
  `Host key verification failed`, run `ssh oracle` once and verify its fingerprint
  through the provider console before accepting the key.

## Run the playbook

```sh
./server/playbook.sh --tags=install-all,ensure-matrix-users-created,start   # install or update
./server/playbook.sh --tags=self-check                                      # all green when it works
./server/register-user.sh <admin-user> multiplexer-matrix admin                     # a user, password in the Keychain
```

To update the playbook: change `playbook_commit` in `setup.sh`, read the playbook's
`CHANGELOG.md` since the old commit, raise `matrix_playbook_migration_validated_version`
in `config.yml` if it asks, run `./server/setup.sh`, then install.

## Secrets

All in the Mac's login Keychain. Never in git, chat or logs.

| Service | Account | What |
|---|---|---|
| `multiplexer-server` | `matrix_homeserver_generic_secret_key` | The playbook makes most other secrets from it. |
| `multiplexer-server` | `postgres_connection_password` | PostgreSQL's main user. Changing it later needs manual work. |
| `multiplexer-matrix` | See local `.local/accounts.md`. | Real Matrix account password. |
| `multiplexer-test-account` | `@test1:ramimaalouf.com`, `@test2:ramimaalouf.com` | Test users for the app. |
| `multiplexer-apns` | `key`, `key-id` | The sandbox APNs key (`.p8`, base64) and its Key ID, for Sygnal. |
| `multiplexer-apns` | `production-key`, `production-key-id` | The separate production APNs key (`.p8`, base64) and its Key ID, for TestFlight and App Store push. |

The real account ID and Universal Clipboard password lookup command are in
`.local/accounts.md` at the repository root (local only, ignored by git).

## Backups

- **What:** a gzip dump of each database (Synapse and each bridge) every day at 00:00 UTC,
  and at each start of the `matrix-postgres-backup` container. The playbook's `postgres-backup`
  role, set in `config.yml`.
- **Where:** on the server, in `/matrix/postgres-backup/data/{last,daily,weekly}/`. It keeps 7
  daily dumps and 2 weekly ones, no monthly. The files of one dump are hard links, so they use
  its space once. First dump (2026-10-28): 42 MB in total.
- **Secret:** the bridges' dumps hold their login sessions (the WhatsApp link, an Instagram
  session). The folder is readable only by the `matrix` user and root; never copy a dump to
  git or chat.
- **Off the server** (since 2026-11-03): `pull-backup.sh` copies the dump folder, the media
  store (photos, videos; 1.5 GB) and Synapse's signing key to `~/Backups/multiplexer-server`
  on the Mac, every day at 21:30 (launchd, `install-backup-pull.sh`; at wake when the Mac
  slept). The copy holds the same secrets, so it stays out of git and synced folders; Time
  Machine copies it. Log: `~/Library/Logs/multiplexer-server-backup.log`. A failed pull shows a
  macOS notification. Run it now: `launchctl kickstart gui/$(id -u)/com.ramimaalouf.multiplexer.server-backup`.
- **Restore** (not tested): on a new server, the playbook with the Keychain's secrets; Synapse's
  signing key into `/matrix/synapse/config/` and the media store into
  `/matrix/synapse/storage/media-store/` before Synapse starts; then the dumps with the
  playbook's `docs/importing-postgres.md`. After restoring a dump older than
  the server's state, truncate Synapse's `e2e_one_time_keys_json` table before Synapse starts
  (the playbook's `docs/maintenance-postgres.md`).

## Push (Sygnal)

- **What:** Sygnal sends Synapse's pushes for the iPhone to Apple (APNs). `config.yml` turns it
  on with `com.ramimaalouf.multiplexer.ios.dev` (APNs sandbox, development builds),
  and `com.ramimaalouf.multiplexer.ios` (APNs production, TestFlight and App Store),
  team `3V2UU7RRK9` and topic `com.ramimaalouf.multiplexer`. Each environment has
  its own key restricted to that topic.
- **Where:** `https://sygnal.ramimaalouf.com/_matrix/push/v1/notify`. DNS: Cloudflare
  `CNAME sygnal -> matrix.ramimaalouf.com`, DNS only.
- **The key:** in the Keychain (`multiplexer-apns`, see Secrets). `setup.sh` copies it into
  `vars.yml`; the playbook writes it to `/matrix/sygnal/data/apns-key.p8` (mode 0600, user
  `matrix`). The production key is written separately to
  `/matrix/sygnal/data/apns-production-key.p8` with the same owner and mode.
  The playbook also keeps a copy of `vars.yml` in `/matrix/vars.yml` (mode 0660,
  user `matrix`), as for the other secrets. A new key: replace the Keychain items, run
  `setup.sh`, then install.

### Suppressing bridge setup and imported history

[mux_push.py](mux_push.py) filters outgoing HTTP pushes for the two Mux app IDs.
It leaves the timeline, unread state, Matrix push rules, other clients and
badge-only updates unchanged. The [pinned bridge](https://github.com/mautrix/go/blob/744963f88e51/bridgev2/portalbackfill.go#L609)
imports history into Synapse as ordinary messages with their original timestamps.
By the time Sygnal receives an event ID, it cannot tell when the message was sent.

For Instagram, LinkedIn and WhatsApp the filter checks the local bridge account,
room creator and `m.bridge` state. It skips the bot's initial invite in the first
minute and messages from that bridge's users dated more than a minute before
the room was created. The minute protects a new incoming message that caused
room creation. History inside that minute can still alert, and a first message
delayed longer than a minute before creation can be missed. Push retries do not
age a message into history. The filter also recognizes the bridge's two explicit
success notices for Matrix-initiated chats. Help and failure notices still pass.

Synapse 1.164.0 has no public callback for filtering a single HTTP push.
The module uses its [pusher factory](https://github.com/element-hq/synapse/blob/v1.164.0/synapse/push/pusher.py)
before pushers start. On another version it leaves delivery unchanged. Recheck
the factory, module load order, Python mount path and bridge namespaces before
changing the version guard and test dependency. Room lookup failures forward
the push. The module logs neither message content nor identifiers.

Run `uv run server/test_mux_push.py -v` locally. It exercises the pinned Synapse
pusher against a recording gateway with synthetic events. For a scheduled
rollout on the existing deployment, run the following from the configured Mac.
Keep both install tags together so the module is on disk when Synapse restarts.
The inventory includes the module digest to pick up code-only updates.

```sh
./server/playbook.sh --tags=install-synapse,install-aux,restart-group --extra-vars=group=synapse
./server/playbook.sh --tags=self-check
```

Check that Synapse loaded `mux_push.MuxPush` without a filter warning, then verify
a fresh push with the designated test accounts. To roll back, restore the prior
inventory module, bind mount and auxiliary file entries and repeat both commands.
The unused file may stay on disk. Existing devices need no pusher re-registration.

## Network

The infrastructure and firewall observations below describe the maintainer's
deployment and past inspections. They are not a current audit of every service
on that host. Restrict SSH to administration addresses in a new deployment.

- **Names.** User IDs are `@name:ramimaalouf.com`. Synapse runs at `matrix.ramimaalouf.com`.
  This can never change after the first install.
- **DNS** (Cloudflare): `A matrix -> 192.18.154.172`, proxy off ("DNS only"). No `AAAA`:
  the server has no public IPv6. No `element` record: Element Web is off.
- **Delegation.** The website (`~/Documents/code/web/portfolio`, Vercel) serves
  `/.well-known/matrix/server` and `/.well-known/matrix/client` from
  `public/.well-known/matrix/`. They must equal the files that Synapse's side generates
  (`https://matrix.ramimaalouf.com/.well-known/matrix/...`); the self-check compares them.
  `ramimaalouf.com` answers 301 to `www.ramimaalouf.com`. Synapse and matrix-rust-sdk
  (Element X, our app) follow it; a browser client (Element Web, Element Desktop) does not,
  because the 301 has no CORS header. In a browser client, enter `www.ramimaalouf.com` or
  `matrix.ramimaalouf.com` as the server; the user ID stays `@name:ramimaalouf.com`.
- **Registration leaves a session.** The playbook's `register_new_matrix_user` signs the new
  user in once. `register-user.sh` then runs `remove-unused-sessions.py`, which signs out every
  session of that user with no name that was never used.
- **Oracle security list** (the cloud firewall, set by Rami in the console): region
  `ca-toronto-1`, VCN `vcn-20250515-0038` > Security > Default Security List > Security
  rules. Ingress from `0.0.0.0/0`, all stateful: TCP 22, 80, 443 (old, "run n8n publicly"),
  and since 2026-10-27 TCP 8448, UDP 443 and UDP 8448 (Matrix). Also Oracle's default ICMP
  rules. To rebuild on a new VCN, add the same rules.
- **Host firewall:** none is active. `/etc/iptables/rules.v4` has REJECT rules, but
  nothing loads them: `iptables-persistent` was removed on 2025-08-11, so the
  `netfilter-persistent` service has no plugins. The live `INPUT` chain is empty (policy
  ACCEPT). Docker adds only its own `FORWARD` and `nat` rules. So the host needs no change
  for 80, 443 and 8448.
