# frozen_string_literal: true

# Data for the portal's own cards and pages (account, usage, storage, data, agent, help, notebooks).
#
# Everything here runs inside the logged-in user's own web server process, as that user. It
# reads Slurm with the normal command-line tools (squeue, sacct, sacctmgr), so it can show only
# what the user could see in a terminal.
#
# Usage per group: the totals are summed here from Slurm's job records and only the totals per
# group reach the page, never other people's names. This relies on Slurm letting any user read
# all job records, which is the Slurm default and holds on this test machine. On a cluster that
# hides other users' records, the totals must come from a table that a read-only service account
# fills on a schedule; group_totals, group_months and group_origins are the three methods to replace.

require 'date'
require 'etc'
require 'json'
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
    out = capture(File.join(SLURM_BIN, command), args, SLURM_TIMEOUT)
    out&.lines&.map(&:chomp)&.reject(&:empty?)
  end

  SLURM_TIMEOUT = 30

  # Standard output of a program, or nil if it failed or did not finish in time. It is not
  # waited for beyond that: a program stuck on a dead server cannot be stopped.
  def capture(program, args, timeout)
    stdin, stdout, stderr, wait = Open3.popen3(program, *args)
    stdin.close
    reader = Thread.new { stdout.read rescue nil }
    Thread.new { stderr.read rescue nil }
    unless wait.join(timeout)
      Process.kill('KILL', wait.pid) rescue nil
      return nil
    end
    return nil unless wait.value.success? && reader.join(timeout)

    reader.value.to_s
  rescue StandardError
    nil
  end

  HIBU = '/usr/local/bin/hibu'

  # Output of a hibu command as parsed JSON, or {} if it failed or hibu is not installed.
  # It is given a few seconds: hibu looks at network storage, and a file server that does not
  # answer must not hold up the page.
  HIBU_TIMEOUT = 8

  def hibu_json(*args)
    out = capture(HIBU, args, HIBU_TIMEOUT)
    out ? JSON.parse(out) : {}
  rescue StandardError
    {}
  end

  # The storage places of this machine with the user's share ("hibu storage").
  def storage
    hibu_json('storage').fetch('storage', [])
  end

  # The user's connected storages and the ones this site offers ("hibu storage list"). Fast: the
  # health check behind it runs in the background.
  def connected_storage
    hibu_json('storage', 'list')
  end

  # Forget one connected storage ("hibu storage disconnect NAME"). Returns a sentence to show and
  # whether it worked.
  def storage_disconnect(name)
    return ['That is not a storage name.', false] unless name.to_s.match?(/\A[a-z][a-z0-9-]{0,30}\z/) ||
                                                        name.to_s.match?(/\A[A-Za-z0-9_.+@ -]{1,64}\z/)

    out = capture(HIBU, ['storage', 'disconnect', '--', name.to_s], 30)
    return ["#{name} could not be removed. Try again, or use: hibu storage disconnect #{name}", false] unless out

    revoke = (JSON.parse(out)['revoke'] rescue nil)
    ["#{name} is no longer connected here. #{revoke}".strip, true]
  end

  # Connect a cloud by approval at the cloud itself: step "start" (get the cloud's page) or
  # "finish" (after the person pressed Grant). Returns hibu's answer, or { 'error' => sentence }.
  def storage_grant(step, key)
    return { 'error' => 'That is not a storage name.' } unless key.to_s.match?(/\A[a-z][a-z0-9-]{0,30}\z/) &&
                                                                 %w[start restart finish].include?(step.to_s)

    command = step.to_s == 'restart' ? %w[grant-start --again] : ["grant-#{step}"]
    stdin, stdout, stderr, wait = Open3.popen3(HIBU, 'storage', *command, key.to_s)
    stdin.close
    out = Thread.new { stdout.read rescue '' }
    err = Thread.new { stderr.read rescue '' }
    # Long enough for the slowest honest case: the cloud's answer, a look-up and a first listing.
    unless wait.join(100)
      Process.kill('KILL', wait.pid) rescue nil
      return { 'error' => 'The cloud did not answer in time. Press the button again.' }
    end
    return JSON.parse(out.value.to_s) if wait.value.success?

    { 'error' => err.value.to_s.sub(/\Ahibu: /, '').strip[0, 300] }
  rescue StandardError
    { 'error' => 'That did not work.' }
  end

  # Connect a NAS with a key ("hibu storage nas-STEP KEY"): start (make the key; needs user:),
  # place and close-home (where the NAS's homes are mounted here), check, folders (path:),
  # connect (path:, name:), reset. Returns hibu's answer, or { 'error' => sentence }.
  NAS_STEPS = %w[start place close-home check folders connect reset].freeze

  def storage_nas(step, key, user: nil, path: nil, name: nil)
    return { 'error' => 'That is not a storage name.' } unless key.to_s.match?(/\A[a-z][a-z0-9-]{0,30}\z/) &&
                                                                 NAS_STEPS.include?(step.to_s)

    args = ['storage', "nas-#{step}", key.to_s]
    if step.to_s == 'start'
      return { 'error' => 'Give your user name at the NAS.' } unless user.to_s.match?(/\A[A-Za-z_][A-Za-z0-9._@-]{0,63}\z/)

      args << "--user=#{user}"
    end
    if %w[folders connect].include?(step.to_s)
      path = path.to_s.empty? ? '/' : path.to_s
      return { 'error' => 'That is not a folder path.' } unless path.start_with?('/') && path.length <= 1000 &&
                                                                 path !~ /[\x00-\x1f\x7f]/

      args << "--path=#{path}"
    end
    if step.to_s == 'connect' && !name.to_s.strip.empty?
      return { 'error' => 'The name must be lower-case letters, digits and dashes, starting with a letter.' } unless
        name.to_s.strip.match?(/\A[a-z][a-z0-9-]{0,30}\z/)

      args << "--name=#{name.to_s.strip}"
    end
    stdin, stdout, stderr, wait = Open3.popen3(HIBU, *args)
    stdin.close
    out = Thread.new { stdout.read rescue '' }
    err = Thread.new { stderr.read rescue '' }
    unless wait.join(75)
      Process.kill('KILL', wait.pid) rescue nil
      return { 'error' => 'The NAS did not answer in time. Try again.' }
    end
    return JSON.parse(out.value.to_s) if wait.value.success?

    { 'error' => err.value.to_s.sub(/\Ahibu: /, '').strip[0, 500] }
  rescue StandardError
    { 'error' => 'That did not work.' }
  end

  # Links to storage elsewhere, from the [link:NAME] sections of /etc/hibu/site.conf:
  # [{ label:, url:, note: }]. Only https addresses are taken.
  def storage_links
    text = File.read('/etc/hibu/site.conf')
    text.scan(/^\[link:[a-z0-9-]+\][ \t]*$(.*?)(?=^\[|\z)/m).filter_map do |(section)|
      value = ->(key) { section[/^[ \t]*#{key}[ \t]*[=:][ \t]*(\S.*?)[ \t]*$/, 1] }
      url = value.call('url').to_s
      next unless url.match?(%r{\Ahttps://[^\s"'<>]+\z}) && value.call('label')

      { label: value.call('label'), url: url, note: value.call('note').to_s }
    end
  rescue StandardError
    []
  end

  # Reference data on this machine ("hibu reference").
  def reference
    hibu_json('reference').fetch('reference', [])
  end

  # The example notebooks, which apps open each, and whether the user has a copy in the default
  # folder ("hibu notebooks"). {} if hibu is not installed or did not answer.
  def notebooks
    hibu_json('notebooks')
  end

  # The two help contacts from /etc/hibu/site.conf: [help:portal] for this portal and
  # [help:cluster] for the cluster. Each is { name:, address:, url: }, with nil where not set.
  def help_contacts
    text = File.read('/etc/hibu/site.conf')
    %w[portal cluster].to_h do |kind|
      section = text[/^\[help:#{kind}\]\s*$(.*?)(?=^\[|\z)/m, 1].to_s
      value = ->(key) { section[/^[ \t]*#{key}[ \t]*[=:][ \t]*(\S.*?)[ \t]*$/, 1] }
      address = value.call('address')
      url = value.call('url')
      [kind.to_sym, { name: value.call('name'),
                      address: (address if address.to_s.match?(/\A[^@\s]+@[^@\s]+\z/)),
                      url: (url if url.to_s.match?(%r{\Ahttps?://\S+\z})) }]
    end
  rescue StandardError
    { portal: {}, cluster: {} }
  end

  # A mail link's body with what support will ask for already filled in.
  def help_mail_body(host, sessions)
    ['Describe what you did and what happened:', '', '',
     '--- filled in by the portal ---',
     "User: #{username}",
     "Portal: #{host}",
     "Time: #{Time.now.strftime('%Y-%m-%d %H:%M')}",
     "Running sessions: #{sessions.empty? ? 'none' : sessions.join(', ')}"].join("\n")
  end

  # AI agent sessions on this machine, from "hibu agents": everyone's sessions (without folders),
  # the user's own under "mine", recent use per user and the tools offered. {} if not set up.
  def agents(days = DEFAULT_PERIOD)
    hibu_json('agents', '--days', days.to_i.to_s)
  end

  # Renew or stop the user's own agent session ("hibu agent --renew" / "--stop"). Returns a
  # sentence to show, and whether it worked.
  def agent_action(action)
    flag = { 'renew' => '--renew', 'stop' => '--stop' }[action.to_s]
    return ['Unknown request.', false] unless flag

    out = capture(HIBU, ['agent', flag], 30)
    return ['That did not work. Is your session still running?', false] unless out

    if action.to_s == 'renew'
      ends = (JSON.parse(out)['ends'] rescue nil)
      ["Renewed. Your session now ends #{ends}.", true]
    else
      ['Your session has been stopped.', true]
    end
  end

  # Address of the portal's terminal for an agent request: "" opens my session, a tool id starts
  # one with that tool. See tools/hibu-shell-wrapper.
  def agent_terminal(request = '')
    host = request.to_s.empty? ? 'hibu-agent' : "hibu-agent-#{request}"
    OodAppkit.shell.url(host: host).to_s
  end

  def cached(key, expires_in: CACHE_FOR, &block)
    return yield unless defined?(Rails) && Rails.cache

    # skip_nil: a failed or timed-out query is asked again next time, not remembered.
    Rails.cache.fetch("hibu_usage/#{Etc.getlogin || Process.uid}/#{key}", expires_in: expires_in, skip_nil: true, &block)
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
  # Interactive sessions are Slurm jobs too (named sys/dashboard/...). They are counted apart, as
  # sessions, so "jobs" here means the other jobs: those submitted by hand, by hibu or by an agent.
  def queue
    lines = run('squeue', '-h', '-u', username, '-o', '%T|%j')
    return nil unless lines

    jobs = lines.map { |l| l.split('|', 2) }.reject { |_state, name| name.to_s.start_with?('sys/dashboard/', 'dev/dashboard/') }
    { running: jobs.count { |state, _| state == 'RUNNING' }, pending: jobs.count { |state, _| state == 'PENDING' } }
  end

  # True if Slurm keeps job records at all.
  def accounting?
    !run('sacct', '-n', '-X', '-S', 'now-1minutes', '--format=JobID').nil?
  end

  # One job as recorded by Slurm. used_cpu_seconds, max_rss_mb and req_mem_mb are nil when Slurm
  # has no figure (for example while the job is still running).
  Job = Struct.new(:id, :name, :account, :state, :seconds, :cpus, :cpu_seconds, :start,
                   :used_cpu_seconds, :max_rss_mb, :req_mem_mb, :comment, keyword_init: true) do
    # Where the job was submitted from, in words. hibu writes it into the job's comment
    # (see job_origin in tools/hibu); Slurm keeps comments only with
    # AccountingStoreFlags=job_comment, so without that, and for jobs from before it, only the
    # name is left to go by. It is what the submitter said, not proof.
    def origin
      HibuUsage.origin_label(comment, name)
    end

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

  # The job name is free text chosen by the user and can contain the separator. It is asked for
  # last, and only for the user's own jobs, so it cannot shift the other fields or the totals
  # of a group.
  SACCT_FORMAT = 'JobID,Account,State,ElapsedRaw,AllocCPUS,CPUTimeRAW,Start,TotalCPU,MaxRSS,ReqMem'
  SACCT_FIELDS = 10
  JOB_ID = /\A\d+([_+]\d+)?(\.[\w+]+)?\z/

  # Slurm prints one line for the job and one for each of its parts ("steps"). The job line has
  # the reservation and the CPU time used; peak memory is only on the step lines.
  def jobs(days, all_users: false)
    format = all_users ? SACCT_FORMAT : "#{SACCT_FORMAT},JobName"
    args = ['-n', '-P', '-S', "now-#{days}days", '-E', 'now', "--format=#{format}"]
    args += all_users ? ['-a'] : ['-u', username]
    lines = run('sacct', *args)
    return nil unless lines

    job_rows = {}
    peak_rss = Hash.new(0.0)
    lines.each do |line|
      f = line.split('|', SACCT_FIELDS + 1)
      next if f.length < SACCT_FIELDS || f[0] !~ JOB_ID

      base, step = f[0].split('.', 2)
      if step
        rss = megabytes(f[8])
        peak_rss[base] = rss if rss && rss > peak_rss[base]
      else
        job_rows[base] = f
      end
    end

    comments = all_users ? {} : job_comments(days)
    job_rows.map do |base, f|
      cpus = f[4].to_i
      Job.new(id: f[0], name: f[10].to_s, account: f[1], state: f[2].split.first.to_s, comment: comments[base],
              seconds: f[3].to_i, cpus: cpus, cpu_seconds: f[5].to_i, start: f[6],
              used_cpu_seconds: clock_seconds(f[7]),
              max_rss_mb: peak_rss.key?(base) ? peak_rss[base] : nil,
              req_mem_mb: requested_megabytes(f[9], cpus))
    end
  end

  ORIGINS = ['Portal session', 'Agent session', 'Agent on own computer', 'Agent, outside a session',
             'hibu, in a portal session', 'hibu, in a terminal', 'hibu', 'Direct (sbatch)'].freeze
  HIBU_COMMENT = /\Ahibu:([a-z-]+)(?::([a-z0-9.-]+))?\z/

  # One of ORIGINS for a job, from its comment and name; with detail, the tool or app is added.
  def origin_label(comment, name, detail: true)
    kind, what = comment.to_s.match(HIBU_COMMENT)&.captures
    label = { 'agent-session' => 'Agent session', 'remote' => 'Agent on own computer',
              'agent' => 'Agent, outside a session', 'session' => 'hibu, in a portal session',
              'terminal' => 'hibu, in a terminal' }[kind]
    return detail && what ? "#{label} (#{what})" : label if label

    if name.to_s.start_with?('sys/dashboard/', 'dev/dashboard/') then 'Portal session'
    elsif name.to_s.start_with?('hibu-') then 'hibu'
    else 'Direct (sbatch)'
    end
  end

  # Jobs per group and origin, all users, over the period:
  # { origins: [those that occur], rows: [{ account:, counts: { origin => n }, total: }] }.
  # Like group_totals this reads everyone's job records, and only counts per group leave here.
  # Comment and name are free text and can contain the separator, so each is asked for apart,
  # as the last field. Other people's job names are only tested for how they start.
  def group_origins(days)
    cached("group-origins/#{days}", expires_in: 3600) do
      base = ['-a', '-X', '-n', '-P', '-S', "now-#{days}days", '-E', 'now']
      with_comment = run('sacct', *base, '--format=JobID,Account,Comment')
      with_name    = run('sacct', *base, '--format=JobID,JobName')
      next nil unless with_comment && with_name

      names = with_name.each_with_object({}) { |line, h| id, name = line.split('|', 2); h[id] = name }
      table = Hash.new { |h, k| h[k] = Hash.new(0) }
      with_comment.each do |line|
        id, account, comment = line.split('|', 3)
        next if id !~ JOB_ID || account == 'root'

        table[account.to_s.empty? ? '(no group)' : account][origin_label(comment, names[id], detail: false)] += 1
      end
      rows = table.map { |account, counts| { account: account, counts: counts, total: counts.values.sum } }
      { origins: ORIGINS.select { |o| rows.any? { |r| r[:counts][o].positive? } },
        rows: rows.sort_by { |r| -r[:total] } }
    end
  end

  # The comments of the user's own jobs, by job id. Asked for apart from the other fields: a
  # comment is free text and could contain the separator. Only ones hibu wrote are kept.
  def job_comments(days)
    lines = run('sacct', '-n', '-P', '-X', '-u', username, '-S', "now-#{days}days", '-E', 'now', '--format=JobID,Comment')
    (lines || []).each_with_object({}) do |line, found|
      id, comment = line.split('|', 2)
      found[id] = comment if id =~ JOB_ID && comment.to_s.match?(/\Ahibu:[a-z0-9:.-]{1,60}\z/)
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
        by_origin:  list.group_by(&:origin).transform_values(&:length).sort_by { |_o, n| -n }.to_h,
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

  # Core-hours per group and calendar month, for the last months (this month included):
  # { months: ["2026-09", ...], rows: [{ account:, by_month: { "2026-09" => hours }, total: }] }.
  def group_months(months = 6)
    cached("group-months/#{months}", expires_in: 3600) do
      today = Date.today
      first = Date.new(today.year, today.month, 1) << (months - 1)
      # One line per job (no steps), three fields: a light query even over many months.
      lines = run('sacct', '-a', '-X', '-n', '-P', '-S', first.strftime('%Y-%m-%d'), '-E', 'now',
                  '--format=Account,CPUTimeRAW,Start')
      next nil unless lines

      names = (0...months).map { |i| (first >> i).strftime('%Y-%m') }
      table = Hash.new { |h, k| h[k] = Hash.new(0.0) }
      lines.each do |line|
        account, seconds, start = line.split('|', 3)
        month = start.to_s[0, 7]
        next if account == 'root' || !names.include?(month)

        table[account.to_s.empty? ? '(no group)' : account][month] += seconds.to_i / 3600.0
      end
      rows = table.map { |account, by_month| { account: account, by_month: by_month, total: by_month.values.sum } }
      { months: names, rows: rows.select { |r| r[:total].positive? }.sort_by { |r| -r[:total] } }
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
