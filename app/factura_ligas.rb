# frozen_string_literal: true

module Frijolero
  # The links of one tax document with the transactions of the ledger, from the page of
  # the document: POST /facturas/<uuid>/ligar writes the document in the `cfdi:` line of
  # each transaction that the person ticked, and /desligar takes it out. Reopens App.
  #
  # The trust boundary: the UUID is the one of the URL, after the `document` helper. A
  # `pick` of the form names a file and a line, which LedgerEdit checks, and a digest of
  # the transaction as the page showed it. No value of the form becomes a link.
  class App
    PICK = /\A(.+)\|(\d+)\|(\h+)\z/
    LINK_CHANGES = { 'ligar' => :add, 'desligar' => :remove }.freeze

    # One save is one commit (or, in "Varios cambios", one held save), under the ledger's
    # lock. Then the page of the document, with the filters of the list that it came from.
    # A failure is plain text, as in the editors, and the ledger is as it was.
    post '/facturas/:uuid/:change' do
      change = LINK_CHANGES[params[:change]] or pass
      row = document
      picks = Array(params[:pick]).grep(String).filter_map { |pick| PICK.match(pick)&.captures }
      Ledger.lock { commit(link_message(row, change, write_links(row['uuid'], change, picks))) } unless picks.empty?
      redirect "/facturas/#{row['uuid']}#{"?#{Rack::Utils.build_query(list_keep)}" unless list_keep.empty?}"
    rescue LedgerEdit::NotFound
      halt 404, 'No existe esa transacción'
    rescue LedgerEdit::Stale
      halt 409, 'El ledger cambió desde que abriste la factura. Regresa, recarga la página e intenta de nuevo.'
    rescue LedgerEdit::Invalid => e
      halt 422, "El ledger no valida con esa liga, y quedó como estaba:\n#{e.message}"
    rescue Reports::Error => e
      halt 502, "No se pudo validar el ledger: #{e.message}"
    rescue LedgerRepo::Error => e
      halt 502, "Guardado en el servidor, pero no se pudo subir: #{e.message}"
    end

    helpers do
      # Writes the change in each picked transaction, and gives each as its date and its
      # words. The last transaction of a file goes first, so a new line moves no other pick.
      # ponytail: each transaction is its own check of the ledger, before and after. Make
      # it one check for all if a person links many at once.
      def write_links(uuid, change, picks)
        edits = picks.sort_by { |file, line, _| [file, -line.to_i] }.map do |file, line, digest|
          [LedgerEdit.new(file: file, line: line, checker: self.class.reports), digest]
        end
        restoring(edits.map { |edit, _| edit.path }) do
          edits.map do |edit, digest|
            write_link(edit, digest, uuid, change)
          end
        end
      end

      # Stale when the transaction no longer reads as the page showed it.
      def write_link(edit, digest, uuid, change)
        text = edit.block[:text]
        raise LedgerEdit::Stale unless text.match?(CfdiLinks::HEADER) && CfdiCandidates.digest(text) == digest

        edit.save(original: text, edited: CfdiLinks.public_send(change, text, uuid))
        header = Beancount::Header.parse(text.lines.first)
        "#{text[0, 10]} #{[header&.payee, header&.narration].compact.join(': ')}"
      end

      def link_message(row, change, transactions)
        "Factura de #{other_party(row)}: #{change == :add ? 'ligada a' : 'sin la liga a'} #{transactions.join(', ')}"
      end
    end

    helpers do
      # Runs the block, and puts each file back as it was when the block raises.
      def restoring(paths)
        before = paths.to_h { |path| [path, File.read(path)] }
        yield
      rescue StandardError
        before&.each { |path, text| File.write(path, text) }
        raise
      end

      # The candidates of the page (CfdiCandidates). None when rledger fails: the page of a
      # document does not depend on the state of the ledger.
      def link_candidates(row, links, search)
        CfdiCandidates.of(row, links, reports: self.class.reports, search: search)
      rescue Reports::Error
        []
      end
    end
  end
end
