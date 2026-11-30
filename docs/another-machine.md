# Installing on another machine

Everything specific to a machine is in `sites/<machine>/`, plus a few lines marked `SITE` in `apps/` and in
`branding/hibu/ondemand.d/hibu.yml`. A new machine gets its own `sites/<name>/`, started as a copy of
`sites/cglab-2/`. The scripts were written and tested on Ubuntu 24.04 with Open OnDemand 4.2 and Slurm 23.11;
on another distribution the package steps have to be rewritten, the rest carries over.

Read [lessons.md](lessons.md) first. Most of what is below is there because something went wrong once.

## 1. Decide before starting

| question | why it matters |
|---|---|
| Which machine runs the portal, and can people log in to it by SSH? | Agent sessions run on the portal machine. Their limits are strict only where people cannot log in another way. |
| Is there a cluster already? | Then skip `slurm/` entirely. The portal needs the Slurm commands and config of that cluster, the same users, and the same home and data paths as the compute nodes. |
| Can the compute nodes be reached from the portal machine on high ports? | Interactive apps listen on the node; the portal connects the browser to them. |
| How do people log in? | The portal checks passwords against a directory (LDAP here) through its own login service. A second factor needs a different login service (see lessons). |
| A host name and a certificate that browsers trust | Without one, VS Code notebooks and panels do not open, and people are trained to click through warnings. |
| Can users read each other's files, jobs and processes? | The portal shows people only what they could see in a terminal. It is not a privacy layer. Check home and work folder permissions and Slurm's `PrivateData` first. |
| Where do shared software and images live, and how big may they be? | `install-software.sh` puts about 10 GB under `/opt`. On a cluster this is a shared path that every node sees. |
| Which storage should people see? | Storage places for everyone are mounted by the administrator and listed. The portal mounts nothing. |
| Who answers help mail? | Two addresses: one for the portal, one for the cluster. |

## 2. Make the site folder

```bash
cp -r sites/cglab-2 sites/NAME
grep -rn "cglab-2\|cglab2\|139\.91\.\|cglab" sites/NAME apps branding/hibu/ondemand.d
```

The second line lists what to adapt. In detail:

**Every script** begins with a check of the host name (`hostname -s`), so that it cannot be run on the wrong
machine by mistake. Change it in each script of the new folder.

**`ondemand/ood_portal.yml`**: `servername` (the address people type), the certificate paths, the directory
server, its base and the filter that says who may log in, and the text on the login page.

**`ondemand/clusters.d/<cluster>.yml`**: rename the file; its name is the cluster's id. Set the host and the
paths of the Slurm commands and config. The same id appears in each app's form (`cluster:` in
`apps/*/form.yml*`, marked `SITE`) and in `hibu.yml`.

**`ondemand/apply-portal-config.sh`**: `DEV_USERS` (who gets the Develop menu, normally nobody on a production
machine) and the list of apps to install.

**`apps/jupyter/template/before.sh.erb`**: `PORTAL_ORIGIN`, the portal's address as the browser sees it.
Jupyter refuses every connection if this is wrong (see lessons).

**`apps/*/template/script.sh.erb` and `form.yml.erb`**: paths of the conda environment, the container images, the
folders made visible inside containers, the notebooks folder, and the limits of the forms (maximum CPUs, memory,
hours: keep them at or below what the partition allows).

**`branding/hibu/ondemand.d/hibu.yml`**: the Files menu (storage places of the machine), the cluster guide link
in the Help menu, the portal's title.

**`agents/site.conf`**: help contacts, storage places, the institute cloud, each NAS people may connect with
their own account ([nas.md](nas.md)), links, the R used for reports, the model slot. **`agents/limits.conf`**: job limits for `hibu` and the rules for agent sessions.
**`agents/rules.md`**: what agents are told; rewrite the parts about partitions, storage and what is forbidden.
**`agents/reference.tsv`**: reference data that are really on the machine.

**`slurm/`** (only for a single machine without a cluster): `slurm.conf` has the node's CPUs and memory. Leave
memory for the system, the desktop and agent sessions: on a 16 GB desktop, 12 GB go to Slurm.

**`software/install-software.sh`**: versions and checksums are pinned in the script. On a cluster, decide which
parts apply: the compute nodes need the conda environments, the images, Apptainer, TurboVNC and the desktop
packages, code-server and Quarto at the same paths as the portal machine, or on a shared filesystem.

## What this asks of the cluster's Slurm

On an existing cluster the scheduler belongs to its administrators, and the portal should ask as little of it
as possible. This is the whole list. Nothing here is changed by the portal's scripts on a cluster that already
has Slurm; each item is a request to its administrators.

| what | needed for | without it |
|---|---|---|
| Slurm commands and config on the portal machine, same users and paths | everything | no portal |
| Job accounting (slurmdbd) | the Usage page, efficiency figures | no usage figures; the rest works |
| Usage sampling (`JobAcctGatherType`) | CPU and memory actually used | usage shows reservations only |
| Memory limits enforced (cgroups) | sessions that cannot take a node down | a heavy notebook can |
| Users may read all job records (the default; no `PrivateData=jobs,usage`) | totals per group on the Usage page | replace three methods with a prepared summary (features.md, Usage) |
| `AccountingStoreFlags=job_comment` | "Submitted from" on the Usage page | the page falls back to job names: portal session, `hibu`, or other |

The last one is the only setting that exists purely for this portal, so it is the one to discuss and not to
assume. What it does: Slurm then stores the comment of every job, from every user, in the accounting database
(a short text column; comments are otherwise dropped when a job ends). What to weigh:

- It applies to all jobs on the cluster, not only the portal's. Users who already put text in `--comment`
  will have it kept, and visible to whoever may read job records.
- It needs a change to `slurm.conf` and `scontrol reconfigure` (or a restart of the controller, depending on
  the version). Running jobs are not affected. [Check against the cluster's own Slurm version.]
- The label is self-declared and proves nothing (features.md, Usage).

If the answer is no, leave the line out. Nothing else changes, and the portal needs no other edit.

## 3. Install

Run from a copy that only root can write to (see lessons, "The portal must only read files owned by root"):

```bash
sudo rsync -r --no-links --delete --exclude .git /path/to/ood-config/ /root/ood-config/
cd /root/ood-config
```

Then, in order. Each script says at the top what it does and what it leaves alone.

1. `slurm/step1-slurm.sh`, `slurm/setup-accounting.sh`: only without an existing cluster. Accounting is needed
   for the usage page and for the efficiency figures.
2. `ondemand/step2-install.sh`: Open OnDemand and its login service. Creates the session secret on the machine.
3. `ondemand/fix-primary-group-name.sh`: only if the directory has a group whose name also exists locally with
   another id (see lessons, "Group names"). Check with `getent group <name>` and `id <user>`.
4. `software/install-software.sh`: long (downloads, conda). Safe to run again; it skips what is there.
5. `software/install-rclone.sh`: before anyone connects the cloud.
6. `agents/install-agents.sh`: needs `hibu` from step 4 and `tmux`.
7. `ondemand/apply-portal-config.sh`: last, because it restarts the portal and checks what the others installed.

## 4. Check, as an ordinary user

Not as the administrator, and not as someone in special groups: most surprises were permissions.

1. Log in. The landing page shows the cards on the right with real numbers.
2. Jupyter, RStudio, VS Code, Desktop: start each, press Connect, open a terminal inside and run `hostname`,
   `nproc`, and something that uses more memory than asked (it should be stopped by Slurm).
3. Example notebooks: open each in Jupyter and Run All; the last cell writes `results/report/`.
   The flow one also in RStudio with *R (flow)*.
4. Files: home, work space, shared storage; upload and download a file.
5. Data and storage: connect the cloud, find it in the Files menu after *Help, Restart Web Server*, copy a file
   each way.
6. AI agent: start, ask for a small job, close the tab, come back, Renew, Stop. Then check
   `systemctl status 'hibu-agent@*'` and `/var/log/hibu-agent/history.jsonl`.
7. Usage: the job from step 6 appears with its efficiency.
8. As a second user: confirm that the first user's folders, session and files cannot be opened.

`ondemand/diagnose.sh USER` collects the logs that matter when a step fails.

## 5. Before real users

- A certificate browsers trust, and an encrypted connection to the directory.
- Slurm limits that are enforced by Slurm (QOS or partition limits per user). `hibu`'s own limits only guide.
- No direct logins on the portal machine for ordinary users, if agent session limits are to mean anything.
- Home and work folders closed to other users; decide `PrivateData` in Slurm (and then replace the two
  per-group methods of the usage page, see features.md).
- Nobody outside the administrators in the `docker` group or with other ways to become root.
- Backups of `/etc/ood`, `/etc/hibu`, `/etc/slurm` and the accounting database.
- The help addresses exist and are read.
- Tell people what leaves the institute: every online AI tool sends what the agent reads to its provider.

## 6. Keeping it up to date

Edit in the working copy, commit, copy to `/root/ood-config` with the `rsync` line, run the script named in
the README's table. `apply-portal-config.sh` logs everyone out of the portal page for a moment; running
sessions and jobs are not touched. Open OnDemand itself is updated with the system's packages; read its
release notes first, because our pages and top bar use its settings and a few of its page helpers, and
then repeat the checks of section 4.

## 7. Adding a person

Nothing is run in the person's own account. On cglab-2 the steps are these; elsewhere the names differ, the
steps do not.

1. **Directory group.** The portal lets in the groups named in the login filter of
   `ondemand/ood_portal.yml`: here `cglab` and `cglab-friends`. Lab members go in `cglab`. Guests and testers
   go in `cglab-friends`: they get the portal, not the lab's shared folders.
2. **Job account**, so that their jobs are counted under a group on the Usage page. Either run
   `slurm/setup-accounting.sh` again (it reads the groups), or add the one person:
   `sacctmgr -i add user NAME Account=cglab-friends`.
3. **Home folder.** It is made at the first SSH or desktop login, not by the portal. Without SSH:
   `mkhomedir_helper NAME 077`, as root.
4. **Work folder.** The person makes it: `mkdir -p /data/nfs.P8/$USER`.
5. A login shell of `/bin/bash` in the directory, or the portal's terminal opens a bare `sh`.

A change of groups in the directory can take up to an hour to be seen on a machine (`nscd -i group` as root
clears it), and a person has to log out and in again to get a new group.
