# frozen_string_literal: true

# Data for the "My account" card and the Usage page of the portal.
#
# Everything here runs inside the logged-in user's own web server process, as that user. It
# reads Slurm with the normal command-line tools (squeue, sacct, sacctmgr), so it can show only
# what the user could see in a terminal.
#
# Usage per group: the totals are summed here from Slurm's job records and only the totals per
# group reach the page, never other people's names. This relies on Slurm letting any user read
# all job records, which is the Slurm default and holds on this test machine. On a cluster that
# hides other users' records, the totals must come from a table that a read-only service account
# fills on a schedule; group_totals is the one method to replace.

require 'etc'
require 'open3'
require 'time'

module HibuUsage
  SLURM_BIN = '/usr/bin'
  PERIODS = { 7 => 'Last 7 days', 30 => 'Last 30 days', 90 => 'Last 90 days', 365 => 'Last 12 months' }.freeze
  DEFAULT_PERIOD = 30
  CACHE_FOR = 300 # seconds; usage numbers are recomputed at most this often per user

  module_function

  # Run a Slurm command and return its output lines, or nil if it failed.
  def run(command, *args)
    out, _err, status = Open3.capture3(File.join(SLURM_BIN, command), *args)
    status.success? ? out.lines.map(&:chomp).reject(&:empty?) : nil
  rescue StandardError
    nil
  end

  def cached(key, &block)
    return yield unless defined?(Rails) && Rails.cache

    Rails.cache.fetch("hibu_usage/#{Etc.getlogin || Process.uid}/#{key}", expires_in: CACHE_FOR, &block)
  end

  def period(value)
    days = value.to_i
    PERIODS.key?(days) ? days : DEFAULT_PERIOD
  end

  def username
    Etc.getpwuid(Process.uid).name
  end

  # Who the user is, as the system knows them.
  def account
    pw = Etc.getpwuid(Process.uid)
    groups = Process.groups.map do |gid|
      Etc.getgrgid(gid).name
    rescue ArgumentError
      gid.to_s
    end
    {
      username:       pw.name,
      full_name:      pw.gecos.to_s.split(',').first.to_s,
      home:           pw.dir,
      groups:         groups.uniq.sort,
      slurm_accounts: slurm_accounts(pw.name)
    }
  end

  # The Slurm accounts (lab groups) this user's jobs are charged to. Empty if accounting is off
  # or the user is not registered.
  def slurm_accounts(user = username)
    lines = run('sacctmgr', '-n', '-P', 'show', 'assoc', "user=#{user}", 'format=Account')
    (lines || []).uniq.sort
  end

  # The user's jobs right now: { running: n, pending: n }, or nil if Slurm did not answer.
  def queue
    lines = run('squeue', '-h', '-u', username, '-o', '%T')
    return nil unless lines

    { running: lines.count('RUNNING'), pending: lines.count('PENDING') }
  end

  # True if Slurm keeps job records at all.
  def accounting?
    !run('sacct', '-n', '-X', '-S', 'now-1minutes', '--format=JobID').nil?
  end

  # One job as recorded by Slurm. used_cpu_seconds, max_rss_mb and req_mem_mb are nil when Slurm
  # has no figure (for example while the job is still running).
  Job = Struct.new(:id, :name, :account, :state, :seconds, :cpus, :cpu_seconds, :start,
                   :used_cpu_seconds, :max_rss_mb, :req_mem_mb, keyword_init: true) do
    def finished?
      !%w[RUNNING PENDING SUSPENDED].include?(state)
    end

    # True if Slurm sampled what the job actually used. Jobs that ran before usage sampling was
    # switched on have a reservation but no usage figures, and must not count as 0% efficient.
    def measured?
      finished? && !max_rss_mb.nil? && !used_cpu_seconds.nil?
    end

    # Share of the reserved CPU time the job kept busy (0..1), or nil.
    def cpu_efficiency
      return nil unless measured? && cpu_seconds.positive?

      [used_cpu_seconds / cpu_seconds, 1.0].min
    end

    # Peak memory as a share of the memory reserved (0..1), or nil.
    def mem_efficiency
      return nil unless measured? && req_mem_mb&.positive?

      [max_rss_mb / req_mem_mb, 1.0].min
    end
  end

  SACCT_FORMAT = 'JobID,JobName,Account,State,ElapsedRaw,AllocCPUS,CPUTimeRAW,Start,TotalCPU,MaxRSS,ReqMem'

  # Slurm prints one line for the job and one for each of its parts ("steps"). The job line has
  # the reservation and the CPU time used; peak memory is only on the step lines.
  def jobs(days, all_users: false)
    args = ['-n', '-P', '-S', "now-#{days}days", '-E', 'now', "--format=#{SACCT_FORMAT}"]
    args += all_users ? ['-a'] : ['-u', username]
    lines = run('sacct', *args)
    return nil unless lines

    job_rows = {}
    peak_rss = Hash.new(0.0)
    lines.each do |line|
      f = line.split('|', -1)
      next if f.length < 11

      base, step = f[0].split('.', 2)
      if step
        rss = megabytes(f[9])
        peak_rss[base] = rss if rss && rss > peak_rss[base]
      else
        job_rows[base] = f
      end
    end

    job_rows.map do |base, f|
      cpus = f[5].to_i
      Job.new(id: f[0], name: f[1], account: f[2], state: f[3].split.first.to_s,
              seconds: f[4].to_i, cpus: cpus, cpu_seconds: f[6].to_i, start: f[7],
              used_cpu_seconds: clock_seconds(f[8]),
              max_rss_mb: peak_rss.key?(base) ? peak_rss[base] : nil,
              req_mem_mb: requested_megabytes(f[10], cpus))
    end
  end

  # "368K", "1.5M", "12G" or a plain number of bytes -> megabytes. nil if empty.
  def megabytes(text)
    m = text.to_s.strip.match(/\A([\d.]+)([KMGT]?)/i)
    return nil unless m

    value = m[1].to_f
    case m[2].upcase
    when 'K' then value / 1024
    when 'M' then value
    when 'G' then value * 1024
    when 'T' then value * 1024 * 1024
    else value / (1024 * 1024)
    end
  end

  # Requested memory. Older Slurm versions add "c" (per CPU) or "n" (per node) after the unit.
  def requested_megabytes(text, cpus)
    mb = megabytes(text)
    return nil unless mb

    text.to_s.strip.end_with?('c') ? mb * [cpus, 1].max : mb
  end

  # "MM:SS.mmm", "HH:MM:SS" or "D-HH:MM:SS" -> seconds. nil if empty.
  def clock_seconds(text)
    t = text.to_s.strip
    return nil if t.empty?

    days, rest = t.include?('-') ? t.split('-', 2) : ['0', t]
    parts = rest.split(':').map(&:to_f)
    parts.unshift(0.0) while parts.length < 3
    days.to_i * 86_400 + parts[0] * 3600 + parts[1] * 60 + parts[2]
  end

  # Efficiency of a set of jobs, over the finished ones Slurm has figures for:
  #   cpu  CPU time kept busy / CPU time reserved
  #   mem  peak memory / memory reserved, each job weighted by how long it ran
  # Either is nil when no job has the figure.
  def efficiency(list)
    cpu_jobs = list.select(&:cpu_efficiency)
    mem_jobs = list.select { |j| j.mem_efficiency && j.seconds.positive? }
    cpu_reserved = cpu_jobs.sum(&:cpu_seconds)
    mem_reserved = mem_jobs.sum { |j| j.req_mem_mb * j.seconds }
    {
      cpu: cpu_reserved.positive? ? [cpu_jobs.sum(&:used_cpu_seconds) / cpu_reserved, 1.0].min : nil,
      mem: mem_reserved.positive? ? [mem_jobs.sum { |j| j.max_rss_mb * j.seconds } / mem_reserved, 1.0].min : nil,
      jobs: cpu_jobs.length
    }
  end

  def percent(value)
    value.nil? ? nil : (value * 100).round
  end

  # The user's own usage over the period.
  def my_usage(days)
    cached("mine/#{days}") do
      list = jobs(days)
      next nil unless list

      {
        jobs:       list.length,
        core_hours: list.sum(&:cpu_seconds) / 3600.0,
        by_state:   list.group_by(&:state).transform_values(&:length).sort_by { |_s, n| -n }.to_h,
        efficiency: efficiency(list),
        recent:     list.sort_by(&:start).last(10).reverse
      }
    end
  end

  # Usage per group over the period: [{ account:, jobs:, core_hours:, share:, efficiency: }],
  # largest first.
  # Only totals leave this method.
  def group_totals(days)
    cached("groups/#{days}") do
      list = jobs(days, all_users: true)
      next nil unless list

      # Slurm's built-in "root" account holds only the administrator's own test jobs.
      list = list.reject { |j| j.account == 'root' }
      total = list.sum(&:cpu_seconds)
      rows = list.group_by { |j| j.account.empty? ? '(no group)' : j.account }.map do |account, js|
        seconds = js.sum(&:cpu_seconds)
        { account: account, jobs: js.length, core_hours: seconds / 3600.0,
          share: total.zero? ? 0.0 : seconds.to_f / total, efficiency: efficiency(js) }
      end
      rows.sort_by { |r| -r[:core_hours] }
    end
  end

  def hours(value)
    value < 10 ? format('%.1f', value) : value.round.to_s.reverse.scan(/\d{1,3}/).join(',').reverse
  end

  def duration(seconds)
    h, rest = seconds.divmod(3600)
    m, s = rest.divmod(60)
    h.positive? ? format('%dh %02dm', h, m) : format('%dm %02ds', m, s)
  end
end
