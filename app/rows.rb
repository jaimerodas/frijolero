# frozen_string_literal: true

module Frijolero
  # One transaction as a row (_txn.erb), the same in the journal and on a statement. Reopens App.
  class App
    # What a row may leave out.
    TXN = { statement: nil, open: false, err: nil, tail: nil, original: nil, fixme: false, rule: nil,
            running: nil }.freeze

    helpers do
      def txn(row) = erb(:_txn, layout: false, locals: TXN.merge(row))

      # ` class="debit"` for money out and ` class="credit"` for money in. Nothing for zero. HTML.
      def side(amount) = { -1 => ' class="debit"', 1 => ' class="credit"' }[amount <=> 0]

      # The words of a row. `original` is the bank's description, which exists apart from the
      # narration only after a rule or an edit replaced it: then it goes under the postings.
      # A narration that is still the bank's (`raw`) shows whole, with its RFC and /REF part muted.
      def row_text(narration, original, raw:)
        return { text: narration, original: original } if original
        return { text: narration } unless raw

        text, tail = split_description(narration)
        { text: text, tail: tail }
      end

      def fixme?(accounts) = accounts.include?(BeancountDetailer::FIXME)
    end

    helpers do
      # A transaction of the journal: the amount is the sum of the matched postings, and each
      # account links to its journal. Only a row of a statement file has the bank's narration.
      def journal_txn(txn, period)
        link = journal_statement_link(txn[:file])
        txn.slice(:date, :file, :line, :flag, :payee, :sum, :running).merge(
          row_text(txn[:narration], txn[:original], raw: !link.nil?), journal_postings(txn[:postings], period),
          statement: link && ledger_path(link), err: row_error(txn[:file], txn[:line])
        )
      end

      def journal_postings(postings, period)
        { fixme: fixme?(postings.map { |p| p[:account] }), postings: postings.map { |p| journal_posting(p, period) } }
      end

      def journal_posting(posting, period)
        currency, number = posting[:amount].first
        { html: account_links(posting[:account], period), amount: number, currency: currency,
          klass: ('matched' if posting[:matched]) }
      end
    end

    helpers do
      # A movement of a statement, open: the account of the statement first, with the amount of
      # the row, so the headline shows that amount only while the row is folded. `rule` is the
      # action and the `back` of "Hacer regla", for a row with no account yet.
      def statement_txn(row, file, rule)
        fixme = fixme?(row[:accounts])
        row.slice(:date, :line, :flag, :payee).merge(
          row_text(row[:narration] || row[:description], (row[:description] if row[:narration]), raw: true),
          file: file, open: true, fixme: fixme, sum: { row[:currency] => row[:amount] }.compact,
          rule: (row.slice(:description, :amount).merge(rule) if fixme), postings: statement_postings(row)
        )
      end

      def statement_postings(row)
        [row.slice(:amount, :currency).merge(html: account_name(row[:source]), klass: 'source'),
         *row[:postings].map { |p| p.slice(:amount, :currency).merge(html: account_name(p[:account])) }]
      end

      # An account that is no link: escaped, and a long name may wrap after a colon, as in the journal. HTML.
      def account_name(account) = h(account).gsub(':', ':<wbr>')
    end
  end
end
