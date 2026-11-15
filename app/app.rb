# frozen_string_literal: true

require 'sinatra/base'
require_relative '../lib/frijolero'
require_relative 'jobs'
require_relative 'dashboard'
require_relative 'inbox'

module Frijolero
  # A helper of App and of the pages outside a ledger (Page).
  module LocalTime
    # UTC ISO 8601 → local time, e.g. '4 sep 2026, 06:22'. TZ is the Dockerfile's job.
    def local_time(iso)
      return '' unless iso

      t = Time.iso8601(iso).localtime
      "#{t.day} #{Period::MONTHS[t.month - 1][0, 3]} #{t.year}, #{t.strftime('%H:%M')}"
    end
  end

  class App < Sinatra::Base
    set :views, File.join(__dir__, 'views')
    set :public_folder, File.expand_path('../public', __dir__)
    # Under /l/<id>/, LedgerScope puts that prefix in SCRIPT_NAME. A redirect gets it
    # from this setting and a link from ledger_path, so each route keeps its plain path.
    set :prefixed_redirects, true

    JOB_STATUS = { 'queued' => 'en cola', 'running' => 'corriendo', 'ok' => 'listo', 'failed' => 'falló' }.freeze

    PER_LEDGER_LOCK = Mutex.new

    class << self
      # A test sets a collaborator with its writer, and that one then serves every ledger.
      attr_writer :jobs, :client, :s3, :repo, :reports, :inbox, :inbox_worker

      # The job log and worker of the current ledger. The job body sets its own ledger.
      def jobs = @jobs || per_ledger(:jobs) { Jobs.new(log_path: Config.jobs_file).tap(&:start) }
      # Only the disk: a page that reads the Bandeja starts no thread.
      def inbox = @inbox || Inbox.new(Config.incoming_dir)

      def inbox_worker = @inbox_worker || per_ledger(:inbox_worker) { |ledger| new_inbox_worker(ledger).tap(&:start) }

      # It classifies each upload, then processes it when it is the statement that the
      # dashboard expects next (auto_process). Its thread has no ledger of its own.
      def new_inbox_worker(ledger)
        Inbox::Worker.new(inbox, after: ->(token) { Ledger.with(ledger) { auto_process(token) } }) do |pdf|
          Ledger.with(ledger) { classify(pdf) }
        end
      end

      def client = @client ||= LLM.client
      # Any S3 variable set means S3; from_env then names the missing ones. None means
      # disk, in the directory of the ledger. The keys carry the ledger's pdf_prefix.
      def s3 = @s3 || (S3::ENV_KEYS.any? { |k| ENV.key?(k) } ? S3.from_env : LocalPdfs.new(Config.pdfs_dir))
      def repo = @repo || LedgerRepo.for(Ledger.current)
      def reports = @reports ||= Reports

      # The answer that the Bandeja keeps for one PDF. At the owner's monthly cap there is
      # no model to ask, but the filename shortcut still answers.
      def classify(pdf)
        capped = Usage.capped?(Ledger.current.owner_id)
        Classifier.new(client: capped ? nil : client).classify(pdf).to_h
      rescue Classifier::NoClient
        { error: capped ? 'Límite del mes' : "Falta #{LLM.key_var}" }
      end

      # Only the Default pipeline has rules: links, editor and the detail action.
      def rules?(account) = Pipeline.for(Config.accounts[account]).runs_detailer?

      private

      # One of each per ledger, built once, because it holds a thread or a log in memory.
      # ponytail: two threads per ledger (its jobs and its Bandeja), which also runs the
      # jobs of one ledger in order; a shared pool if ledgers ever number in the hundreds.
      def per_ledger(name)
        ledger = Ledger.current
        PER_LEDGER_LOCK.synchronize { (@per_ledger ||= {})[[name, ledger.dir]] ||= yield(ledger) }
      end
    end

    helpers do
      # The <head> every page shares. With `refresh`, poll.js fetches the page again every that many
      # seconds and swaps what changed, until the fresh page has no `refresh`.
      def head(title = Ledger.current.name, refresh: nil)
        erb :_head, layout: false, locals: { title: title, refresh: refresh }
      end

      # The header every page shares: wordmark and the two sections.
      def topbar
        erb :_topbar, layout: false
      end

      # A path of this App in the current ledger: '/accounts' → '/l/<id>/accounts'. The
      # static files and Login's /logout live outside the ledger, so they do not use it.
      def ledger_path(path) = "#{request.script_name}#{path}"

      # Text into HTML, escaped. Every view writes its values through this.
      def h(text) = Rack::Utils.escape_html(text.to_s)

      # 'YYMM' → 'agosto 2026'. URLs and file names keep YYMM.
      def period_name(period)
        "#{Period::MONTHS[period[2, 2].to_i - 1]} 20#{period[0, 2]}"
      end

      # 1234 → '1,234', '5276.79' → '5,276.79'. Display only.
      def thousands(number) = Converters::Amounts.group(number)

      # -1234.5 → '-1,234.50', 5276.79 → '+5,276.79'. Display only.
      def money(amount)
        return '' if amount.nil?

        "#{amount.negative? ? '-' : '+'}#{thousands(format('%.2f', amount.abs))}"
      end

      # Merchant first, the rest second: BBVA appends '; Fecha de cargo: …', AMEX appends ' RFC… /REF…'.
      def split_description(description)
        description.to_s.split(/; | (?=RFC[A-Z0-9]{6,})/, 2)
      end

      def rules?(account) = self.class.rules?(account)
    end

    helpers do
      # '1.20 de 3.00 USD': what the model cost the owner of the ledger, who pays, this
      # month, against the owner's cap.
      def month_usage
        owner = Ledger.current.owner_id
        "#{Usage.usd(Usage.month_micros(owner))} de #{Usage.usd(Usage.cap_micros(owner))} USD"
      end

      # The balance of Dashboard::TRANSFERS today, {currency => amount} without the zeros: transfers
      # with a side missing. Without rledger, or with a ledger that it refuses, Recientes still
      # serves, with no line.
      def unmatched_transfers
        today = Date.today
        self.class.reports.opening(Dashboard::TRANSFERS, today + 1, today, mxn: false).reject { |_, amount| amount.zero? }
      rescue Reports::Error
        {}
      end

      # A 422 unless a new extraction can start: it needs the model key, and the owner
      # under the monthly cap. A job already in the queue runs anyway.
      def extraction_allowed!
        halt 422, "Falta #{LLM.key_var}: la extracción la necesita" unless self.class.client
        halt 422, "Llegaste al límite del mes: #{month_usage}" if Usage.capped?(Ledger.current.owner_id)
      end
    end

    # The job pages, the Bandeja and Recientes: Spanish status words, local time, and the
    # check behind the retry button (also run by the retry route itself).
    helpers LocalTime
    helpers do
      # 'queued' → 'en cola', etc.
      def job_status(status) = JOB_STATUS.fetch(status, status)

      # The grid that style.css animates in place of ◐ while something runs, or ''. It goes
      # first inside the element of a status.
      def orbit(status) = status == 'running' ? %(<span class="orbit" aria-hidden="true">#{'<i></i>' * 9}</span>) : ''

      # [account, period, pdf_path] for a failed job whose upload can still be retried,
      # or nil: it needs its token, the account, no statement yet, and the PDF still on disk.
      def retryable_upload(job)
        return nil unless job.status == 'failed' && job.token

        account, _, period = job.label.rpartition(' ')
        return nil unless Config.accounts.key?(account)
        return nil if File.exist?(Config.statement_path(account, period, 'beancount'))

        pdf_path = self.class.inbox.find(job.token)&.pdf # Statement deletes it after the extraction
        pdf_path && [account, period, pdf_path]
      end
    end

    get '/' do
      # jobs.all is newest first, so uniq keeps the newest job of each label: a retry hides the failure.
      jobs = self.class.jobs.all.uniq(&:label).to_h { |job| [job.label, job] }
      erb :dashboard, locals: { dashboard: Dashboard.new(jobs: jobs, errors: ledger_errors), waiting: inbox_rows.size,
                                transfers: unmatched_transfers }
    end

    get '/jobs' do
      erb :jobs, locals: { jobs: self.class.jobs.all }
    end

    get '/jobs/:id' do
      job = self.class.jobs.find(params[:id])
      halt 404, 'No existe esa corrida' unless job

      erb :job, locals: { job: job }
    end

    # Queues the same statement again from the upload directory a failed job left behind.
    post '/jobs/:id/retry' do
      job = self.class.jobs.find(params[:id])
      halt 404, 'No existe esa corrida' unless job
      extraction_allowed!

      account, period, pdf_path = retryable_upload(job)
      halt 422, 'Esta corrida no se puede reintentar' unless account

      new_job = self.class.enqueue_statement(account: account, period: period, pdf_path: pdf_path, overwrite: false)
      redirect "/jobs/#{new_job.id}", 303
    end
  end
end

# Each file reopens App with the routes of one page, so app.rb stays a table of contents.
require_relative 'uploads'
require_relative 'statements'
require_relative 'review'
require_relative 'suggest'
require_relative 'editors'
require_relative 'accounts'
require_relative 'reports'
require_relative 'edits'
require_relative 'charts'
require_relative 'sorting'
require_relative 'errors'
require_relative 'ledger_settings'
require_relative 'api_tokens'
