# frozen_string_literal: true

module CfdiCli
  # The questions of bin/cfdi, as the forms of Bubble Tea do them. With a keyboard, a
  # question holds the screen: yes or no and a list move with the arrows, Enter takes what
  # is marked, and an answered question becomes one line. Without a keyboard (a pipe, a
  # test) each answer is a line of the input.
  module Prompts
    ARROWS = { '[A' => :back, '[D' => :back, 'OA' => :back, 'OD' => :back,
               '[B' => :forth, '[C' => :forth, 'OB' => :forth, 'OC' => :forth }.freeze
    PLAIN = { "\r" => :enter, "\n" => :enter, "\t" => :forth }.freeze
    YES = { 's' => 0, 'y' => 0, 'n' => 1 }.freeze

    # Enter alone takes the default.
    def ask(question, default: nil)
      asking do
        @output.print("  #{question}#{" #{paint("(#{default})", :dim)}" if default} #{paint('›', :cyan)} ")
        answer = typed(@input.gets).strip
        answer = default.to_s if answer.empty?
        answered(1, question, answer)
        answer
      end
    end

    def yes?(question, default: true)
      return select(question, %w[Sí No], default ? 0 : 1, YES, wide: true).zero? if @keys

      answer = ask("#{question} #{paint(default ? '[S/n]' : '[s/N]', :dim)}").downcase
      answer.empty? ? default : answer.start_with?('s', 'y')
    end

    # The index of the option that the person picks.
    def choose(question, options)
      return select(question, options, 0, (1..options.size).to_h { |number| [number.to_s, number - 1] }) if @keys

      options.each_with_index { |option, index| say("    #{paint("#{index + 1}.", :cyan)} #{option}") }
      loop do
        picked = ask(question, default: 1).to_i
        return picked - 1 if picked.between?(1, options.size)
      end
    end

    # A secret: the terminal does not show what the person types.
    def secret(question)
      asking do
        @output.print("  #{question} #{paint('›', :cyan)} ")
        answer = typed(@input.tty? ? @input.noecho(&:gets) : @input.gets).chomp
        @output.puts
        answered(1, question, '••••••••')
        answer
      end
    end

    private

    # With nobody to answer (the input ended), a question stops the run as Ctrl-C does:
    # an empty answer would make a question that asks again ask forever.
    def typed(answer) = answer || raise(Interrupt)

    # A question holds the screen, so the block does not draw over it. Without a keyboard
    # the question cannot be taken off the screen after, so in a terminal the block ends.
    def asking
      @lock.synchronize do
        settle if @terminal && !@keys
        @output.print("\e[?25h") if @keys
        hear(true) if @frame
        yield
      ensure
        hear(false) if @frame
      end
    end

    # The question and its answer in one line, over the `height` lines that the question
    # took. Under a block, the question only goes: the block stays in one piece.
    def answered(height, question, answer)
      return unless @keys

      overwrite(height, @frame ? [] : ["  #{paint('✓', :green)} #{question} #{paint(answer, :cyan)}"])
    end

    # The options in a line (`wide`) or in a list, with one marked, until a key picks one.
    # `shortcuts` is key => the option that it picks at once.
    def select(question, options, marked, shortcuts, wide: false)
      asking do
        draw = ->(at) { wide ? [across(question, options, at)] : down(question, options, at) }
        marked, height = pick(draw, marked, options.size, shortcuts)
        answered(height, question, options[marked])
        marked
      ensure
        @output.print("\e[?25h")
      end
    end

    # Draws the options again after each key. Gives the one that was picked, and how many
    # lines the options took.
    def pick(draw, marked, size, shortcuts)
      height = 0
      loop do
        lines = draw.call(marked)
        @output.print("\e[?25l")
        overwrite(height, lines)
        height = lines.size
        marked, picked = move(marked, size, key, shortcuts)
        return [marked, height] if picked
      end
    end

    def across(question, options, marked)
      choices = options.each_with_index.map { |text, index| option(text, index == marked) }
      "  #{question}  #{choices.join('  ')}   #{paint('←/→ · Enter', :dim)}"
    end

    def down(question, options, marked)
      ["  #{question}  #{paint('↑/↓ · Enter', :dim)}"] +
        options.each_with_index.map { |text, index| "    #{option(text, index == marked)}" }
    end

    def option(text, marked) = marked ? paint("❯ #{text}", :bold, :cyan) : "  #{text}"

    # The option that is marked after `key`, and whether the key picked it.
    def move(marked, size, key, shortcuts)
      case key
      when :enter then [marked, true]
      when :back then [(marked - 1) % size, false]
      when :forth then [(marked + 1) % size, false]
      else shortcuts.key?(key) ? [shortcuts[key], true] : [marked, false]
      end
    end

    # One key: :enter, :back, :forth or its letter. An arrow is three characters.
    def key
      char = @input.getch
      raise Interrupt if [nil, "\u0003", "\u0004"].include?(char)
      return ARROWS[Array.new(2) { @input.getch(min: 0, time: 0.05) }.join] if char == "\e"

      PLAIN.fetch(char) { char.downcase }
    end
  end
end
