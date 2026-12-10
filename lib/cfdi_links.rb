# frozen_string_literal: true

module Frijolero
  # The link between a transaction of the ledger and its tax documents. The transaction
  # says it, in one line of metadata: `cfdi: "<uuid>"`, with the UUID in lower case. A
  # transaction that several documents explain has their UUIDs in that one line, with a
  # space between them: one deposit can pay two payroll receipts.
  #
  # The ledger is the only place that keeps the link. So a link that a person types by
  # hand counts the same as one that Revisar writes, and a pull or a hand edit cannot
  # leave a second store behind. The way back, from a document to its transaction, is a
  # scan of the ledger's files.
  module CfdiLinks
    KEY = 'cfdi'
    HEADER = /\A(\d{4}-\d\d-\d\d)\s+(?:[*!]|txn)/
    LINK = /\A\s+#{KEY}:\s*"([^"]*)"/
    UUID = /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/

    # { uuid => { file:, line:, date: } }: the transaction that names each document, with its
    # file as /files/ takes it. A ledger that LedgerFiles refuses has no links.
    def self.all
      LedgerFiles.all.each_with_object({}) { |path, links| scan(path, links) }
    rescue LedgerFiles::Unsafe
      {}
    end

    def self.scan(path, links)
      text = File.read(path)
      return unless text.include?("#{KEY}:")

      header = nil
      text.each_line.with_index(1) do |line, number|
        if (date = line[HEADER, 1]) then header = { file: Reports.ledger_file(path), line: number, date: date }
        elsif header && (uuids = line[LINK, 1]) then uuids.downcase.scan(UUID) { |uuid| links[uuid] ||= header }
        end
      end
    end
    private_class_method :scan
  end
end
