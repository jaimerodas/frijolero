# frozen_string_literal: true

require 'io/console'

module CfdiCli
  # What bin/cfdi writes in the terminal and what it asks. In a terminal it has colors and
  # a block of lines that it draws again in place; into a file or a pipe it writes plain
  # lines, and a line of the block only when what it says changes.
  class Ui
    STYLES = { bold: 1, dim: 2, red: 31, green: 32, yellow: 33, blue: 34, cyan: 36 }.freeze
    SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏].freeze
    MARKS = { ok: ['✓', :green], no: ['✗', :red], wait: ['·', :dim], skip: ['–', :dim], warn: ['!', :yellow] }.freeze
    LABEL = 13

    def initialize(input: $stdin, output: $stdout, env: ENV)
      @input = input
      @output = output
      @terminal = output.respond_to?(:tty?) && output.tty?
      @color = @terminal && !env.key?('NO_COLOR')
      @drawn = []
    end

    def paint(text, *styles) = @color ? "\e[#{STYLES.values_at(*styles).join(';')}m#{text}\e[0m" : text.to_s

    def say(text = '')
      @drawn = []
      @output.puts(text)
    end

    def title(text) = say("\n  #{paint('FRIJOLERO', :bold, :yellow)}  #{paint(text, :dim)}\n\n")
    def heading(text) = say("\n  #{paint(text, :bold)}")
    def note(text) = say("  #{paint(text, :dim)}")

    # One line of a list: a mark, a label of fixed width and what happened.
    def line(mark, label, text, tick = 0)
      sign, style = MARKS.fetch(mark) { [SPINNER[tick % SPINNER.size], :cyan] }
      "  #{paint(sign, style)} #{paint(label.to_s.ljust(LABEL), :bold)} #{text}"
    end

    def report(mark, label, text) = say(line(mark, label, text))

    # Draws `lines` over the block that the last call drew. `plain` is the same lines
    # without what changes each second: what a file gets, once per change.
    def live(lines, plain = lines)
      return redraw(lines) if @terminal

      plain.each_with_index { |text, index| @output.puts(text) unless @drawn[index] == text }
      @drawn = plain
    end

    def bar(done, total, width = 28)
      filled = total.zero? ? width : (width * done / total)
      "#{paint('━' * filled, :yellow)}#{paint('━' * (width - filled), :dim)} #{done} de #{total}"
    end

    def ask(question, default: nil)
      @drawn = []
      @output.print("  #{question}#{" #{paint("[#{default}]", :dim)}" if default}: ")
      answer = typed(@input.gets).strip
      answer.empty? ? default.to_s : answer
    end

    def yes?(question, default: true)
      answer = ask("#{question} #{paint(default ? '[S/n]' : '[s/N]', :dim)}").downcase
      answer.empty? ? default : answer.start_with?('s', 'y')
    end

    # The index of the option that the person picks from a numbered list.
    def choose(question, options)
      options.each_with_index { |option, index| say("    #{paint("#{index + 1}.", :cyan)} #{option}") }
      loop do
        picked = ask(question, default: 1).to_i
        return picked - 1 if picked.between?(1, options.size)
      end
    end

    # A secret: the terminal does not show what the person types.
    def secret(question)
      @drawn = []
      @output.print("  #{question}: ")
      answer = @input.respond_to?(:noecho) && @input.tty? ? @input.noecho(&:gets) : @input.gets
      @output.puts
      typed(answer).chomp
    end

    # 0:42, 12:05, and "3 h 12 min" from the hour on.
    def self.clock(seconds)
      minutes, seconds = seconds.to_i.clamp(0..).divmod(60)
      minutes < 60 ? format('%<m>d:%<s>02d', m: minutes, s: seconds) : "#{minutes / 60} h #{minutes % 60} min"
    end

    MONTHS = %w[ene feb mar abr may jun jul ago sep oct nov dic].freeze

    # "06 dic 2026" of a date or of its ISO text.
    def self.day(date)
      year, month, day = date.to_s.split('-')
      "#{day} #{MONTHS[month.to_i - 1]} #{year}"
    end

    def self.money(amount, currency = 'MXN')
      whole, cents = format('%.2f', amount.to_f).split('.')
      "$#{whole.reverse.scan(/\d{1,3}/).join(',').reverse}.#{cents}#{" #{currency}" unless currency == 'MXN'}"
    end

    private

    # With nobody to answer (the input ended), a question stops the run as Ctrl-C does:
    # an empty answer would make a question that asks again ask forever.
    def typed(answer) = answer || raise(Interrupt)

    # Up to the first line of the block, then each line over the old one. The terminal
    # cuts a long line instead of wrapping it, so the block keeps its height.
    def redraw(lines)
      @output.print("\e[?7l#{"\e[#{@drawn.size}A" unless @drawn.empty?}")
      lines.each { |text| @output.print("\e[2K#{text}\n") }
      @output.print("\e[?7h")
      @output.flush
      @drawn = lines
    end
  end
end
