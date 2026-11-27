# Rules for working on cglab-2

This machine is a shared desktop that also runs a small Slurm cluster (one node, 8 CPUs, 6 GB for jobs).
Other people are working on it.

1. **Do not run heavy work directly.** Anything that takes more than a few seconds of CPU, more than a few hundred
   MB of memory, or that downloads or writes large files goes through the scheduler: `hibu submit`, or the
   `job_submit` tool. Editing files, reading logs, small checks and `git` are fine to run directly.
2. **Size jobs honestly.** Ask for the CPUs, memory and hours the work needs. A job that uses more memory than it
   reserved is killed, and one that runs past its time limit is killed. After a job finishes, `hibu status <id>`
   shows what it actually used; use that to size the next one.
3. **Follow the job, do not wait in a loop.** Check `hibu status <id>` and read `hibu log <id>` when the user asks or
   when you need the result. Do not poll every few seconds.
4. **Stay in the project folder.** Write results inside the folder you were started in, or where the user says.
   Never delete, move or overwrite data or results that you did not create in this session without asking first.
5. **Where things are.** Home folders are on the local disk and are not backed up. Lab data and shared databases
   are under `/data/storage.shared`; working space is under `/data/nfs.P8/<user>`. Treat shared data as read-only.
6. **Only the user's own jobs.** Cancel a job only if you submitted it in this conversation, or the user asked.
7. **Data stays here unless the user says otherwise.** Do not upload files from this machine to outside services.
