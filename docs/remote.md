# Using the cluster from an agent on your own computer

`hibu remote` gives the agents on your laptop, or on another server, the same job tools they would have in a
session on the portal: submit a job, follow it, read its output, cancel it, see the queue, the limits and the
rules of the machine. The calls travel over your own SSH login. The portal is not involved.

This has been tried on the test machine against itself, and not yet from many different computers. Read
"What to know before using it" below.

## What you need

- Linux or macOS, with Python 3 and `ssh`. Not Windows (WSL should work, not tried).
- SSH access to the cluster from where you are: the institute network or its VPN.
- At least one agent program on your computer: Claude Code, Codex, Qwen Code or OpenCode.

## Set up, once

`HOST` is the cluster's login host and `USER` your user name there. `NAME` is a short name of your choice.

```bash
mkdir -p ~/bin
scp USER@HOST:/usr/local/bin/hibu ~/bin/hibu
chmod +x ~/bin/hibu

~/bin/hibu remote add NAME HOST --user USER
```

`remote add` registers a tool server called `hibu-NAME` in each agent program it finds, and says which. If you
have an entry for the cluster in `~/.ssh/config` (a key, a port, a jump host), use that entry's name as `HOST`
and leave out `--user`.

`hibu` is one file. It does not update itself: after it changes on the cluster, copy it again.

## Each time

```bash
~/bin/hibu remote login NAME      # asks for your password (and one-time code, where there is one)
~/bin/hibu remote status
```

Then start a new session of your agent and ask, for example:

> Using the hibu-NAME tools, show the cluster's limits and queue, then submit a job that runs
> `hostname; sleep 30` with 1 CPU and 1 GB, and follow it until it finishes.

The job appears on the portal like any other, with a name starting with `hibu-`: under Jobs while it is queued or
running, and under My HIBU, Usage afterwards, marked there as submitted from an agent on your own computer.

When you are done:

```bash
~/bin/hibu remote logout NAME
```

The connection also closes by itself after 8 hours without use (`--hours` on `login` changes that, up to 24),
and when the computer sleeps for more than a few minutes. After that a call fails at once with a message asking
you to log in again; the agent cannot log in for you.

## What to know before using it

- **Paths are paths on the cluster.** A job's folder defaults to your home there. Nothing is copied between
  your computer and the cluster; move files yourself.
- **The open connection is a full login, not a restricted one.** While you are logged in, anything running as
  you on your computer can run any command on the cluster as you: the agent, and any other program. The job
  tools are a convenience for the agent, not a limit on it.
- **An agent acts on what it reads.** A file, a web page or a job's output can contain instructions that steer
  it. Keep the agent's permission prompts on for shell commands, and do not leave it in an approve-everything
  mode with the connection open.
- **What the agent reads leaves the institute.** Job output and file listings the agent looks at are sent to
  the provider of the tool, as with the online tools on the portal.
- **The limits `hibu` applies are guidance.** The real limits are the scheduler's.
- **A laptop left open and logged in is a logged-in session on the cluster.** Log out when you finish.

## Commands

```
hibu remote add NAME HOST [--user USER] [--hibu PATH]   add a cluster and register its tools in your agents
hibu remote login NAME [--hours N]                      log in once; the connection stays open
hibu remote status                                      clusters added, and whether you are logged in
hibu remote logout NAME                                 close the connection
hibu remote remove NAME                                 forget the cluster and remove its tools
```

`--hibu PATH` is for a cluster where `hibu` is not installed for everyone: copy it to your home there
(for example `~/bin/hibu`) and give the path from your home (`--hibu bin/hibu`).

## When something does not work

| message | meaning |
|---|---|
| `Not logged in to NAME` | The connection closed. Run `hibu remote login NAME` in a terminal. |
| `NAME did not run hibu` | `hibu` is not on the PATH there. Add the remote again with `--hibu PATH`. |
| `NAME did not answer within 90 seconds` | The network or the cluster is slow. If it was a submission, check the job list before submitting again. |
| the agent does not list the tools | Start a new session of the agent; tool servers are read at start. |
| `Could not log in` | Check `ssh USER@HOST` by itself first. |
