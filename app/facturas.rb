# frozen_string_literal: true

module Frijolero
  # Facturas: the tax documents of the ledger's RFC (Cfdis). /facturas adds up one tax
  # year, /facturas/lista shows its documents, and /api/cfdi takes a new one.
  class App
    INVOICE_TYPES = { 'I' => 'Ingreso', 'E' => 'Egreso', 'P' => 'Pago', 'N' => 'Nómina', 'T' => 'Traslado' }.freeze
    # c_CveRetenc, the SAT's catalog of the CFDI de retenciones.
    RETENTION_TYPES = {
      '01' => 'Servicios profesionales', '02' => 'Regalías por derechos de autor', '03' => 'Autotransporte de carga',
      '04' => 'Comisionistas', '05' => 'Arrendamiento', '06' => 'Enajenación de acciones',
      '07' => 'Enajenación de bienes de la LIEPS', '08' => 'Enajenación de inmuebles en escritura pública',
      '09' => 'Enajenación de otros bienes', '10' => 'Adquisición de desperdicios industriales',
      '11' => 'Adquisición de bienes en escritura pública', '12' => 'Adquisición de otros bienes',
      '13' => 'Otros retiros de AFORE', '14' => 'Dividendos', '15' => 'Remanente distribuible', '16' => 'Intereses',
      '17' => 'Arrendamiento en fideicomiso', '18' => 'Pagos a residentes en el extranjero',
      '19' => 'Acciones u operaciones en bolsa', '20' => 'Premios', '21' => 'Fideicomisos no empresariales',
      '22' => 'Planes personales de retiro', '23' => 'Intereses reales de créditos hipotecarios',
      '24' => 'Operaciones financieras derivadas', '25' => 'Otras retenciones', '26' => 'Plataformas tecnológicas',
      '27' => 'Sector financiero', '28' => 'Contribuyentes del RIF'
    }.freeze
    # c_UsoCFDI, D01 to D10: the personal deductions.
    DEDUCTIONS = CfdiCatalogs::USES.select { |code, _| Cfdis::DEDUCTION.match?(code) }.freeze

    get '/facturas' do
      years = Cfdis.years(Ledger.current.id)
      year = tax_year(years)
      erb :facturas, locals: { years: years, year: year, summary: year && Cfdis.year(Ledger.current.id, year),
                               all: params[:todas] == '1' }
    end

    get '/facturas/lista' do
      years = Cfdis.years(Ledger.current.id)
      year = tax_year(years)
      rows = year ? Cfdis.list(Ledger.current.id, year, **list_filters) : []
      erb :facturas_lista, locals: { years:, year:, rows:, filters: list_filters, others: other_years(years - [year]) }
    end

    # One document in full, read from its XML in the bucket (CfdiDetail). When the bucket or
    # the file fails, the page says so and keeps what the row has.
    get '/facturas/:uuid' do
      row = document
      links = CfdiLinks.all.fetch(row['uuid'], [])
      detail = CfdiDetail.read(self.class.s3.get(Config.cfdi_key(row['uuid'])))
      erb :factura, locals: { row: row, detail: detail, links: links }
    rescue S3::Error, CfdiDocument::Invalid
      status 502
      erb :factura, locals: { row: row, detail: nil, links: links }
    end

    # The XML as the SAT gave it: a signed URL of the bucket, or the app's own /pdfs route.
    get '/facturas/:uuid/xml' do
      redirect self.class.s3.presigned_url(Config.cfdi_key(document['uuid'])), 302
    end

    # One XML in the body: a CFDI or a CFDI de retenciones of the RFC of the token's ledger
    # (bin/cfdi). 201 for a new document and 200 for one that the ledger had, with what
    # bin/cfdi lists of it. As in /api/upload, every answer is JSON.
    post '/api/cfdi' do
      api_scope 'cfdi'
      content_type :json
      stored = Cfdis.store(request.body.read(CfdiDocument::MAX_BYTES + 1).to_s, pdfs: self.class.s3)
      status stored.created ? 201 : 200
      JSON.generate(uuid: stored.uuid, nueva: stored.created, **document_summary(stored.uuid))
    rescue CfdiDocument::Invalid => e
      status 422
      JSON.generate(error: e.message)
    rescue S3::Error => e
      status 502
      JSON.generate(error: e.message)
    end

    # What bin/cfdi needs to know what to ask the SAT for: the RFC of the ledger and the day
    # of its latest document of each kind (Cfdis.latest). It is all that a `cfdi` token reads.
    get '/api/cfdi' do
      api_scope 'cfdi'
      content_type :json
      JSON.generate(rfc: Ledger.current.rfc, **Cfdis.latest(Ledger.current.id))
    end

    helpers do
      # What bin/cfdi lists of a document that it sent: the day, the other party and the total.
      def document_summary(uuid)
        row = Cfdis.find(Ledger.current.id, uuid)
        { fecha: row['issued_at'][0, 10], clase: row['kind'], tipo: row['type'], direccion: row['direction'],
          nombre: other_party(row), total: format('%.2f', row['total'] / 1_000_000.0),
          moneda: row['currency'] }
      end

      # { year => count } of the other years that have results for the search of the list.
      # ponytail: one query for each year, and only for a search. Count in SQL if it shows.
      def other_years(years)
        return {} unless list_filters[:query]

        years.to_h { |year| [year, Cfdis.list(Ledger.current.id, year, **list_filters).size] }.reject { |_, n| n.zero? }
      end

      # The row of the document of the URL, which must be one of the current ledger. Nothing
      # reads the bucket before this.
      def document
        uuid = params[:uuid].to_s.downcase
        (uuid.match?(CfdiDocument::UUID) && Cfdis.find(Ledger.current.id, uuid)) || halt(404, 'No hay esa factura')
      end
    end

    helpers do
      # A value of CfdiDetail as HTML: money, a link to another document of the ledger, a
      # value with a note under it, or text.
      def detail_value(value)
        case value
        when Integer then pesos(value)
        when Array then "#{detail_value(value.first)}<span class=\"note\">#{h(value.last)}</span>"
        when Hash then document_link(value[:uuid].to_s.downcase)
        else h(value)
        end
      end

      def document_link(uuid)
        return h(uuid) unless uuid.match?(CfdiDocument::UUID) && Cfdis.find(Ledger.current.id, uuid)

        %(<a href="#{h(ledger_path("/facturas/#{uuid}"))}">#{h(uuid)}</a>)
      end

      # The year of the page: the one in the URL when the ledger has documents of it, else the latest.
      def tax_year(years) = years.include?(params[:period].to_i) ? params[:period].to_i : years.first

      # The filters of the list, each from the URL only when it is one that Cfdis.list takes.
      def list_filters
        direction, type, use, query = params.values_at(:direccion, :tipo, :uso, :q).map(&:to_s)
        { direction: direction[/\A(?:emitido|recibido)\z/], type: (type if Cfdis::TYPES.key?(type)),
          use: use[/\A[A-Z]{1,2}\d{2}\z/], query: query.strip[/.+/m] }.compact # an empty query is nil
      end

      # A link to the list of one year with these filters.
      def list_path(year, **filters)
        ledger_path("/facturas/lista?#{Rack::Utils.build_query({ period: year }.merge(filters))}")
      end

      # Millionths of a peso → '1,234.50'. Display only.
      def pesos(micros) = "#{'-' if micros.negative?}#{thousands(format('%.2f', micros.abs / 1_000_000.0))}"

      # What a document is, in a word or two: 'Nómina', 'Intereses'.
      def document_type(row)
        (row['kind'] == 'retencion' ? RETENTION_TYPES : INVOICE_TYPES).fetch(row['type'], row['type'])
      end
    end
  end
end
