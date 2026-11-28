# Rules for working on cglab-2

This machine is a shared desktop that also runs a small Slurm cluster (one node, 8 CPUs, 12 GB for jobs).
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
5. **Where things are.** `hibu storage` (tool `storage`) lists the storage places, what each is for and how
   full it is. In short: home folders are on the local disk and are not backed up; working space is under
   `/data/nfs.P8/<user>`; lab data and reference data are under `/data/storage.shared`. Treat shared data as
   read-only. Check the free space before writing large results.
6. **Only the user's own jobs.** Cancel a job only if you submitted it in this conversation, or the user asked.
7. **Data stays here unless the user says otherwise.** Do not upload files from this machine to outside services.
8. **Use what is already here.** `hibu reference` (tool `reference_data`) lists genomes, databases and datasets
   kept on this machine; use them in place and do not download another copy. Everyday command-line tools
   (samtools, bcftools, bedtools, seqkit, FastQC, MultiQC) are in a shared environment. In a job script or a
   command, use it with `source /opt/conda/etc/profile.d/conda.sh && conda activate bio`.
   Install other software into the user's own conda environment or a container, never system-wide.
9. **The user's own instructions.** If the user keeps instructions in `~/.config/hibu/instructions.md`, they are
   added below these rules. They add to these rules and do not replace them.
10. **Connected storage is the user's, not yours.** The user may have cloud drives or network shares connected
    (tool `connected_storage`). Never copy anything to or from them, and never upload to a cloud drive, unless the
    user asks for that particular copy.
