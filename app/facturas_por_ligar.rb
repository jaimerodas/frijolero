# frozen_string_literal: true

module Frijolero
  # "Por ligar", the third page of Facturas: the documents of a tax year that have one sure
  # transaction (CfdiCandidates.pairs), each with a ticked box, and one save for all.
  # Reopens App. It loads before `factura`, whose route would take this path.
  #
  # The trust boundary: the save finds the pairs again, under the ledger's lock, and writes
  # the ones whose box came ticked. A value of the form only chooses among them.
  class App
    get '/facturas/por-ligar' do
      years = Cfdis.years(Ledger.current.id)
      year = tax_year(years)
      erb :facturas_por_ligar, locals: { years: years, year: year, error: nil, **(year ? link_pairs(year) : {}) }
    rescue Reports::Error => e
      status 502
      erb :facturas_por_ligar, locals: { years: years, year: year, error: e.message }
    end

    # One commit (or, in "Varios cambios", one held save) for every ticked pair. A pair that
    # the ledger no longer has, because a file changed under the page, is not written: the
    # page that follows shows what is left.
    post '/facturas/por-ligar' do
      year = tax_year(Cfdis.years(Ledger.current.id)) or halt 404
      ticked = Array(params[:pair]).grep(String)
      saving_links do
        pairs = link_pairs(year)[:pairs].select { |pair| ticked.include?(pair_value(*pair)) }
        next if pairs.empty?

        write_links(:add, pairs.map { |row, transaction| [row['uuid'], *PICK.match(transaction[:pick]).captures] })
        commit("Facturas de #{year}: #{pairs.one? ? '1 ligada' : "#{pairs.size} ligadas"} a su transacción")
      end
      redirect "/facturas/por-ligar?period=#{year}"
    end

    helpers do
      # { pairs:, unlinked: }: the sure pairs of the year, and how many of its documents
      # have no link and no pair.
      def link_pairs(year)
        rows = Cfdis.list(Ledger.current.id, year).reject { |row| cfdi_links.key?(row['uuid']) }
        pairs = CfdiCandidates.pairs(rows, cfdi_links, reports: self.class.reports)
        { pairs: pairs, unlinked: rows.size - pairs.size }
      end

      # What the box of a pair sends: the document and the pick of its transaction.
      def pair_value(row, transaction) = "#{row['uuid']}|#{transaction[:pick]}"
    end
  end
end
