#!/usr/bin/env bash
# Runs inside the desktop's private message bus (started by script.sh).

# Do not start key agents; the job has no use for them.
xfconf-query -c xfce4-session -p /startup/ssh-agent/enabled -n -t bool -s false
xfconf-query -c xfce4-session -p /startup/gpg-agent/enabled -n -t bool -s false

# Blocks until the user logs out of the desktop or the job ends.
xfce4-session
