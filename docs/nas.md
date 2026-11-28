# Connecting a NAS with your own account

For storage that has accounts of its own, separate from the cluster's: a lab's Synology, another server. Each
person connects their own account there and chooses which folder to see in the portal's Files app. Nothing is
shared between people by the portal: what someone sees is what their account at the NAS may see.

No password is typed into the portal or kept by it. The portal makes a key for the person, the person adds the
public half to their account at the NAS, and takes it away there when they want the connection to end.

This is different from storage the administrator mounts for everyone (`[storage:*]` in `site.conf`), which
needs the same accounts on both sides. Use a mount for a share that a whole group may see in the same way, and
this for per-person access with accounts that do not match.

## For users

On the portal: **My HIBU, Data and storage**, the card with the NAS's name.

1. **Make a key.** Give your user name *at the NAS* (it need not be your name here) and press *Make a key*. The
   page shows one long line starting with `ssh-ed25519`: that is the public half of your key.
2. **Add it at the NAS.** Log in to the NAS in your browser, open your `home` folder in File Station, make a
   folder called `.ssh` in it, and in that a file called `authorized_keys` containing that one line and nothing
   else. (File Station has no "new text file": make the file on your computer and upload it, or install
   Synology's Text Editor package.) Where the page offers *Add the key to my NAS home*, press that instead; it
   is offered where your NAS home is also available on the portal machine.
3. **Check.** Back on the page, press *Check*. If the NAS refuses the key, see the table below.
4. **Choose a folder.** Press *Choose a folder*, click through to the one you want, and press *Connect this
   folder*. Give it a name if you like. You can connect several folders of the same NAS.
5. **Help, Restart Web Server**, once. The folder is then in the *Files* menu, and files can be copied between
   it and your folders on the cluster.

A connected folder is a view: it sets where Files starts. It is not a restriction. Your key opens everything
your account at the NAS may see.

To end it: *Remove* next to the folder under *Connected storage*. When the last folder of a NAS is removed, the
key is deleted from the portal machine. Then delete its line from `.ssh/authorized_keys` at the NAS (it ends in
`hibu-portal ...`); where your NAS home is available on the portal machine, the portal does that for you.

| What the page says | What to do |
|---|---|
| does not answer on port 22 | file transfer over SSH (SFTP) is off at the NAS, or blocked on the way. Ask the NAS's administrator. |
| the NAS did not accept the key | the line is not in `home/.ssh/authorized_keys` exactly; or the user name is not your account there; or your home folder there can be written to by others, which the administrator has to change (below). |
| the server is not the one this site knows | the NAS's identity changed, or something else answers at its address. Do not go on; write to the portal's help address. |

For large transfers use `hibu transfer NAME:folder /full/path` (or the other way round): it runs as a job and
never deletes.

## For the administrator of the NAS (Synology, DSM 7)

Once per NAS:

1. **SFTP on.** Control Panel, File Services, FTP tab: tick *Enable SFTP service*, port 22. Leave FTP and FTPS
   off. This is not the SSH terminal service.
2. **User homes on.** Control Panel, User & Group, Advanced: *Enable user home service*.
3. **Firewall**, if on: allow port 22 from the portal machine.

Once per person:

4. **SFTP allowed for the account.** Control Panel, User & Group, the user, Edit, Applications: SFTP, Allow.
5. **The home folder must not be writable by others.** A Synology home carries the NAS's own permission list,
   and the SSH service then treats it as writable by everyone and ignores keys in it. The File Station
   permission dialog cannot change this. Over SSH, as an administrator of the NAS:

   ```
   sudo chmod 755 /volume1/homes/USER          # for a directory user: /volume1/homes/@LH-.../NN/USER-UID
   ```

   This replaces the permission list of that one folder with plain permissions (owner writes, others read).
   The folders inside keep theirs.

Where the NAS's home folders are also mounted on the portal machine with the same accounts (as on the test
machine), each person can do step 5 and place the key from the portal page themselves (`home_here` in
`site.conf`).

## For the administrator of the portal

One section per NAS in `sites/<machine>/agents/site.conf`:

```
[nas:cglab-nas]
label = CGLab NAS
host = 139.91.66.51
port = 22
fingerprint = SHA256:...
groups =
home_here =
note = The lab's Synology, with your own account there.
```

- The name after `nas:` is the default name in Files. `host` and `port` are as reached from the portal machine;
  check with `nc -vz HOST 22` from there first.
- `fingerprint`: the NAS's identity, from `ssh-keyscan -t ed25519 HOST | ssh-keygen -lf -`, compared with what
  the NAS itself shows. With it, nothing else is accepted under that address. Without it, the identity seen when
  a person makes their key is recorded and checked from then on.
- `groups`: offer the card only to members of these groups on the cluster. A convenience; access is decided at
  the NAS.
- `home_here`: only where the NAS's home folders are mounted on the portal machine with the same accounts.
  The person's own folder, with `{user}` and `{uid}`.

Run `install-software.sh` (it installs `site.conf` and `hibu`) and `apply-portal-config.sh`. The portal machine
needs `ssh-keygen` and `ssh-keyscan` (the OpenSSH client) and the current rclone from `install-rclone.sh`.

## How it works, and what to know

- `hibu storage nas-start` makes an ed25519 key pair in `~/.config/hibu/nas/` (mode 600, no passphrase: the
  Files app has to use it unattended) and records the NAS's host key. `nas-check` tries it. `nas-connect` adds
  an rclone *alias* to the person's `~/.config/rclone/rclone.conf` that points at one folder over SFTP with
  that key. The Files app reads that file. `hibu storage disconnect` removes it.
- Root on the portal machine can read the key, as with anything kept there. Unlike a password, the key opens
  only file transfer at that NAS and is withdrawn by deleting one line there.
- Only file transfer is used at the NAS; no commands are run there (`shell_type = none`).
- The connection is pinned to one host key type. rclone otherwise fails with "knownhosts: key mismatch" on a
  NAS that has several, when only one was recorded.
- Copies made in the Files app pass through the portal machine.
- Tested on one Synology (DSM 7, accounts from a directory) from the test machine. The Files app itself with
  such a connection was not yet tried by an ordinary user at the time of writing.
