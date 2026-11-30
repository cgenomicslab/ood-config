# What we learned on the test install

Each entry: what happened, why, and what to do on the next machine. Most cost hours the first time.

## Security

**The portal must only read files owned by root.** Open OnDemand runs each person's web server as that person,
and that server executes the apps, pages and settings it finds. Ours were first linked from the working copy on
a network share that every user could write to, so any user could have changed what runs as any other user.
Now the scripts copy everything into root-owned folders (`/etc/ood`, `/var/www/ood/apps/sys`, `/opt/hibu`,
`/usr/local/bin`) and never link. Run the scripts themselves from a root-owned copy too (`/root/ood-config`),
for the same reason: a root script on a shared drive can be edited by others between reading and running.
Files in `/etc/ood/config/ondemand.d` are evaluated as code, so they must be root-owned as well.

**Check the shared drives themselves.** The network shares on the test machine were mode 777 without the
sticky bit: anyone can delete or replace anyone's files. Nothing in the portal can fix that; it is a setting
of the export.

**Network disks trust the machine that mounts them.** With ordinary NFS (`sec=sys`) the server believes the
user number the client sends. Root on any machine that may mount the disk can become any user (`su`), so
"root squash" protects nobody's files. Keep the list of machines in each export short, and never `*`. A NAS
reached with a person's own key ([nas.md](nas.md)) is different: there the NAS itself checks who is asking.

**The portal is not a privacy layer.** It shows a person what they could see in a terminal. Where home or work
folders are readable by others, they are readable in the Files app as well. Where Slurm shows all jobs, the
portal does too. Settle this on the cluster, not in the portal.

**Sessions must listen only where the portal reaches them.** An interactive app that listens on all addresses
with a weak password is open to everyone on the network. Ours bind to the node's own address, with a one-time
password or token per session. In `before.sh`, a variable the main script needs must be exported: the main
script runs as a child process. A missing `export` on the bind address stopped three apps from starting.

**Jupyter and the portal's address.** Jupyter refuses requests whose origin it does not expect. The portal
passes the browser's own Host to the session, so the test has to be made with the address people really type.
After a hardening step tested with the machine's name, every connection through the portal returned
*403 Forbidden*, because people use the IP address. With a bare IP, Jupyter needs `allow_remote_access` on top
of `allow_origin`; with a proper host name it does not. A real host name removes this whole problem.

**Self-signed certificates break VS Code.** VS Code itself opens, but notebooks, previews and extension panels
need a browser mechanism (service workers) that is refused on sites with an untrusted certificate. Get a real
certificate before offering VS Code for notebooks.

**No passwords through the portal.** A first version asked for the cloud password in a terminal and stored it
in the person's rclone file. It worked, and it was the wrong design: passwords typed into a third place, visible
on a bad prompt, and stored where root can read them. A Nextcloud offers approval at the cloud itself
(Login Flow v2), which gives the portal a key the person can cancel there; that is what is used now. Two
details: the cloud's answer can be fetched once only, so it is saved the moment it arrives and a retry continues
from it; and the name people log in with is not always the id in the file paths, so the id is asked from the
cloud.

**Cloud logins (Dropbox, Google Drive) on a shared machine.** The transfer tool's login for these answers on a
fixed port of the machine. Where other people have a login on that machine, one of them can listen there first
and capture it. Not offered. They would also need an app registration of the institute's own with each provider.

**Agent session limits are real only without another way in.** The limits are kept by systemd, outside the
user's reach. But where people can also log in by SSH, they can run the same agent outside the limits. On
such a machine the limits are a guardrail.

**The desktop app shipped with Open OnDemand** shares the person's live desktop session on a machine where they
also sit at the screen, and it emptied `~/.config/autostart`. We use our own (`apps/desktop`), which starts a
separate session and leaves the person's settings alone. Removing its settings is not enough: the app stays
under All Apps, as a second "Desktop". `apply-portal-config.sh` closes its folder to everyone but root
(`HIDDEN_APPS`), which is Open OnDemand's own way of hiding an app, and does so again after a package update.

**The `docker` group is root.** Several users were in it on the test machine. Agent sessions are denied the
Docker socket, but that only covers sessions.

## Open OnDemand

**Group names.** The directory and Ubuntu both had a group called `users`, with different ids. Open OnDemand
starts each person's web server by group *name*, gets the wrong one, and the landing page answers 403.
`fix-primary-group-name.sh` gives the directory's group a second, unique local name. Check on every machine
that uses a directory: `getent group users` and `id <user>`.

**The terminal on a phone.** The portal's terminal takes every touch for itself, so a phone never shows its
keyboard. `branding/hibu/public/shell-touch.js` adds a hidden text field that takes the typing, a row of keys
(Esc, Tab, Ctrl+C, arrows, Enter) and a panel for copy and paste. It is loaded by one line that
`apply-portal-config.sh` adds to Open OnDemand's terminal page, the only file of theirs we touch; the script
adds it again after a package update. Test it with a phone emulated in a browser's developer tools, not by
narrowing a window. Even so, a phone is for looking at jobs and files, not for working in a terminal.

**The Develop menu doubles the apps.** A person in `DEV_USERS` who has links in `~/ondemand/dev` sees each of
those apps twice under All Apps, the second marked "Sandbox App". Nobody else does. Remove the links, or the
person from `DEV_USERS`.

**Things read once, at start.** A person's web server reads the settings, the apps and the list of connected
storage when it starts. After a change, *Help, Restart Web Server* (or the restart the script does). A cloud
connected a minute ago is not in the Files menu until then.

**Form fields that depend on each other** (`data-set-*`, `data-hide-*`) work only with `bc_dynamic_js: true`.
Without it the form looks right and silently does nothing. Keep a fallback in the job script for anything that
matters.

**Forms cannot be pre-filled from a link.** To open an app's form with a notebook chosen, each form has a small
`form.js` that reads the choice from the address.

**A broken card must not break the page.** Each card catches its own errors and shows nothing. Every call to an
outside program from a page has a time limit; results that are slow to get (group totals, storage sizes) are
cached or measured in the background.

**Count sessions and jobs apart.** An interactive session is a Slurm job. A landing page that says "1 job
running" for a person with only Jupyter open confuses them. Jobs submitted by the portal's own apps are counted
as sessions only.

**Containers see only what they are given.** RStudio and the container Jupyter run in images: shared data
(`/opt/hibu`, the conda environments, the kernels) must be bound into them at the same paths, or the notebook
fails with "not a valid file" on a path that exists outside.

**One R for RStudio and Jupyter.** Rather than installing packages twice, RStudio is told to use the conda R
(`--rsession-which-r`). The packages of the image's own R are then not seen, so offer the choice in the form.

**Memory in the forms.** Ask Slurm for GB x 1000 MB, and set the node's memory in round thousands. Asking in
GiB makes the largest form value just exceed the node, and the job waits forever with no message in the portal.

## Slurm on one machine

- Leave memory for the system. 16 GB machine: 12 GB to Slurm, the rest for the portal, the desktop and agent
  sessions (4 GB each, by systemd).
- Enforce memory with cgroups from the start (`ConstrainRAMSpace`), or the first heavy notebook takes the
  machine down.
- Accounting (slurmdbd) is needed for anything about usage or efficiency. Set it up before people start, since
  earlier jobs are not recorded.
- Default sizes matter more than maximums: people press Launch. 1 CPU and 6 GB for notebooks was the choice
  here; with 12 GB that is two sessions at a time.

## Agent sessions

**Not Slurm jobs.** A first version ran the agent as a job. It then needed a time limit, could not be renewed
by its user, counted against job limits, and held a slot while doing nothing. An agent needs little and should
outlive the browser tab; what needs the cluster is the work it submits. So sessions run on the portal machine
under systemd, and Slurm stays for jobs.

**Rules have to be kept by root.** A session the user starts with their own `tmux` can be changed by the user.
The session is a system unit; the user asks a small root helper (through sudo) to start, renew or stop it, and
a timer ends expired ones. `/run` is mounted `noexec`: a launcher written there has to be started as
`bash file`, or the unit fails with "control process exited" and nothing else.

**Closing the tab does not end the session.** That is the point, and also why there is a time limit: sessions
are forgotten. The page says what is running and has Renew and Stop.

**Tell people what leaves the building.** Every tool that runs online sends what the agent reads to its
provider. This is said on the page next to each tool, not in a policy somewhere.

**A model on the CPU is not usable.** A small open model on 4 cores took far too long to answer even a
greeting. The slot for a site model is kept for one served from a graphics
card.

## Notebooks and reports

**Examples, not pipelines.** A first version had "analysis apps": a form, a job, a finished report. People
wanted to see and change the steps. Notebooks they open, with the settings at the top of each step, were what
was wanted, plus one command to turn the result into a PDF.

**Never write next to the user's notebook under its own name.** The report tool first rendered in place and
cleaned up afterwards, which could have removed a file of the same name. It now renders a hidden, tagged copy
and only ever creates `results/report/`.

**Pin what breaks.** `pynndescent` 0.7 broke the neighbour search in the Scanpy version installed; it is
pinned below 0.7. Scrublet's automatic threshold needs `scikit-image`. Run each notebook top to bottom after
every environment change.

**The YAML header of a Quarto file is not code.** Running it with Ctrl+Enter in RStudio gives
"invalid argument to unary operator". The files say so at the top.

**Jupyter in a container cannot submit jobs.** It does not see Slurm. `hibu report --run` therefore works from
the shared-environment Jupyter and from a terminal, not from the container one.

## Storage

- Storage for everyone is mounted by the administrator and listed in `site.conf`; per-person connections are
  for personal clouds only.
- The NAS could not be reached for file access from the portal machine (only its web page), which looked like a
  wrong password for an hour. Test reachability before asking for credentials.
- Ubuntu's rclone is years old and fails on large files with a current Nextcloud. Install a current one beside
  it, pinned by checksum.
- Measuring how much of a shared filesystem is one person's takes minutes without quotas. It runs in the
  background once a day, never while a page waits.
- Conda environments in home folders fill quotas quickly. Shared environments and container images in a shared
  place are the answer to offer first.

**A NAS with its own accounts: a key per person, not a mount and not a password.** A mount needs the same
user numbers on both sides; a cluster with its own directory will not have them. A password would have to be
stored. Synology offers neither an approval step like the cloud's nor tokens rclone can use, but its SFTP
service accepts keys, and the account at the NAS then decides what is seen. Three things cost time: a Synology
home folder carries the NAS's own permission list, the SSH service treats that as "writable by everyone" and
silently ignores the key until someone runs `chmod 755` on the folder (the File Station dialog cannot do it);
File Station cannot create a text file, so placing the key is awkward without a mount; and rclone refused the
connection with "knownhosts: key mismatch" until the connection was pinned to the one host key type recorded.
See [nas.md](nas.md).

## Working method

- Every script can be run twice, keeps a dated backup of what it replaces, checks its host, and ends with a
  check of what it did. This paid for itself many times.
- Secrets are made on the machine by the scripts and never enter the repository.
- Test as an ordinary user after every install. Three of the worst problems were invisible to the
  administrator.
- Test what people will really do: the real address, a fresh folder, a closed tab, two things at once.
- Build less. Sharing, a password dialogue and automated report apps were built and removed. Ask what the
  institute already has (here: a cloud that does sharing) before building it.
