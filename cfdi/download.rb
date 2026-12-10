# frozen_string_literal: true

require 'date'
require_relative 'sat'
require_relative 'ui'

module CfdiCli
  # The part of a run that talks to the SAT: it presents a request for each kind of
  # document, asks how each one goes until none waits, and saves the zips.
  #
  # A request is presented once, here at the start, and never again in the run: the SAT
  # gives the XML of the same days twice, ever. So a failure after that only waits and
  # asks again; it presents nothing. A request that still waits when the person stops the
  # run is in Requests, and the next run goes on with it.
  class Download
    KINDS = %w[recibidos emitidos retenciones].freeze
    MARGIN = 3 # days before the latest document: an invoice can get its stamp 72 hours late
    WAITS = [15, 30, 60, 60, 60, 120].freeze # seconds to each check of a request, and then LATER
    LATER = 300
    REFUSALS = { '5002' => 'el SAT ya entregó esos días dos veces, y no los entrega más',
                 '5005' => 'el SAT ya prepara una solicitud igual: corre esto más tarde' }.freeze
    GONE = %i[failed rejected expired].freeze

    Row = Struct.new(:kind, :from, :to, :request, :mark, :text, :checks, :due) do
      def waiting? = mark.nil?
    end

    def initialize(sat:, requests:, screen:, now: Time.method(:now), pause: Kernel.method(:sleep))
      @sat = sat
      @requests = requests
      @now = now
      @pause = pause
      @board = Board.new(screen, now)
    end

    # `latest` is the day of the ledger's latest document of each kind (Frijolero#latest).
    # Gives the rows, each with how it ended. One that ended :ok has zips in Requests#pending.
    def run(latest)
      @rows = KINDS.map { |kind| Row.new(kind, *period(latest[kind]), nil, nil, 'pidiendo al SAT…', 0, @now.call) }
      @rows.each do |row|
        @board.draw(@rows)
        start(row)
      end
      wait while @rows.any?(&:waiting?)
      @board.draw(@rows)
      @rows
    end

    private

    # From three days before the latest document, or six years back, which is as far as
    # the SAT goes; to yesterday, because today is not over.
    def period(latest)
      today = @now.call.to_date
      [latest ? Date.iso8601(latest) - MARGIN : today.prev_year(6) + 1, today - 1]
    end

    def start(row)
      row.request = @requests.waiting(row.kind)
      return resume(row) if row.request
      return finish(row, :skip, 'ya pediste esos días: nada nuevo') if @requests.answered(row.kind, row.from, row.to)

      present(row)
    end

    # A request of an earlier run: its days, not the ones of today.
    def resume(row)
      row.from, row.to = row.request.values_at('from', 'to')
      row.text = nil
    end

    def present(row)
      days = [row.from, row.to]
      presented = @sat.present(row.kind, *days)
      return finish(row, :no, refusal(presented)) unless presented.id

      row.request = @requests.add(row.kind, *days, presented.id, @now.call)
      schedule(row)
    rescue Sat::Error => e
      finish(row, :no, e.message)
    end

    def refusal(presented)
      REFUSALS.fetch(presented.code) { "el SAT no la aceptó: #{presented.message} (#{presented.code})" }
    end

    def gone(status) = "el SAT la rechazó: #{status.message} (#{status.code})"

    def wait
      @rows.select { |row| row.waiting? && row.due <= @now.call }.each { |row| check(row) }
      @board.draw(@rows)
      @pause.call(1) if @rows.any?(&:waiting?)
    end

    # An answer that says neither "finished" nor "gone" keeps the request waiting: a
    # request marked as failed by mistake would be presented again.
    def check(row)
      status = @sat.status(row.kind, row.request['id'])
      if status.state == :done then collect(row, status)
      elsif status.code == '5004' then close(row, 'empty', :skip, 'sin documentos en esos días')
      elsif GONE.include?(status.state) then close(row, 'failed', :no, gone(status))
      else schedule(row)
      end
    rescue Sat::Error => e
      schedule(row, e.message)
    end

    # The SAT gives a package twice too, so a zip that is on disk is not asked for again.
    def collect(row, status)
      status.packages.reject { |package| File.exist?(@requests.zip(package)) }.each { |package| fetch(row, package) }
      row.request.merge!('packages' => status.packages, 'documents' => status.documents)
      close(row, 'done', :ok, "#{status.documents} #{status.documents == 1 ? 'documento' : 'documentos'}")
    end

    def fetch(row, package)
      row.text = "bajando #{package}"
      @board.draw(@rows)
      @requests.keep(package, @sat.download(row.kind, package))
    end

    def close(row, state, mark, text)
      row.request['state'] = state
      @requests.save
      finish(row, mark, text)
    end

    def finish(row, mark, text)
      row.mark = mark
      row.text = text
    end

    def schedule(row, trouble = nil)
      row.due = @now.call + (WAITS[row.checks] || LATER)
      row.checks += 1
      row.text = trouble
    end

    # The rows in the terminal: one line each, drawn again every second while one waits.
    class Board
      NAMES = { 'recibidos' => 'Recibidas', 'emitidos' => 'Emitidas', 'retenciones' => 'Retenciones' }.freeze

      def initialize(screen, now)
        @ui = screen
        @now = now
        @tick = 0
      end

      def draw(rows)
        @tick += 1
        @ui.live(rows.map { |row| line(row, row.mark || :spin, row.waiting? ? timed(row) : row.text) },
                 rows.map { |row| line(row, row.mark || :wait, row.text || 'el SAT la prepara') })
      end

      private

      def line(row, mark, text)
        days = @ui.paint("#{Ui.day(row.from)} → #{Ui.day(row.to)}", :dim)
        @ui.line(mark, NAMES.fetch(row.kind), "#{days}  #{text}", @tick)
      end

      # What a waiting row says: what happens, for how long, and when the next check is.
      def timed(row)
        return row.text unless row.request

        waited = @now.call - Time.iso8601(row.request['at'])
        [row.text || 'el SAT la prepara', Ui.clock(waited), "consulta en #{Ui.clock(row.due - @now.call)}"].join(' · ')
      end
    end
  end
end
