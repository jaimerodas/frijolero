# frozen_string_literal: true

require 'net/http'
require 'rexml/document'
require_relative 'sat_messages'

module CfdiCli
  # The SAT's Descarga Masiva web service, for the three things that bin/cfdi asks for: the
  # CFDI that a person received, the ones that they issued, and their retenciones, which
  # another host serves. A request is slow: `present` gives its id, `status` says when the
  # SAT has finished it, and `download` gets each of its packages, a zip of XML.
  class Sat
    class Error < StandardError; end

    Presented = Data.define(:id, :code, :message)
    Status = Data.define(:state, :code, :documents, :packages, :message)

    # kind => the host of its service, the side of its request, and the attribute of the person.
    KINDS = { 'recibidos' => %w[cfdi Recibidos RfcReceptor], 'emitidos' => %w[cfdi Emitidos RfcEmisor],
              'retenciones' => %w[reten Recibidos RfcReceptor] }.freeze
    STATES = { 1 => :accepted, 2 => :working, 3 => :done, 4 => :failed, 5 => :rejected, 6 => :expired }.freeze
    ACTIONS = 'http://DescargaMasivaTerceros.sat.gob.mx/I'
    SIGN_IN = 'http://DescargaMasivaTerceros.gob.mx/IAutenticacion/Autentica'
    HEADERS = { 'Content-Type' => 'text/xml;charset="utf-8"', 'Accept' => 'text/xml',
                'Cache-Control' => 'no-cache' }.freeze
    TOKEN_SECONDS = 240 # the SAT gives a token for five minutes
    NETWORK = [SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError].freeze

    # `post` is ->(url, headers, body) { the body of the answer }: the tests give their own.
    def initialize(efirma, post: Sat.method(:post), clock: Time.method(:now))
      @efirma = efirma
      @post = post
      @clock = clock
      @tokens = {}
    end

    # Asks for the documents of `kind` from the day `from` to the day `to`. `type` is CFDI
    # (the XML) or Metadata (the list). An XML request takes the valid documents only.
    def present(kind, from, to, type = 'CFDI')
      host, side, party = KINDS.fetch(kind)
      attributes = { 'FechaFinal' => "#{to}T23:59:59", 'FechaInicial' => "#{from}T00:00:00", party => @efirma.rfc,
                     'RfcSolicitante' => @efirma.rfc, 'TipoSolicitud' => type }
      attributes['EstadoComprobante'] = 'Vigente' if type == 'CFDI'
      answer = call(host, 'SolicitaDescargaService', "SolicitaDescarga#{side}", attributes)
      values = result(answer, "SolicitaDescarga#{side}Result").attributes
      Presented.new(*%w[IdSolicitud CodEstatus Mensaje].map { |name| values[name] })
    end

    def status(kind, id)
      answer = call(KINDS.fetch(kind).first, 'VerificaSolicitudDescargaService', 'VerificaSolicitudDescarga',
                    { 'RfcSolicitante' => @efirma.rfc, 'IdSolicitud' => id })
      node = result(answer, 'VerificaSolicitudDescargaResult')
      values = node.attributes
      Status.new(STATES[values['EstadoSolicitud'].to_i], values['CodigoEstadoSolicitud'] || values['CodEstatus'],
                 values['NumeroCFDIs'].to_i, packages(node), values['Mensaje'])
    end

    # The bytes of a zip. The package can be large, so only a pattern reads the answer.
    def download(kind, package)
      message = SatMessages.request(@efirma, 'PeticionDescargaMasivaTercerosEntrada', 'peticionDescarga',
                                    { 'RfcSolicitante' => @efirma.rfc, 'IdPaquete' => package })
      host = "#{KINDS.fetch(kind).first}descargamasiva"
      answer = post(host, 'DescargaMasivaService', 'DescargaMasivaTercerosService/Descargar', message)
      zip = answer[%r{<(?:\w+:)?Paquete[^>]*>([^<]+)</}, 1] or
        raise Error, "El SAT no entregó el paquete #{package}: #{answer[/Mensaje="([^"]*)"/, 1] || 'sin explicación'}"
      zip.unpack1('m')
    end

    # Signs in: Error when the SAT does not take the e.firma.
    def sign_in(kind = 'recibidos')
      token(KINDS.fetch(kind).first)
      nil
    end

    def self.post(url, headers, body)
      uri = URI(url)
      options = { use_ssl: true, open_timeout: 20, read_timeout: 300 }
      response = Net::HTTP.start(uri.host, uri.port, **options) { |http| http.post(uri.path, body, headers) }
      return response.body if response.is_a?(Net::HTTPSuccess)

      raise Error, "El SAT respondió #{response.code}: #{fault(response)}"
    rescue *NETWORK => e
      raise Error, "No hubo respuesta del SAT (#{e.class}: #{e.message})"
    end

    def self.fault(response) = response.body.to_s[/<faultstring[^>]*>([^<]*)</, 1] || response.message

    private

    def call(host, service, operation, attributes)
      post("#{host}descargamasivasolicitud", service, "#{service}/#{operation}",
           SatMessages.request(@efirma, operation, 'solicitud', attributes))
    end

    def post(host, service, action, message)
      headers = HEADERS.merge('SOAPAction' => "#{ACTIONS}#{action}",
                              'Authorization' => %(WRAP access_token="#{token(host[/\A(cfdi|reten)/])}"))
      @post.call("https://#{host}.clouda.sat.gob.mx/#{service}.svc", headers, message)
    end

    # One token for each of the two services, asked again before its five minutes end.
    def token(service)
      saved, at = @tokens[service]
      return saved if saved && @clock.call - at < TOKEN_SECONDS

      answer = @post.call("https://#{service}descargamasivasolicitud.clouda.sat.gob.mx/Autenticacion/Autenticacion.svc",
                          HEADERS.merge('SOAPAction' => SIGN_IN), SatMessages.authentication(@efirma, @clock.call))
      @tokens[service] = [result(answer, 'AutenticaResult').text, @clock.call]
      @tokens[service].first
    end

    def packages(node) = node.elements.select { |child| child.name == 'IdsPaquetes' }.map(&:text)

    def result(xml, name)
      REXML::XPath.first(REXML::Document.new(xml), "//*[local-name()='#{name}']") or
        raise Error, "El SAT respondió algo que no se entiende: #{xml.to_s[0, 200]}"
    rescue REXML::ParseException
      raise Error, "El SAT respondió algo que no es XML: #{xml.to_s[0, 200]}"
    end
  end
end
