# maas-roles: the machines of Battle Bots Poker

As of 2026-12-04. This repository installs and runs the two ThinkCentres still in the lab. The game itself is in
`~/src/battle-bots-poker` (read its `docs/README.md` first, and `docs/resume.md` to pick the project up again).
How MAAS, the NAS and this repository were set up, and the owner's ground rules, are in
`~/HANDOFF-maas-deploy.md` on the Claude Code VM.

Every script says in its first lines what it does and how to call it; this page says which one to use when.

## The machines

| Machine | Address | Role | What it does | Its data (on its own disk) |
| --- | --- | --- | --- | --- |
| thinkcenter-01 | 10.10.10.101 | poker | Production: the beta server, without `--dev`. Friends reach it over Tailscale, port 18080 only. | /var/lib/poker (poker.db, uploads) |
| thinkcenter-02 | 10.10.10.102 | watchlist | The market events and news page (`~/watchlist`), port 18090. Until 2026-11-20 it was the poker development server; that service is stopped and disabled, its files are kept. | /var/lib/watchlist (watchlist.db); /var/lib/poker (old test data) |

thinkcenter-03 (MAAS id pgxnbe, 10.10.10.103) was repurposed outside the lab on 2026-12-03 and deleted from MAAS on 2026-12-04; the record is in `notes/retired-thinkcenter-03.md`. Evolve has no machine until a new host is chosen. thinkcenter-01 and thinkcenter-02 are Intel i3-6100T (2 cores, 4 threads), 8 GB, a 256 GB disk. MAAS cannot switch them on or off: a
release or a deploy needs the owner at the power button.

The model server is not one of these roles. Since 2026-12-02 it is `compute-machine-01` (10.10.10.81:
Threadripper 3990X, Radeon VII capped at 200 W), rebuilt from a fresh deploy by hand with `compute/llama-server-setup.sh` (see
`compute/README.md`: what it sets up and what it cannot capture). The watchlist and the local agents use it at http://10.10.10.81:8080/v1. compute-machine-00
(10.10.10.100, the 5950X with the RX 6750 XT) serves two smaller models through llama-swap, and `ai.maas:8080` on lab-gateway routes all three models (`compute/README.md`, `compute/5950x-llama-swap-setup.sh`, `compute/ai-router-setup.sh`).

Where things are kept:

- **This VM**: the two git working copies, the built releases (`releases/`, not in git), and the Tailscale
  identity of each machine (`~/.local/share/maas-roles/tailscale/`, secrets, only here).
- **NAS, `network-archive-18TB/maas-deploy`**: a copy of this repository and the releases, written only by
  `./publish`. Each machine mounts it read-only at /mnt/deploy and installs from it.
- **NAS, `git/`**: the origin of the repositories (`nas:git/maas-roles.git`, `nas:git/battle-bots-poker.git`, `nas:git/watchlist.git`).
- **NAS, `network-archive-18TB/backups/battle-bots-poker`**: the backups (below).
- **NAS, `network-archive-18TB/backups/watch-list`**: the nightly copy of the watchlist database (thinkcenter-02).
- **Each machine**: its live data (the table above) and /etc/poker (word list, bot set, the operator token,
  which is made on the machine and never leaves it).

## Rules

- Never release or deploy the compute machines (`compute-machine-01`, before it `compute-machine-00`). A release erases a machine: `deploy-role` needs the owner's
  word every time.
- thinkcenter-01 changes only through `./promote`, and only when the owner says so.
- `./update-role thinkcenter-02` may be run at any time. The evolve procedures below are parked until a new host is chosen.
- Commit before `./publish`. No passwords, tokens or keys in this repository, the share or MAAS.
- No SSH option that skips the host key check; a new host key is recorded with `./trust-host`.

## What to run when

**A new version of the game to the development server**

    roles/poker/make-release            # builds ~/src/battle-bots-poker at its HEAD -> releases/poker/<commit>, 'current'
    ./update-role thinkcenter-02        # installs it in seconds; the restart cancels and refunds running games

**The development release to production**

    ./promote -n                        # what would happen, and how many people are playing
    ./promote                           # refuses while people are in a game (--now overrides)
    ./promote --rollback                # back to the release production ran before; a second one comes back

`releases/poker/production` is the release of production and only `promote` moves it. The player database is
never touched. A rollback to a release from before the bot set (before 2026-11-20) plays the set's bots as plain
bots; a release that changed the database layout cannot be rolled back.

**A new bot set from the evolution** (the 1,000 bots the servers field)

    roles/poker/fetch-bots              # newest finished generation; -g N for a chosen one
    (cd ~/src/battle-bots-poker && git commit deploy/bots.json)
    roles/poker/make-release && ./update-role thinkcenter-02      # then ./promote

fetch-bots prints the average prize and the variety of the set; read that line before the commit.

**The evolution**

Parked: the last host was thinkcenter-03, which left the lab on 2026-12-03
(`notes/retired-thinkcenter-03.md`). The `evolve` role, `roles/evolve/make-release`,
and `roles/poker/fetch-bots` stay in this repository. Point them at a new host
before running them again (`EVOLVE_HOST` for fetch-bots; set `EVOLVE` in `backup`;
add the hostname to the allow lists in `deploy-role`, `update-role` and `trust-host`).

When a host is chosen: `ssh ubuntu@<host> evolve-status` for generation, speed,
disk and the newest comparison; edit `roles/evolve/evolve.conf`, commit, and
`./update-role <host>`; a new bot build is `roles/evolve/make-release` then
`./update-role <host>`. The run goes on where it stopped after every restart.
It has no end: stop it with a setting or `sudo systemctl stop poker-evolve` on
the machine. A new RUN name starts a new run.

**The watchlist (market events and news page) on thinkcenter-02**

    roles/watchlist/make-release        # builds ~/watchlist at its HEAD -> releases/watchlist/<commit>, 'current'
    ./update-role thinkcenter-02        # installs it; the database and /etc/watchlist/watchlist.env are kept

The page is http://10.10.10.102:18090/ . The two secrets (the SEC contact address, the model server key) are in
/etc/watchlist/watchlist.env on the machine only. Since 2026-11-20 no machine is a poker development server:
`./promote` and the "development server" steps above do not work until one is chosen again (to give
thinkcenter-02 back: set `ROLE=poker` in /etc/homelab/deploy.env there, stop the two watchlist services, then
`./update-role thinkcenter-02`).

**Backups**

    ./backup --status                   # what the NAS holds, and the result of the last run
    ./backup production                 # a copy now (also: evolution, watchlist, all)

Cron on this VM runs `./backup all` at 03:30 every night (`./backup --install` puts the line back; the log is
`~/.local/share/maas-roles/backup.log`). No backup happens while this VM is off, and nothing sends a warning
when a night fails: look at `--status`. Not copied: the operator token, the Tailscale identities, the
development database. The restore steps are at the top of `backup`.

**A machine has to be installed again** (a new disk, a broken system)

    ./deploy-role <hostname> <role>     # ERASES the machine; the owner's word and the owner at the power button
    ./trust-host <hostname>             # records the new SSH host key (checks the network card MAAS knows)
    ./update-role <hostname>            # restores the Tailscale identity and runs the role

Then restore the data from the NAS (production: the newest `production/poker-*.db.zst`). A machine whose
Tailscale identity was restored keeps its Tailscale address and the shares to friends; without the saved
identity the owner signs it in again (`sudo tailscale up`) and shares it again.

## The owner does by hand

- TrueNAS and MAAS settings in their web pages.
- Power buttons of the ThinkCentres.
- Tailscale: signing a machine in, the access rule, the share links to friends.
