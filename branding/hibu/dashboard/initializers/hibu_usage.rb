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

  # One finished or running job as recorded by Slurm.
  Job = Struct.new(:id, :name, :account, :state, :seconds, :cpus, :cpu_seconds, :start, keyword_init: true)

  def jobs(days, all_users: false)
    args = ['-n', '-P', '-X', '-S', "now-#{days}days", '-E', 'now',
            '--format=JobID,JobName,Account,State,ElapsedRaw,AllocCPUS,CPUTimeRAW,Start']
    args += all_users ? ['-a'] : ['-u', username]
    lines = run('sacct', *args)
    return nil unless lines

    lines.filter_map do |line|
      f = line.split('|', -1)
      next if f.length < 8

      Job.new(id: f[0], name: f[1], account: f[2], state: f[3].split.first.to_s,
              seconds: f[4].to_i, cpus: f[5].to_i, cpu_seconds: f[6].to_i, start: f[7])
    end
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
        recent:     list.sort_by(&:start).last(10).reverse
      }
    end
  end

  # Usage per group over the period: [{ account:, jobs:, core_hours:, share: }], largest first.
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
          share: total.zero? ? 0.0 : seconds.to_f / total }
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
