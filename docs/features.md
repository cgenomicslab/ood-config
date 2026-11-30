# What each part does, and where to change it

Open OnDemand is not modified. Everything here is added through its own extension points (apps, settings,
page blocks, extra pages, a custom stylesheet and script) or sits beside it (`hibu`, agent sessions).

The portal does not read from this repository. The install scripts copy the apps, the branding, the notebooks
and `hibu` into folders owned by root. So a change shows only after the script named for it in the README's table
has been run again.

## Apps

`apps/jupyter`, `apps/rstudio`, `apps/vscode`, `apps/desktop`. Each is a form (hours, CPUs, memory) that becomes a
Slurm job; the browser is then connected through the portal to the compute node.

- Defaults: 1 CPU and 6 GB for Jupyter, RStudio and VS Code; 2 CPUs and 2 GB for the desktop. Memory is asked
  for as GB x 1000 MB, so that the form's maximum fits a node whose memory is set in round thousands.
- Jupyter offers three kinds of software: the shared environment, a container, or the user's own conda
  environment. RStudio runs from a container image, with a choice of R: the image's own, or the shared conda
  one, *R (flow)*.
- The desktop is our own app, not the one shipped with Open OnDemand (see docs/lessons.md). Theirs is hidden:
  `HIDDEN_APPS` in `sites/<machine>/ondemand/apply-portal-config.sh`.
- Each session listens only on the address the portal reaches it at, and has a one-time password or token.
- Site-specific lines are marked `SITE` in the files.

## Example notebooks

`notebooks/` holds worked examples: flow cytometry gating (R, flowCore), single-cell basics on the PBMC 3k dataset
(Python, Scanpy), and cell types of two species compared through one-to-one orthologues. `notebooks/catalogue.tsv`
lists them, and `notebooks/README.md` describes their style, so that others can add theirs in the same way.

- The *Example notebooks* page (Apps menu, under Analyses) shows each one with buttons that open the Jupyter,
  VS Code or RStudio form with that notebook chosen. The forms have the same choice under *Example notebook*.
- On launch the job copies the notebook's folder to `~/notebooks/<name>/`, or wherever the form says, and opens
  it. Only the first time: a folder that is already there is opened as it is and never replaced. To start again
  from the original, delete or rename the folder. The copying is `hibu notebook get NAME --to FOLDER`.
- They run in two shared conda environments, `/opt/conda/envs/analyses` and `/opt/conda/envs/flow-r`, which
  `install-software.sh` registers as Jupyter kernels, *Python (analyses)* and *R (flow)*, in
  `/usr/local/share/jupyter/kernels`. Package lists with comments are in `sites/cglab-2/software/analyses/`.
- The pictures on the page are `branding/hibu/public/notebooks/<name>.png`.

## Reports

`hibu report NOTEBOOK` turns a notebook (`.ipynb`, or `.qmd`/`.Rmd`) into a PDF and one self-contained HTML file
in `results/report/` next to it. Each example notebook ends with a cell that does this.

- For a notebook it uses what is stored in the saved file and runs nothing, so it takes seconds. `--run` runs it
  first, as a job, on a copy. `--hide-code` leaves the code out.
- R Markdown and Quarto documents hold no results, so they are always run, with the R named under `[report]` in
  `site.conf`. In RStudio the Render button does the same.
- It is made with Quarto, unpacked under `/opt/quarto-<version>`; no LaTeX is needed. The style is `tools/report/`.
- Quarto always works on a copy of the notebook, so no file of the user's is changed or replaced.

## Storage and data

Settings are in `sites/<machine>/agents/site.conf` (installed to `/etc/hibu`):

- **`[storage:*]`**: the storage places of the machine. The landing page's storage card, the *Data and storage*
  page and `hibu storage` show how full each is and how much is the user's: from the quota where the filesystem
  has one, otherwise measured in the background, at most once a day. Storage meant for everyone (an NFS export, a
  lab NAS) belongs here: the administrator mounts it and lists it. The Files menu in `hibu.yml` names the same
  places.
- **`[grant:*]`**: a Nextcloud, such as the institute's cloud, that people connect by approval at the cloud
  itself. The page's Connect button opens the cloud's own page; the person logs in there and presses Grant
  access; the cloud gives the portal a key of its own making, which the person can cancel at the cloud. The cloud
  then opens in Files like a folder, and files can be copied between it and the cluster. No password is typed
  into the portal. The key is kept in the person's own `~/.config/rclone/rclone.conf`, mode 600, scrambled but
  not encrypted: root on the machine can read it.
- **`[nas:*]`**: a NAS or server with accounts of its own (a lab's Synology), which each person connects with
  their own account there, over SFTP with a key the portal makes for them. They add the key's public half at the
  NAS, choose a folder, and it opens in Files. No password; the NAS decides what the account sees; `groups`
  limits who is offered which NAS. Steps for users and for the NAS's administrator are in [nas.md](nas.md).
- **`[link:*]`**: plain links to other services (a NAS's web page, Dropbox, Google Drive), opened in a new tab.
- **`reference.tsv`**: reference data on the machine (genomes, databases, datasets), shown on the *Data and
  storage* page and by `hibu reference`, so that people and agents use what is there.

The file browser shows a connected cloud through rclone (`remote_files_enabled` in `hibu.yml`).
Copies made there pass through the portal machine and stop when the user's web server does. For a large
transfer, `hibu transfer SRC DST` runs it as a job: it never deletes, and never replaces a file that is already
there unless `--replace-changed` is given; a file that differs is reported in the job's log and the job ends as
failed so that it is noticed. `install-rclone.sh` installs a current rclone next to Ubuntu's old one.

Someone who sets up rclone for themselves sees their own storage in Files too; the portal is not involved.

Shared command-line tools are in `/opt/conda/envs/bio` (samtools, bcftools, bedtools, seqkit, FastQC, MultiQC).
In a login shell: `conda activate bio`. In a job script:
`source /opt/conda/etc/profile.d/conda.sh && conda activate bio`.

## Usage

The *Usage* page shows the user's jobs with what they used of what they reserved, and totals per group, for a
chosen period and per month. It reads Slurm's job records with `sacct`. The per-group tables rely on Slurm
letting every user read all job records, which is the default; on a cluster that hides them, `group_totals`,
`group_months` and `group_origins` in `branding/hibu/dashboard/initializers/hibu_usage.rb` are the methods to replace with
a summary filled by a read-only account.

On the landing page, interactive sessions are counted as sessions and not also as jobs.

**Where a job was submitted from.** The page shows, for each of the user's jobs and as a small total, where it
came from:

| shown as | meaning |
|---|---|
| Portal session | Jupyter, RStudio, VS Code or the desktop, started from the portal |
| Agent session (tool) | an AI agent session on the portal machine |
| Agent on own computer (program) | an agent on a laptop or another server, through `hibu remote` |
| Agent, outside a session (program) | an agent that loaded the `hibu` tools elsewhere, for example in a VS Code terminal |
| hibu, in a portal session (app) | `hibu` typed inside a portal session |
| hibu, in a terminal | `hibu` typed in a terminal |
| hibu | through `hibu`, origin not recorded (see below) |
| Direct (sbatch) | anything else |

`hibu` knows how it was called and writes it into the job's comment (`sbatch --comment=hibu:...`,
`job_origin` in `tools/hibu`). Two things to know:

- **It needs one setting in Slurm.** Slurm keeps job comments in its records only with
  `AccountingStoreFlags=job_comment` in `slurm.conf`. Without it nothing breaks: the comment is still set on the
  job while it is queued and running, but it is not kept afterwards, and the page falls back to the job's name,
  which tells portal sessions, `hibu` and everything else apart and no more. See
  [another-machine.md](another-machine.md), "What this asks of the cluster's Slurm".
- **It is what the submitter says about itself.** Anyone can submit a job with any comment, or without `hibu`.
  It gives a picture of how the cluster is used. It is not a basis for limits, charging or blame.

Each person sees the label on their own jobs. A table per group, *where jobs were submitted from*, counts jobs of
all users by origin, without names and without the tool; it is visible to everyone, like the other group tables,
and is filled by `group_origins`, the third method that reads everyone's job records.

## Agents

The portal holds no keys and knows no AI provider. Everyone uses their own account with the tool they choose.
What we provide is the part that is the same for all of them.

**`tools/hibu`** submits and follows Slurm jobs as the user: `hibu submit "command" --cpus 2 --mem-gb 2 --hours 1`,
then `hibu status`, `hibu log <id>`, `hibu cancel <id>`, `hibu queue`, `hibu limits`, `hibu usage`. Any agent that
can run a shell command can use it. `hibu mcp` offers the same as an MCP server (Model Context Protocol, the
common way agents load tools; it is not a skill, which would be instructions for one particular agent); `hibu setup`
registers it in Claude Code, Codex, Qwen Code and OpenCode for the current user. It needs only Python 3 and
Slurm. Jobs submitted through it have names starting with `hibu-`.

- `sites/<machine>/agents/rules.md` is what an agent is told about the machine; `hibu rules` prints it, and
  agents connected over MCP receive it when they start.
- `[jobs]` in `limits.conf` caps what one job submitted through `hibu` may ask for. It guides and does not
  enforce: an agent with a shell can call `sbatch` itself. Real limits belong in Slurm.
- `~/.config/hibu/instructions.md` is the user's own: what they write there is added to the rules their agents
  receive (the first 32 kB).

**Agent sessions.** An agent is not a compute job: it uses little itself and should outlive a browser tab. So it
runs on the portal's machine, outside Slurm, and Slurm stays for the jobs it submits. The *AI agent* page offers
the tools (Claude Code, Codex, Qwen Code, OpenCode) and a folder; the session opens in the portal's terminal and
keeps running.

- One session per user, as a systemd unit `hibu-agent@USER.service` with a CPU and memory limit (2 CPUs, 4 GB)
  that covers everything the agent runs on that machine.
- It ends 3 days after its start or its last renewal, and after 14 days at most. A new one can be started
  straight away and, with Claude Code, Codex and Qwen Code, can continue the earlier conversation.
- Users start, renew and stop their own session through a root helper (`tools/hibu-agentctl`, via sudo); a timer
  stops expired sessions; every start, renewal and stop is recorded, a stop with CPU time and peak memory.
- The page lists everyone's sessions, without folders, and recent use per user. Renew and Stop are buttons there.
- A panel beside the agent shows the session's time, what it is using on the machine, the user's jobs and the
  cluster's load. F2 hides and shows it.
- Every online tool carries a line saying that what the agent reads is sent to its provider, outside the
  institute. `[model-coming]` in `site.conf` shows a model that is announced but not there yet.

The numbers are in `[agents]` in `limits.conf`; `install-agents.sh` installs the pieces. From a terminal:
`hibu agent`, `hibu agent --renew`, `--stop`, `--status`, and `hibu agents`. The limits are strict only on a
machine people cannot otherwise log in to.

**From your own computer** (how-to for users: [remote.md](remote.md)). `hibu remote add NAME HOST` makes a cluster's job tools available to the agents on a
laptop or another server: it registers a tool server `hibu-NAME` whose calls are passed to `hibu mcp` on the
cluster over SSH. Only `hibu` is needed on both sides (on the cluster it can live in your own `~/bin`; then add
`--hibu bin/hibu`). Linux and macOS only. A cluster that asks for a password and a one-time code is logged in to
once by the person, `hibu remote login NAME`; SSH keeps that connection open and the agent's calls reuse it. It
closes after 8 hours without use. Know what the open connection is: anything running as you on that computer,
the agent included, can use it to open a full shell on the cluster. The tools are a convenience for the agent,
not a restriction on it. Paths in those tools are paths on the cluster; nothing is copied between the machines.

**The site's own model.** `[model]` in `site.conf` is the slot for a model served by the institute: an address
and a name, and it appears on the AI agent page as a choice that needs no account. `install-test-model.sh` puts
a small model on the machine's CPU to try this with; without a graphics card it is too slow to be of use, so the
slot is switched off on cglab-2.

## Look and pages

- **Palettes:** edit `branding/hibu/palettes.yml`, then run `python3 branding/hibu/build-palettes.py`.
- **Look:** `branding/hibu/public/hibu.css` and `hibu.js`.
- **Phones:** the rules for narrow screens are at the end of `hibu.css` (top bar, menu, tables, the Files
  list). The terminal's keyboard, key row and copy and paste are `branding/hibu/public/shell-touch.js`
  (see docs/lessons.md, "The terminal on a phone").
- **Top bar, landing page layout, portal name, extra pages:** `branding/hibu/ondemand.d/hibu.yml`. The five menus
  (Apps, Files, Jobs, My HIBU, Help) replace the portal's default entries; the Files menu names this machine's
  storage places.
- **Cards and pages:** `branding/hibu/dashboard/views/widgets/`, with the code behind them in
  `branding/hibu/dashboard/initializers/hibu_usage.rb`. Most of them call `hibu` and show its answer.
- **Help:** two parts kept apart on the Help page, with contacts from `[help:portal]` and `[help:cluster]` in
  `site.conf`.
- **Announcements:** `sites/<machine>/ondemand/announcements.d/`, see the README.txt there.
- **Login page:** `branding/hibu/login-theme/` and the texts in `sites/<machine>/ondemand/ood_portal.yml`.
