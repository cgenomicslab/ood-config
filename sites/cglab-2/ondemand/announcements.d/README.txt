Announcements shown at the top of every page of the portal's dashboard.

Put a file here and run apply-portal-config.sh; remove the file and run it again to take the
announcement down. Only files ending in .md or .yml are shown.

  maintenance.md      plain text or Markdown, shown in a yellow box that people can close

  maintenance.yml     to choose the colour and whether it can be closed:
      type: warning          # info, success, warning or danger
      dismissible: false     # people cannot close it
      msg: |
        The portal will be unavailable on Friday from 17:00 for maintenance.

An announcement does not go away by itself on a date: remove the file when it is over.
