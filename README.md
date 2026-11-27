# ood-config

Configuration, apps and branding for our Open OnDemand portal ("HIBU OnDemand"): a web portal where people
start Jupyter, RStudio or a Linux desktop as Slurm jobs, browse their files and see their usage, without a terminal.

Open OnDemand itself is installed from its official packages and is not modified. This repository holds only
what we add on top of it.

## What is here

| folder | what |
|---|---|
| `apps/` | our interactive apps: `jupyter`, `rstudio`, `vscode`, `desktop` |
| `tools/hibu` | the cluster from a terminal or from an AI agent: submit a job, follow it, read its output |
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
sudo bash sites/cglab-2/software/install-software.sh      # conda, Apptainer, XFCE, TurboVNC
sudo bash sites/cglab-2/ondemand/apply-portal-config.sh   # portal config, branding, apps
```

After that, the two scripts you run again are `apply-portal-config.sh` (after changing the portal config or the
landing page layout) and `sites/cglab-2/slurm/apply-slurm-config.sh` (after changing `slurm.conf` or `cgroup.conf`).
`sites/cglab-2/ondemand/diagnose.sh` only reads logs and state, for when something does not work.

The portal is at `https://139.91.66.55`. Login is with the lab LDAP account, for members of the group `cglab`.

## Changing things

- **Palettes:** edit `branding/hibu/palettes.yml`, then run `python3 branding/hibu/build-palettes.py`. It writes
  the files under `branding/hibu/public/` and adjusts text colours that are too faint to read.
- **Look:** `branding/hibu/public/hibu.css` and `hibu.js`. A page reload is enough.
- **Landing page blocks and the usage page:** `branding/hibu/dashboard/`. Needs *Help → Restart Web Server* in
  the portal.
- **Landing page layout, portal name:** `branding/hibu/ondemand.d/hibu.yml`. Needs `apply-portal-config.sh`,
  because the portal only reads this file when it is owned by root.
- **Apps:** `apps/`. A new session picks up the change.

On cglab-2 the branding and the apps are linked into the portal, not copied, so most changes need no root step.
That is fine for a test machine and wrong for a real service: there, copy them.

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

Jobs submitted through `hibu` have names starting with `hibu-`, so they can be told apart in the records.

`install-software.sh` installs three agent programs for everyone, `claude` (Claude Code), `codex` (OpenAI Codex)
and `qwen` (Qwen Code), and puts `hibu` on the path. Each user then runs `hibu setup` once, which connects `hibu` to
the agents through each agent's own `mcp add` command. The matching VS Code extensions (Claude Code, Codex, Qwen
Code Companion, Continue, Cline) are in the open extension registry that the browser VS Code uses.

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
- **Not for production as it is:** self-signed certificate, unencrypted LDAP, and limits sized for a shared desktop
  (8 CPUs, 6 GB).

## Where the data are

There are no data in this repository. The RStudio container image is at
`/data/nfs.P8/shared/containers/rocker-rstudio-4.sif`; the Jupyter image and the conda environments are installed
locally by `install-software.sh` under `/opt`.
