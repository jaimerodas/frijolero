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
    DEDUCTIONS = {
      'D01' => 'Honorarios médicos, dentales y hospitalarios', 'D02' => 'Gastos médicos por incapacidad o discapacidad',
      'D03' => 'Gastos funerales', 'D04' => 'Donativos', 'D05' => 'Intereses reales de créditos hipotecarios',
      'D06' => 'Aportaciones voluntarias al SAR', 'D07' => 'Primas de seguros de gastos médicos',
      'D08' => 'Transporte escolar obligatorio', 'D09' => 'Depósitos para el ahorro y planes de pensiones',
      'D10' => 'Colegiaturas'
    }.freeze

    get '/facturas' do
      years = Cfdis.years(Ledger.current.id)
      year = tax_year(years)
      erb :facturas, locals: { years: years, year: year, summary: year && Cfdis.year(Ledger.current.id, year),
                               all: params[:todas] == '1' }
    end

    get '/facturas/lista' do
      years = Cfdis.years(Ledger.current.id)
      year = tax_year(years)
      erb :facturas_lista, locals: { years: years, year: year, filters: list_filters,
                                     rows: year ? Cfdis.list(Ledger.current.id, year, **list_filters) : [] }
    end

    # The XML as the SAT gave it: a signed URL of the bucket, or the app's own /pdfs route.
    get '/facturas/:uuid/xml' do
      uuid = params[:uuid].to_s
      halt 404, 'No hay esa factura' unless uuid.match?(CfdiDocument::UUID) && Cfdis.find(Ledger.current.id, uuid)

      redirect self.class.s3.presigned_url(Config.cfdi_key(uuid)), 302
    end

    # One XML in the body: a CFDI or a CFDI de retenciones of the RFC of the token's ledger
    # (bin/cfdi-push). 201 for a new document and 200 for one that the ledger had. As in
    # /api/upload, every answer is JSON.
    post '/api/cfdi' do
      api_scope 'cfdi'
      content_type :json
      stored = Cfdis.store(request.body.read(CfdiDocument::MAX_BYTES + 1).to_s, pdfs: self.class.s3)
      status stored.created ? 201 : 200
      JSON.generate(uuid: stored.uuid, nueva: stored.created)
    rescue CfdiDocument::Invalid => e
      status 422
      JSON.generate(error: e.message)
    rescue S3::Error => e
      status 502
      JSON.generate(error: e.message)
    end

    helpers do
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
