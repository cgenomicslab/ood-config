# ood-config

Configuration, apps and branding for our Open OnDemand portal ("HIBU OnDemand"): a web portal where people
start Jupyter, RStudio or a Linux desktop as Slurm jobs, browse their files and see their usage, without a terminal.

Open OnDemand itself is installed from its official packages and is not modified. This repository holds only
what we add on top of it.

## What is here

| folder | what |
|---|---|
| `apps/` | our interactive apps: `jupyter`, `rstudio`, `vscode`, `desktop`, and the `agent` button |
| `tools/` | `hibu`: the cluster from a terminal or from an AI agent (submit a job, follow it, read its output), and AI agent sessions; `hibu-agentctl` and `hibu-shell-wrapper` are the root and portal sides of those sessions |
| `notebooks/` | example analysis notebooks people open in Jupyter, VS Code or RStudio, and their list |
| `branding/hibu/` | the HIBU OnDemand identity: colour palettes, the palette menu, landing page, usage page, login page, institute marks |
| `sites/<machine>/` | everything specific to one machine: Slurm config, portal config, install scripts |

The only site so far is `sites/cglab-2`, a test install on a lab desktop with a single-node Slurm.

## Installing on cglab-2

All scripts are run as root and say at the top what they do. They refuse to run on another machine, keep a dated
backup of every config file they replace, and can be run again.

In this order, on a fresh machine:

```bash
sudo bash sites/cglab-2/slurm/step1-slurm.sh              # single-node Slurm
sudo bash sites/cglab-2/slurm/setup-accounting.sh         # job accounting (MariaDB + slurmdbd)
sudo bash sites/cglab-2/ondemand/step2-install.sh         # Open OnDemand packages
sudo bash sites/cglab-2/ondemand/fix-primary-group-name.sh  # see "Group names" below
sudo bash sites/cglab-2/software/install-software.sh      # conda, containers, desktop, agents, hibu and its settings
sudo bash sites/cglab-2/agents/install-agents.sh          # AI agent sessions
sudo bash sites/cglab-2/ondemand/apply-portal-config.sh   # portal config, branding, apps
```

After that, the two scripts you run again are `apply-portal-config.sh` (after changing the portal config or the
landing page layout) and `sites/cglab-2/slurm/apply-slurm-config.sh` (after changing `slurm.conf` or `cgroup.conf`).
`sites/cglab-2/ondemand/diagnose.sh` only reads logs and state, for when something does not work.

The portal is at `https://139.91.66.55`. Login is with the lab LDAP account, for members of the group `cglab`.

## Changing things

- **Palettes:** edit `branding/hibu/palettes.yml`, then run `python3 branding/hibu/build-palettes.py`. It writes
  the files under `branding/hibu/public/` and adjusts text colours that are too faint to read.
- **Look:** `branding/hibu/public/hibu.css` and `hibu.js`.
- **Landing page blocks and the usage page:** `branding/hibu/dashboard/`.
- **Landing page layout, portal name:** `branding/hibu/ondemand.d/hibu.yml`.
- **Apps:** `apps/`.
- **`hibu`, its limits and rules:** `tools/hibu`, `sites/<machine>/agents/`. Needs `install-software.sh`.

Everything except the last needs `apply-portal-config.sh`. The portal does not read from this repository: the
scripts copy the branding, the apps and `hibu` into folders owned by root. The repository is on a network share
that other people can write to, and whatever the portal reads runs as the person who is logged in.

## Example notebooks

After changing anything here, run `install-software.sh` (the kernels, the example data and `hibu`) and `apply-portal-config.sh`
(the notebooks and the forms).

`notebooks/` holds worked examples that people open in Jupyter, VS Code or, for R, RStudio: flow
cytometry gating (R, flowCore), a first single-cell run (Python, Scanpy) and cell types of two
species compared through one-to-one orthologues. `notebooks/catalogue.tsv` lists them.
`apply-portal-config.sh` copies the folder to `/opt/hibu/notebooks`, owned by root. The portal's
*Notebooks* page (Apps menu) shows each one with buttons that open the Jupyter, VS Code or RStudio
form with that notebook and its software already chosen. The forms have the same choice under
*Example notebook*.

On launch the job copies the notebook's folder to `~/notebooks/<name>/`, or wherever the form says,
and opens it. This happens the first time only. If the folder is already there it is opened as it
is and never replaced, and the session's card and log say so. To start again from the original,
delete or rename the folder. The copying is done by `hibu notebook get NAME --to FOLDER` (and
`hibu notebooks` lists them), so it works the same from a terminal.

The notebooks run in the two shared environments, `/opt/conda/envs/analyses` and
`/opt/conda/envs/flow-r`. `install-software.sh` makes them Jupyter kernels, *Python (analyses)* and
*R (flow)*, in `/usr/local/share/jupyter/kernels`, where every JupyterLab on the machine finds them
(the container one is given the folder). VS Code needs its Jupyter extension, which the session
installs for the user the first time they open a notebook there. In RStudio, *R: R (flow)* runs
the sessions with the shared R instead of the image's own.

The three example apps that came before (`flow-report`, `singlecell-report`, `species-compare`)
are no longer installed; `apply-portal-config.sh` moves them to its backups folder.

## Reports

`hibu report NOTEBOOK` turns a notebook (`.ipynb`, or `.qmd`/`.Rmd`) into a PDF and one self-contained HTML
file, written to `results/report/` next to it. For a notebook it uses what is stored in the saved file and runs
nothing, so it takes seconds; `--run` runs it first, as a job, on a copy (not from inside the Jupyter container,
which cannot reach the queue). R Markdown and Quarto documents hold no results, so they are always run, with the
R named under `[report]` in `site.conf`. Quarto always works on a copy, so no file of the user's is replaced. `--hide-code` leaves the code out.
It is made with Quarto, which `install-software.sh` unpacks under `/opt/quarto-<version>` and which needs no
LaTeX; the style (A4, fonts, tables scaled to the page) is `tools/report/`, installed to `/opt/hibu/report`.
Sharing a report or a whole analysis is left to the institute's cloud drive, which already does it.

## The test model

`sites/cglab-2/software/install-test-model.sh` puts a small open model on the machine's CPU (llama.cpp server,
localhost only, capped at 4 cores and 7 GB), so that an agent can be tried without any account. The `[model]`
section of `site.conf` can offer it on the AI agent page as *Free test model* (OpenCode pointed at it for that
session only). Without a graphics card it is too slow to be of use, so it is switched off (`enabled = no`). The same section is the slot for a real model later: change the
endpoint and the model's name.

## Top bar

`nav_bar` and `help_bar` in `branding/hibu/ondemand.d/hibu.yml` replace the portal's default entries with five
menus: Apps, Files, Jobs, My HIBU (sessions, usage, data, AI agent) and Help. The *Files* menu names this
machine's storage places, so it is site-specific.

## Storage, data, help

Things the portal and `hibu` know about a machine are in `sites/<machine>/agents/`, installed to `/etc/hibu` by
`install-software.sh` (run it again after changing them):

- **`site.conf`**: the two help contacts, kept apart on the portal's *Help* page: `[help:portal]` for the portal
  itself and `[help:cluster]` for the cluster and its guide (mail links open the user's mail program with their
  user, time and running sessions filled in); and the storage places. The landing page's storage card and
  `hibu storage` show how full each is and how much is the user's: from the quota where the filesystem has one,
  otherwise measured in the background, at most once a day.
- **`reference.tsv`**: the reference data on the machine (genomes, databases, datasets). It is the *Data and storage* page
  of the portal and `hibu reference`, so that people and agents use what is there instead of downloading copies.
- **Shared tools**: `/opt/conda/envs/bio` (samtools, bcftools, bedtools, seqkit, FastQC, MultiQC). In a login
  shell: `conda activate bio`. In a job script: `source /opt/conda/etc/profile.d/conda.sh && conda activate bio`.
- **Announcements**: `sites/<machine>/ondemand/announcements.d/`, see the README.txt there. Needs
  `apply-portal-config.sh`.

## Connected storage

The portal's file browser can show storage that lives elsewhere, through `rclone`, and copy between any two
places (`remote_files_enabled` in `hibu.yml`). What a person has connected is in their own
`~/.config/rclone/rclone.conf`. So that nobody has to type `rclone` commands, the *Data and storage* page has
"Connect ..." buttons for the storages a site offers (`[connect:*]` in `site.conf`: the institute cloud, a network
share, another server). A button opens the portal's terminal, which asks for a user name and
a password, tests the connection and only then saves it; the same is `hibu storage connect`, with
`hibu storage list` and `hibu storage disconnect NAME`. Passwords never go on a command line or in an address;
they end up in the user's rclone file, mode 600, scrambled but not encrypted, which is how rclone works: root on
the machine, and backups of the homes, can read them. Removing a connection here does not cancel the password at
the service; that is done there. A new
connection shows in the file browser's menu after *Help, Restart Web Server*. Storage meant for everyone (an NFS
export) is not connected per person: the administrator mounts it and lists it under `[storage:*]`.

Copies made in the file browser pass through the portal machine and stop when the user's web server does; for a
large transfer, `hibu transfer SRC DST` runs it as a job. It never deletes, and never replaces a file that is
already there: one that differs is reported in the job's log, the rest is copied, and the job ends as failed so
that it is noticed.

Dropbox, Google Drive and OneDrive are in the code but switched off (`cloud_logins = no`). Their login answers on
a port of the machine that every local user can reach, and on a machine where other people have a login, one of
them could capture it. They can be offered on a machine that only administrators log in to.
`sites/cglab-2/software/install-rclone.sh` installs a current rclone next to Ubuntu's old one (needed for large
files on the institute cloud). Sharing with other people is done from the institute cloud itself.

**How storage elsewhere is offered now.** No password is typed into the portal. A Nextcloud, such as the institute's
cloud, is connected by approval at the cloud itself (`[grant:*]` in `site.conf`): the Data page's Connect button
opens the cloud's own page, the person logs in there and presses Grant access, and the cloud gives the portal a
key of its own making, which the person can cancel at the cloud. That key is kept in the person's own rclone
file (scrambled, not encrypted; root can read it). The cloud then opens in Files like a folder.
Everything else (a NAS's web page, Dropbox, Google Drive) is a plain link to that service (`[link:*]`). The
password-typing dialogue described above is still in `hibu` but every offer for it is switched off.

## Agents

The portal holds no keys and knows no AI provider. Everyone uses their own account with whatever agent they
choose (Claude Code, Codex, an open one against a local model), in the terminal of a VS Code session or anywhere
else. What we provide is the part that is the same for all of them:

- **`tools/hibu`** submits and follows Slurm jobs as the user: `hibu submit "command" --cpus 2 --mem-gb 2 --hours 1`,
  then `hibu status`, `hibu log <id>`, `hibu cancel <id>`, `hibu queue`, `hibu limits`, `hibu usage`. Any agent that
  can run a shell command can use it. `hibu mcp` offers the same functions over the Model Context Protocol, for
  agents that load tools that way. It needs only Python 3 and Slurm.
- **`sites/<machine>/agents/rules.md`** is what an agent is told about the machine: send heavy work to the queue,
  size jobs honestly, stay in the project folder, leave data alone. `hibu rules` prints it, and agents connected
  over MCP receive it when they start.
- **`sites/<machine>/agents/limits.conf`** caps what one job submitted through `hibu` may ask for.
- **`~/.config/hibu/instructions.md`** is the user's own: what they write there is added to the rules their agents
  receive (the first 32 kB).

Jobs submitted through `hibu` have names starting with `hibu-`, so they can be told apart in the records.

`install-software.sh` installs four agent programs for everyone, `claude` (Claude Code), `codex` (OpenAI Codex),
`qwen` (Qwen Code) and `opencode` (OpenCode), and puts `hibu` on the path. `hibu setup` connects `hibu` to the agents through each
agent's own `mcp add` command; each user runs it once, and an agent session does it for its own tool the first
time. The matching VS Code extensions (Claude Code, Codex, Qwen
Code Companion, Continue, Cline) are in the open extension registry that the browser VS Code uses.

**Agent sessions.** An agent is not a compute job: it uses little itself and should outlive a browser tab. So it
runs on the portal's machine, outside Slurm, and Slurm stays for the jobs it submits. The **AI Agent** button
leads to a page where the user picks a tool (Claude Code, Codex, Qwen Code, OpenCode) and a folder; the session
opens in the portal's terminal and keeps running. The rules are kept by the system, not by the user's own tools:

- one session per user, as a systemd unit `hibu-agent@USER.service` with a CPU and memory limit that covers
  everything the agent runs on that machine;
- it ends 3 days after its start or its last renewal, and after 14 days at most; a new one can be started
  straight away and, with Claude Code, Codex and Qwen Code, can continue the earlier conversation;
- users start, renew and stop their own session through a small root helper (`tools/hibu-agentctl`, via sudo);
  a timer stops expired sessions; every start, renewal and stop is recorded, a stop with CPU time and peak memory;
- the page lists everyone's sessions (without folders) and recent use per user.

The numbers are in `[agents]` in `sites/<machine>/agents/limits.conf`; `sites/<machine>/agents/install-agents.sh`
installs the pieces. From a terminal the same is `hibu agent`, `hibu agent --renew`, `--stop`, `--status`, and
`hibu agents`. The limits are strict only on a machine people cannot otherwise log in to; on cglab-2, where they
can, they are a guardrail. An agent can also be used inside a VS Code session, where it ends with the session.

**From your own computer.** `hibu remote add NAME HOST` makes a cluster's job tools available to the agents on
your laptop or another server: it registers a tool server `hibu-NAME` in Claude Code, Codex, Qwen Code and OpenCode whose calls
are passed to `hibu mcp` on the cluster over SSH. Only `hibu` is needed on both sides (on the cluster it can live
in your own `~/bin`; then add `--hibu bin/hibu`, a path from your home there). Linux and macOS only. For a host
with a port or other SSH options, make an entry in `~/.ssh/config` and use its name. A cluster that asks for a password and a one-time code is logged
in to once by the person, `hibu remote login NAME`; SSH keeps that connection open and the agent's calls reuse
it. It closes after 8 hours without use (`--hours`), or when the computer sleeps for more than a few minutes;
after that a call fails with a message asking the person to log in again. Know what the open connection is:
anything running as you on that computer, the agent included, can use it to open a full shell on the cluster,
not only to call these tools. The tools are a convenience for the agent, not a restriction on it. Paths in those tools are paths on the cluster,
and nothing is copied between the two machines. `hibu remote status`, `logout`, `remove`.

A local model needs no change here: Qwen Code and the open-source extensions can be pointed at any
OpenAI-compatible endpoint, which is how a model served on our own GPUs would appear.

## Things to know

- **Group names.** The lab LDAP and Ubuntu both have a group called `users`, with different ids. Open OnDemand
  starts each user's web server by group name and ends up with the wrong one, and the dashboard returns 403.
  `fix-primary-group-name.sh` gives the LDAP group a second, unique local name (`ldapusers`). The same will be
  needed on any lab machine that uses this LDAP.
- **Desktop app.** We use our own (`apps/desktop`), not the one that ships with Open OnDemand. On a machine where
  people also log in at the screen, the shipped one shares their live desktop session and empties their
  `~/.config/autostart`.
- **Usage per group.** The usage page sums Slurm's job records and shows only totals per group. It relies on Slurm
  letting every user read all job records, which is the default. On a cluster that hides them, the totals have to
  come from a summary filled by a read-only account; `group_totals` in
  `branding/hibu/dashboard/initializers/hibu_usage.rb` is the one place to change.
- **Secrets** are generated on the machine by the scripts (session-cookie secret, database password) and are not
  in this repository.
- **VS Code needs a certificate the browser trusts.** With the self-signed one of a test install, VS Code itself
  works (files, terminal), but notebooks, previews and extension panels do not open: browsers refuse the mechanism
  behind them on untrusted sites. Use Jupyter for notebooks there, or add the certificate to the browser's trusted ones.
- **Not for production as it is:** self-signed certificate, unencrypted LDAP, and limits sized for a shared desktop
  (8 CPUs, 12 GB).

## Where the data are

There are no data in this repository. The container images (Jupyter, RStudio) and the conda environments are
installed locally by `install-software.sh` under `/opt`.
