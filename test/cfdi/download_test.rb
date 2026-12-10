# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'stringio'
require_relative '../../cfdi/download'
require_relative '../../cfdi/requests'

# The SAT phase of a run, with a SAT that answers from a script and a clock that the pause moves.
class DownloadTest < Minitest::Test
  include CfdiCli

  # `script` is kind => the list of what `status` answers, in order; the last one repeats.
  class FakeSat
    attr_reader :presented, :checks, :downloads
    attr_accessor :refuse

    def initialize(script)
      @script = script
      @presented = []
      @checks = Hash.new(0)
      @downloads = []
    end

    def present(kind, from, to)
      @presented << [kind, from.to_s, to.to_s]
      refuse&.fetch(kind, nil) || CfdiCli::Sat::Presented.new("id-#{kind}", '5000', 'Solicitud Aceptada')
    end

    def status(kind, _id)
      answers = @script.fetch(kind)
      answer = answers[[@checks[kind], answers.size - 1].min]
      @checks[kind] += 1
      answer.is_a?(Exception) ? raise(answer) : answer
    end

    def download(kind, package)
      @downloads << [kind, package]
      "zip of #{package}"
    end
  end

  DONE = Sat::Status.new(:done, '5000', 14, %w[AAA_01 AAA_02], 'Solicitud Aceptada')
  WORKING = Sat::Status.new(:working, '5000', 0, [], 'Solicitud Aceptada')
  EMPTY = Sat::Status.new(:rejected, '5004', 0, [], 'No se encontró la información')
  LATEST = { 'recibidos' => '2026-12-04', 'emitidos' => nil, 'retenciones' => '2026-02-17' }.freeze

  def setup
    @folder = Dir.mktmpdir
    @now = Time.new(2026, 12, 10, 12, 0, 0)
    @out = StringIO.new
  end

  def teardown = FileUtils.rm_rf(@folder)

  def run_with(sat)
    board = Board.new(Ui.new(output: @out), 'prueba', now: -> { @now })
    Download.new(sat: sat, requests: Requests.new(@folder), board: board,
                 pause: ->(seconds) { @now += seconds }).run(LATEST)
  end

  def all_done = { 'recibidos' => [DONE], 'emitidos' => [EMPTY], 'retenciones' => [WORKING, WORKING, EMPTY] }

  def test_each_kind_is_asked_from_three_days_before_its_latest_document_to_yesterday
    sat = FakeSat.new(all_done)

    rows = run_with(sat)

    assert_equal [%w[recibidos 2026-12-01 2026-12-09], %w[emitidos 2020-12-11 2026-12-09],
                  %w[retenciones 2026-02-14 2026-12-09]], sat.presented
    assert_equal %i[ok skip skip], rows.map(&:mark)
    assert_equal ['14 documentos', 'sin documentos en esos días', 'sin documentos en esos días'], rows.map(&:text)
  end

  def test_the_zips_of_a_finished_request_wait_for_their_upload
    sat = FakeSat.new(all_done)

    run_with(sat)

    assert_equal [%w[recibidos AAA_01], %w[recibidos AAA_02]], sat.downloads
    assert_equal 'zip of AAA_02', File.read(File.join(@folder, 'AAA_02.zip'))
    requests = Requests.new(@folder)
    assert_equal(%w[AAA_01 AAA_02], requests.pending.map(&:last))
    assert_equal(%w[done empty empty], JSON.parse(File.read(File.join(@folder, 'solicitudes.json'))).map do |r|
      r['state']
    end)
  end

  def test_a_request_is_checked_after_15_seconds_then_less_often
    sat = FakeSat.new(all_done)
    start = @now

    run_with(sat)

    assert_equal 3, sat.checks['retenciones']
    assert_in_delta 15 + 30 + 60, @now - start, 3
    assert_includes @out.string, 'Retenciones   14 feb 2026 → 09 dic 2026  el SAT la prepara'
    assert_includes @out.string, 'Recibidas     01 dic 2026 → 09 dic 2026  14 documentos'
  end

  def test_the_same_days_are_not_asked_twice
    run_with(FakeSat.new(all_done))
    again = FakeSat.new(all_done)

    rows = run_with(again)

    assert_empty again.presented
    assert_equal ['ya pediste esos días: nada nuevo'] * 3, rows.map(&:text)
  end

  # The person stopped the run, or the SAT took days: the next run asks about the same id.
  def test_a_request_that_waits_goes_on_in_the_next_run_and_is_not_presented_again
    Requests.new(@folder).add('recibidos', '2026-11-20', '2026-11-30', 'id-viejo', @now - 7200)
    sat = FakeSat.new(all_done)

    rows = run_with(sat)

    assert_equal %w[emitidos retenciones], sat.presented.map(&:first)
    assert_equal ['2026-11-20', '2026-11-30', :ok], [rows.first.from, rows.first.to, rows.first.mark]
  end

  def test_a_refusal_says_why_and_nothing_waits
    sat = FakeSat.new(all_done)
    sat.refuse = { 'recibidos' => Sat::Presented.new(nil, '5002', 'Se agotó'),
                   'emitidos' => Sat::Presented.new(nil, '301', 'XML mal formado') }

    rows = run_with(sat)

    assert_equal [:no, 'el SAT ya entregó esos días dos veces, y no los entrega más'],
                 rows[0].to_h.values_at(:mark, :text)
    assert_equal [:no, 'el SAT no la aceptó: XML mal formado (301)'], rows[1].to_h.values_at(:mark, :text)
    assert_equal 1, sat.presented.count { |kind,| kind == 'recibidos' }, 'presented once, never again'
  end

  def test_a_check_that_fails_or_says_something_else_keeps_waiting_and_a_rejection_ends_it
    odd = Sat::Status.new(nil, '404', 0, [], 'Error no controlado')
    gone = Sat::Status.new(:expired, '5000', 0, [], 'Vencida')
    sat = FakeSat.new('recibidos' => [Sat::Error.new('No hubo respuesta del SAT'), odd, DONE], 'emitidos' => [gone],
                      'retenciones' => [EMPTY])

    rows = run_with(sat)

    assert_equal :ok, rows[0].mark
    assert_equal 3, sat.checks['recibidos']
    assert_equal [:no, 'el SAT la rechazó: Vencida (5000)'], rows[1].to_h.values_at(:mark, :text)
    assert_includes @out.string, 'No hubo respuesta del SAT'
  end

  def test_a_zip_that_is_on_disk_is_not_downloaded_again
    File.write(File.join(@folder, 'AAA_01.zip'), 'the one from before')
    sat = FakeSat.new(all_done)

    run_with(sat)

    assert_equal [%w[recibidos AAA_02]], sat.downloads
    assert_equal 'the one from before', File.read(File.join(@folder, 'AAA_01.zip'))
  end
end
