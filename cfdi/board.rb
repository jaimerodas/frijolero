# frozen_string_literal: true

require_relative 'ui'

module CfdiCli
  # The screen of a run: a title with the time that the run takes, and one row for each
  # thing that it does. A row that is not finished has a spinner and its own clock, and can
  # have lines under it. In a terminal the whole of it is one block, drawn in place; into a
  # file, a row is a line, written once per change.
  class Board
    # `extra` gives the lines under a row that is not finished. `plain` is what a file gets
    # in place of a text that changes all the time (a bar).
    Row = Struct.new(:label, :text, :mark, :started, :ended, :extra, :plain)

    HINT = 'Ctrl-C lo deja aquí, y la próxima corrida continúa'
    UNDER = ' ' * (Ui::LABEL + 5)

    attr_reader :screen, :now

    def initialize(screen, title, now: Time.method(:now))
      @screen = screen
      @title = title
      @now = now
      @started = now.call
      @rows = []
      @tick = 0
    end

    # A row that starts now, with a spinner until `finish`.
    def row(label, text)
      Row.new(label, text, nil, @now.call).tap do |row|
        @rows << row
        refresh
      end
    end

    def finish(row, mark, text)
      row.mark = mark
      row.text = text
      row.plain = nil
      row.ended = @now.call
      refresh
    end

    # A row for work that takes time. The work gives its result and what the row says at
    # the end.
    def step(label, doing)
      row = row(label, doing)
      result, done = yield
      finish(row, :ok, done)
      result
    end

    # A row that says one thing and takes no time.
    def note(mark, label, text)
      @rows << Row.new(label, text, mark)
      refresh
    end

    def refresh = @screen.live(plain) { lines }

    # The run is over. A row that is not finished gets `mark`, and the clocks stop.
    def close(mark = :wait)
      return if @ended

      @ended = @now.call
      @rows.each do |row|
        row.mark ||= mark
        row.ended ||= @ended
      end
      refresh
    end

    def lines
      @tick += 1
      ['', @screen.edge("  #{@screen.brand(@title)}", clock(@started, @ended)), '',
       *@rows.flat_map { |row| [timed(row), *under(row)] }, *footer]
    end

    private

    def plain
      ['', "  #{@screen.brand(@title)}", ''] +
        @rows.map { |row| @screen.line(row.mark || :wait, row.label, row.plain || row.text) }
    end

    def clock(from, to) = @screen.paint(Ui.clock((to || @now.call) - from), :dim)

    # The row with its clock at the right. A finished row that took no time has none.
    def timed(row)
      line = @screen.line(row.mark || :spin, row.label, row.text, @tick)
      return line if row.started.nil? || (row.ended && row.ended - row.started < 1)

      @screen.edge(line, clock(row.started, row.ended))
    end

    def under(row) = row.mark || row.extra.nil? ? [] : Array(row.extra.call).map { |text| UNDER + text }
    def footer = @ended ? [''] : ['', "  #{@screen.paint(HINT, :dim)}", '']
  end
end
