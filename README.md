# ood-config

Configuration, apps and branding for our Open OnDemand portal, "HIBU OnDemand": a web portal where people start
Jupyter, RStudio, VS Code or a Linux desktop as Slurm jobs, open example notebooks, browse their files and their
cloud drive, work with an AI agent, and see their usage, all from a browser.

Open OnDemand itself is installed from its official packages and is not modified. This repository holds only
what we add on top of it.

![How it fits together](docs/platform.svg)

## What is here

| folder | what |
|---|---|
| `apps/` | the interactive apps: `jupyter`, `rstudio`, `vscode`, `desktop`, and the `agent` button |
| `notebooks/` | example analysis notebooks, opened in Jupyter, VS Code or RStudio, and their list |
| `tools/` | `hibu`, the cluster from a terminal or from an AI agent; `hibu-agentctl` and `hibu-shell-wrapper`, the root and portal sides of agent sessions; `report/`, the style of reports |
| `branding/hibu/` | the HIBU OnDemand identity: palettes, top bar, landing page, our pages (usage, data and storage, AI agent, example notebooks, help), login page |
| `sites/<machine>/` | everything specific to one machine: Slurm config, portal config, settings, install scripts |
| `docs/` | how each part works, installing on another machine, and what we learned |

The only site so far is `sites/cglab-2`, a test install on a lab desktop with a single-node Slurm.

## Documentation

- [docs/features.md](docs/features.md): what each part does and which file to change.
- [docs/another-machine.md](docs/another-machine.md): installing on a new machine, step by step, with what has to
  be decided and adapted first.
- [docs/lessons.md](docs/lessons.md): what went wrong on the test install and what to do about it elsewhere.
- [docs/remote.md](docs/remote.md): for users, the cluster's job tools from an agent on their own computer.
- [docs/nas.md](docs/nas.md): connecting a NAS with one's own account there: for users, and for whoever runs the NAS.

## Installing on cglab-2

All scripts are run as root and say at the top what they do. They refuse to run on another machine, keep a dated
backup of what they replace, and can be run again.

Run them from a copy of the repository that only root can write to, not from the working copy on the shared
drive (see "The portal must only read files owned by root" in [docs/lessons.md](docs/lessons.md)):

```bash
sudo rsync -r --no-links --delete --exclude .git /path/to/ood-config/ /root/ood-config/
cd /root/ood-config
```

Then, in this order, on a fresh machine:

```bash
sudo bash sites/cglab-2/slurm/step1-slurm.sh                 # single-node Slurm, memory limits enforced
sudo bash sites/cglab-2/slurm/setup-accounting.sh            # job accounting (MariaDB + slurmdbd)
sudo bash sites/cglab-2/ondemand/step2-install.sh            # Open OnDemand packages
sudo bash sites/cglab-2/ondemand/fix-primary-group-name.sh   # see "Group names" in docs/lessons.md
sudo bash sites/cglab-2/software/install-software.sh         # see the table below
sudo bash sites/cglab-2/software/install-rclone.sh           # a current rclone, for the cloud in Files
sudo bash sites/cglab-2/agents/install-agents.sh             # AI agent sessions
sudo bash sites/cglab-2/ondemand/apply-portal-config.sh      # portal config, branding, apps, notebooks
```

The portal is then at `https://139.91.66.55`. Login is with the lab LDAP account, for members of the groups `cglab` and `cglab-friends`.
`sites/cglab-2/ondemand/diagnose.sh` only reads logs and state, for when something does not work.

### What each script installs, and when to run it again

| script | installs | run again after changing |
|---|---|---|
| `slurm/step1-slurm.sh` | Slurm, its config, cgroup limits | (once) |
| `slurm/apply-slurm-config.sh` | `slurm.conf`, `cgroup.conf` | those two files |
| `slurm/setup-accounting.sh` | MariaDB, slurmdbd, the accounts | (once; the account list is in the script) |
| `ondemand/step2-install.sh` | Open OnDemand and its login service | (once) |
| `software/install-software.sh` | shared conda and its environments (`jupyter`, `websockify`, `bio`, `analyses`, `flow-r`), the Jupyter kernels, Apptainer and the two images, the desktop and TurboVNC, code-server, the agent programs, Quarto and the report style, example data, **`hibu` and its settings in `/etc/hibu`** | `tools/hibu`, `tools/report/`, anything in `sites/cglab-2/agents/` except the `[agents]` limits, `software/kernels/` |
| `software/install-rclone.sh` | a current rclone in `/usr/local/bin` | (to update rclone) |
| `agents/install-agents.sh` | the agent session service, its helper and timer, the terminal wrapper | `tools/hibu-agentctl`, `tools/hibu-shell-wrapper`, `[agents]` in `limits.conf` |
| `ondemand/apply-portal-config.sh` | the portal's config, branding, pages, apps, notebooks, announcements; restarts the portal (everyone is logged out) | anything in `apps/`, `branding/`, `notebooks/`, `sites/cglab-2/ondemand/` |
| `software/install-test-model.sh` | optional: a small model on the CPU for trying agents without an account | (optional; `uninstall` removes it) |

In doubt, run `install-software.sh`, `install-agents.sh` and `apply-portal-config.sh`, in that order. Each skips
what is already there.

### After installing, check

1. Log in as an ordinary user, not the administrator.
2. Start Jupyter, RStudio, VS Code and the desktop once each and press Connect.
3. Apps, Example notebooks: open one in Jupyter and run it; run its last cell to make a report.
4. AI agent: start a session, ask it to submit a small job, close the tab, come back.
5. My HIBU: Usage, Data and storage.

## Not for production as it is

The test install has a self-signed certificate (so VS Code notebooks and panels do not open), an unencrypted
directory connection, limits sized for a shared desktop (8 CPUs and 12 GB for jobs), and it runs on a machine where
people also log in directly, which makes the agent session limits a guardrail and not a barrier. What a real
install needs is in [docs/another-machine.md](docs/another-machine.md).

There are no data and no secrets in this repository. Secrets (the session-cookie secret, the database password)
are generated on the machine by the scripts.
