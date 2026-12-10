# frozen_string_literal: true

require_relative 'frijolero'
require_relative 'packages'
require_relative 'ui'

module CfdiCli
  # Sends the XML of zips and folders to Frijolero, one by one, with a bar, and then says
  # what happened: how many documents are new, and which ones.
  class Upload
    TYPES = { 'I' => 'factura', 'E' => 'nota de crédito', 'P' => 'pago', 'N' => 'nómina', 'T' => 'traslado' }.freeze
    LISTED = 30
    NAME = 34

    Totals = Struct.new(:new, :known, :rejected)

    def initialize(frijolero:, screen:)
      @frijolero = frijolero
      @ui = screen
      @totals = Totals.new([], 0, [])
    end

    attr_reader :totals

    # Sends every XML of `sources`. Frijolero::Error when Frijolero stops answering: what
    # went before it is in `totals`, and the same sources can go again.
    def send_all(sources)
      Packages.open(sources) do |files|
        files.each_with_index do |file, index|
          progress(index, files.size)
          count(file, @frijolero.upload(File.binread(file)))
        end
        progress(files.size, files.size)
      end
    end

    def summary
      @ui.say
      @ui.say("  #{counts}")
      listing
      totals.rejected.each { |name, reason| @ui.report(:no, 'Rechazada', "#{name}: #{reason}") }
    end

    private

    def progress(done, total)
      @ui.live(["  #{@ui.paint('Subiendo'.ljust(Ui::LABEL + 2), :bold)} #{@ui.bar(done, total)}"], [])
    end

    def count(file, sent)
      case sent.result
      when :new then totals.new << sent.detail
      when :known then totals.known += 1
      else totals.rejected << [File.basename(file), sent.detail['error']]
      end
    end

    def counts
      [[totals.new.size, %w[nueva nuevas], :green], [totals.known, ['que ya estaba', 'que ya estaban'], :dim],
       [totals.rejected.size, %w[rechazada rechazadas], :red]]
        .reject { |count, _, style| count.zero? && style == :red }.map { |part| counted(*part) }.join(' · ')
    end

    def counted(count, words, style) = @ui.paint("#{count} #{words[count == 1 ? 0 : 1]}", count.zero? ? :dim : style)

    # The new documents, the latest first.
    def listing
      rows = newest
      @ui.say unless rows.empty?
      rows.first(LISTED).each { |document| @ui.say("  #{row(document)}") }
      @ui.note("y #{rows.size - LISTED} más") if rows.size > LISTED
    end

    def newest = totals.new.sort_by { |document| document['fecha'].to_s }.reverse

    def row(document)
      [@ui.paint(document['fecha'], :dim), document['direccion'] == 'emitido' ? 'emitida ' : 'recibida',
       name(document['nombre'].to_s).ljust(NAME), type(document).ljust(15),
       amount(document).rjust(14)].join('  ')
    end

    # A payment receipt has the currency XXX and no amount.
    def amount(document) = document['moneda'] == 'XXX' ? '' : Ui.money(document['total'], document['moneda'])
    def name(text) = text.size > NAME ? "#{text[0, NAME - 1]}…" : text

    def type(document)
      document['clase'] == 'retencion' ? 'retención' : TYPES.fetch(document['tipo'], document['tipo'])
    end
  end
end
