# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'
require 'tmpdir'
require_relative '../../cfdi/cli'

# The small parts of bin/cfdi: the screen, the two clients of other programs, and the upload.
class PartsTest < Minitest::Test
  include CfdiCli

  # A terminal that keeps what it gets.
  class Terminal < StringIO
    def tty? = true
  end

  # What the block of lines looks like at the end: the lines that the escapes leave.
  def screen(text)
    lines = ['']
    row = 0
    text.scan(/\e\[(\d*)A|\e\[2K|\e\[\??[\d;]*[a-zA-Z]|\n|[^\e\n]+/m) do
      match = Regexp.last_match
      if match[1] then row -= match[1].to_i
      elsif match[0] == "\e[2K" then lines[row] = ''
      elsif match[0] == "\n" then lines[row += 1] ||= ''
      elsif !match[0].start_with?("\e") then lines[row] += match[0]
      end
    end
    lines
  end

  def test_in_a_terminal_the_block_is_drawn_over_itself
    out = Terminal.new
    ui = Ui.new(output: out, env: {})

    ui.say('antes')
    ui.live(['uno: espera', 'dos: espera'])
    ui.live(['uno: listo', 'dos: espera'])
    ui.live(['uno: listo', 'dos: listo'])
    ui.say('después')
    ui.live(['otra'])

    assert_equal ['antes', 'uno: listo', 'dos: listo', 'después', 'otra', ''], screen(out.string)
    assert_includes ui.paint('x', :bold, :yellow), "\e[1;33mx\e[0m"
  end

  def test_into_a_file_there_are_no_colors_and_a_line_goes_once_per_change
    out = StringIO.new
    ui = Ui.new(output: out)

    ui.live(['uno ⠋ 0:01', 'dos ⠋ 0:01'], ['uno: espera', 'dos: espera'])
    ui.live(['uno ⠙ 0:02', 'dos ⠙ 0:02'], ['uno: espera', 'dos: espera'])
    ui.live(['uno ✓', 'dos ⠹ 0:03'], ['uno: listo', 'dos: espera'])

    assert_equal "uno: espera\ndos: espera\nuno: listo\n", out.string
    assert_equal 'x', ui.paint('x', :red)
    assert_equal 'x', Ui.new(output: Terminal.new, env: { 'NO_COLOR' => '1' }).paint('x', :red)
  end

  def test_the_bar_the_clock_the_day_and_the_money
    ui = Ui.new(output: StringIO.new)

    assert_equal "#{'━' * 28} 7 de 14", ui.bar(7, 14)
    assert_equal "#{'━' * 28} 0 de 0", ui.bar(0, 0)
    assert_equal(['0:00', '0:42', '12:05', '3 h 12 min'], [-3, 42, 725, 11_530].map { |seconds| Ui.clock(seconds) })
    assert_equal '06 dic 2026', Ui.day(Date.new(2026, 12, 6))
    assert_equal ['$1,249.00', '$48,210.50', '$0.99', '$1,000.00 USD'],
                 [Ui.money('1249.00'), Ui.money('48210.5'), Ui.money('0.99'), Ui.money('1000.00', 'USD')]
  end

  def test_the_questions_take_a_default_and_ask_again_for_a_number_that_is_not_one
    out = StringIO.new
    ui = Ui.new(input: StringIO.new("\n  otra  \n\nN\n9\nx\n2\n"), output: out)

    assert_equal %w[una otra], [ui.ask('¿Cuál?', default: 'una'), ui.ask('¿Cuál?', default: 'una')]
    assert_equal [true, false], [ui.yes?('¿Sí?'), ui.yes?('¿Sí?')]
    assert_equal 1, ui.choose('¿Cuál?', %w[a b])
    assert_includes out.string, '1. a'
  end

  def test_frijolero_reads_the_days_and_says_when_the_token_is_not_one_for_invoices
    calls = []
    answers = [[200, '{"rfc":"PEPJ800101AB1","recibidos":"2026-12-04"}'], [401, '{"error":"unauthorized"}'],
               [500, 'boom']]
    frijolero = Frijolero.new('https://x.example', 'tok', request: lambda { |method, body|
      calls << [method, body]
      answers[calls.size - 1]
    })

    assert_equal({ 'rfc' => 'PEPJ800101AB1', 'recibidos' => '2026-12-04' }, frijolero.latest)
    assert_includes assert_raises(Frijolero::Error) { frijolero.latest }.message, 'debe ser uno para «Subir facturas»'
    assert_equal 'Frijolero respondió 500: boom', assert_raises(Frijolero::Error) { frijolero.latest }.message
    assert_equal [[:get, nil]] * 3, calls
  end

  # The bucket of Frijolero fails now and then: the same document goes again, three times at most.
  def test_an_upload_tries_a_502_three_times
    codes = [502, 502, 201, 422, 502, 502, 502]
    frijolero = Frijolero.new('https://x.example', 'tok', pause: 0, request: lambda { |_, _|
      code = codes.shift
      [code, code == 422 ? '{"error":"no es XML"}' : '{"uuid":"a"}']
    })

    assert_equal Frijolero::Sent.new(:new, { 'uuid' => 'a' }), frijolero.upload('<a/>')
    assert_equal Frijolero::Sent.new(:rejected, { 'error' => 'no es XML' }), frijolero.upload('hola')
    assert_includes assert_raises(Frijolero::Error) { frijolero.upload('<a/>') }.message, 'Frijolero respondió 502'
    assert_empty codes
  end

  def test_1password_gives_the_error_of_op_without_its_date
    run = lambda { |*arguments|
      arguments.first == 'read' ? ["[ERROR] 2026/12/10 10:00:00 \"x\" isn't an item\n", false] : ['[]', true]
    }
    one_password = OnePassword.new(run: run)

    assert_equal %("x" isn't an item), assert_raises(OnePassword::Error) { one_password.read('op://a/x/y') }.message
    assert_empty one_password.search('x')
    assert OnePassword.reference?('op://a/b/c')
    refute OnePassword.reference?('~/efirma/mi.cer')
  end

  def test_the_summary_lists_the_new_documents_and_why_one_was_refused
    out = StringIO.new
    detail = { 'fecha' => '2026-12-08', 'clase' => 'retencion', 'tipo' => '16', 'direccion' => 'recibido',
               'nombre' => 'BANCO DE EJEMPLO CON UN NOMBRE MUY LARGO, S.A.', 'total' => '600.00', 'moneda' => 'USD' }
    results = Hash.new { |_, xml| Frijolero::Sent.new(:new, detail.merge('fecha' => "2026-11-#{xml[/\d+/]}")) }
    results['<malo/>'] = Frijolero::Sent.new(:rejected, { 'error' => 'El documento no es de PEPJ800101AB1' })
    results['<viejo/>'] = Frijolero::Sent.new(:known, {})
    frijolero = Object.new
    frijolero.define_singleton_method(:upload) { |xml| results[xml] }

    Dir.mktmpdir do |folder|
      (10..41).each { |day| File.write(File.join(folder, "#{day}.xml"), "<doc#{day}/>") }
      File.write(File.join(folder, 'malo.xml'), '<malo/>')
      File.write(File.join(folder, 'viejo.xml'), '<viejo/>')
      upload = Upload.new(frijolero: frijolero, screen: Ui.new(output: out))
      upload.send_all([folder])
      upload.summary
    end

    assert_includes out.string, '32 nuevas · 1 que ya estaba · 1 rechazada'
    assert_includes out.string,
                    '2026-11-41  recibida  BANCO DE EJEMPLO CON UN NOMBRE MU…  retención           $600.00 USD'
    assert_equal 30, out.string.scan('retención').size
    assert_includes out.string, 'y 2 más'
    assert_includes out.string, 'malo.xml: El documento no es de PEPJ800101AB1'
  end
end
