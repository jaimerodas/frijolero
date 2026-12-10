# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../cfdi/efirma'
require_relative '../../cfdi/sat'

# The calls to the SAT, against answers with the shape of the real ones. No test uses the network.
class SatTest < Minitest::Test
  include CfdiCli

  FIXTURES = File.expand_path('../fixtures/sat', __dir__)
  EFIRMA = Efirma.new(File.binread("#{FIXTURES}/efirma.cer"), File.binread("#{FIXTURES}/efirma.key"),
                      'secreto-de-prueba')
  SOAP = 'xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"'
  DES = 'xmlns="http://DescargaMasivaTerceros.sat.gob.mx"'
  TOKEN = "<s:Envelope #{SOAP}><s:Body><AutenticaResponse xmlns=\"http://DescargaMasivaTerceros.gob.mx\"><AutenticaResult>eyJ.token</AutenticaResult></AutenticaResponse></s:Body></s:Envelope>".freeze

  def body(inner) = %(<s:Envelope #{SOAP}><s:Body>#{inner}</s:Body></s:Envelope>)

  # A SAT that answers each service with what `answers` has for it, and keeps the calls.
  def sat(answers = {})
    @calls = []
    @now = Time.utc(2026, 12, 10, 18, 0, 0)
    post = lambda do |url, headers, message|
      @calls << [url, headers, message]
      url.include?('Autenticacion') ? TOKEN : answers.fetch(url[%r{/(\w+)\.svc}, 1])
    end
    Sat.new(EFIRMA, post: post, clock: -> { @now })
  end

  def test_present_signs_in_and_asks_for_the_valid_xml_of_the_days
    answer = body(%(<SolicitaDescargaRecibidosResponse #{DES}><SolicitaDescargaRecibidosResult ) +
                  'IdSolicitud="aaaaaaaa-1111-4222-8333-444444444444" RfcSolicitante="PEPJ800101AB1" ' \
                  'CodEstatus="5000" Mensaje="Solicitud Aceptada"/></SolicitaDescargaRecibidosResponse>')

    presented = sat('SolicitaDescargaService' => answer).present('recibidos', '2026-12-01', '2026-12-09')

    assert_equal Sat::Presented.new('aaaaaaaa-1111-4222-8333-444444444444', '5000', 'Solicitud Aceptada'), presented
    sign_in, request = @calls
    assert_equal 'https://cfdidescargamasivasolicitud.clouda.sat.gob.mx/Autenticacion/Autenticacion.svc', sign_in[0]
    assert_equal 'http://DescargaMasivaTerceros.gob.mx/IAutenticacion/Autentica', sign_in[1]['SOAPAction']
    refute sign_in[1].key?('Authorization')
    assert_equal 'https://cfdidescargamasivasolicitud.clouda.sat.gob.mx/SolicitaDescargaService.svc', request[0]
    assert_equal 'WRAP access_token="eyJ.token"', request[1]['Authorization']
    assert_equal 'http://DescargaMasivaTerceros.sat.gob.mx/ISolicitaDescargaService/SolicitaDescargaRecibidos',
                 request[1]['SOAPAction']
    assert_equal File.read("#{FIXTURES}/recibidos.xml"), request[2], 'the message of the reference'
  end

  def test_the_issued_ones_the_list_and_the_retenciones_have_their_own_request
    answer = lambda { |side|
      body("<SolicitaDescarga#{side}Response #{DES}><SolicitaDescarga#{side}Result CodEstatus=\"5002\" " \
           "Mensaje=\"Se agotó\"/></SolicitaDescarga#{side}Response>")
    }
    issued = sat('SolicitaDescargaService' => answer.call('Emitidos'))

    assert_equal Sat::Presented.new(nil, '5002', 'Se agotó'), issued.present('emitidos', '2026-12-01', '2026-12-09')
    assert_equal File.read("#{FIXTURES}/emitidos.xml"), @calls.last[2]

    list = sat('SolicitaDescargaService' => answer.call('Recibidos'))
    list.present('recibidos', '2026-12-01', '2026-12-09', 'Metadata')

    assert_equal File.read("#{FIXTURES}/metadata.xml"), @calls.last[2]

    list.present('retenciones', '2026-12-01', '2026-12-09')

    assert_equal 'https://retendescargamasivasolicitud.clouda.sat.gob.mx/SolicitaDescargaService.svc', @calls.last[0]
    assert_equal 4, @calls.size, 'the retenciones have their own sign-in'
    assert_includes @calls[2][0], 'retendescargamasivasolicitud.clouda.sat.gob.mx/Autenticacion'
  end

  def test_status_says_how_the_request_goes_and_which_packages_it_has
    verify = lambda do |attributes, packages = ''|
      body("<VerificaSolicitudDescargaResponse #{DES}><VerificaSolicitudDescargaResult #{attributes}>" \
           "#{packages}</VerificaSolicitudDescargaResult></VerificaSolicitudDescargaResponse>")
    end
    done = verify.call('CodEstatus="5000" EstadoSolicitud="3" CodigoEstadoSolicitud="5000" NumeroCFDIs="14" ' \
                       'Mensaje="Solicitud Aceptada"',
                       '<IdsPaquetes>AAAA_01</IdsPaquetes><IdsPaquetes>AAAA_02</IdsPaquetes>')

    status = sat('VerificaSolicitudDescargaService' => done).status('recibidos', 'aaaaaaaa-1111-4222-8333-444444444444')

    assert_equal Sat::Status.new(:done, '5000', 14, %w[AAAA_01 AAAA_02], 'Solicitud Aceptada'), status
    assert_equal File.read("#{FIXTURES}/verifica.xml"), @calls.last[2]
    assert_includes @calls.last[1]['SOAPAction'], 'IVerificaSolicitudDescargaService/VerificaSolicitudDescarga'

    empty = verify.call('CodEstatus="5000" EstadoSolicitud="5" CodigoEstadoSolicitud="5004" NumeroCFDIs="0" ' \
                        'Mensaje="No se encontró la información"')

    assert_equal Sat::Status.new(:rejected, '5004', 0, [], 'No se encontró la información'),
                 sat('VerificaSolicitudDescargaService' => empty).status('recibidos', 'x')
  end

  def test_download_gives_the_bytes_of_the_zip_or_says_why_not
    package = lambda do |attributes, zip|
      "<s:Envelope #{SOAP}><s:Header><h:respuesta #{attributes} xmlns:h=\"#{DES[/http[^"]+/]}\"/></s:Header>" \
        "<s:Body><RespuestaDescargaMasivaTercerosSalida #{DES}><Paquete>#{zip}</Paquete>" \
        '</RespuestaDescargaMasivaTercerosSalida></s:Body></s:Envelope>'
    end
    zip = "PK\u0003\u0004 un zip".b

    answer = package.call('CodEstatus="5000" Mensaje="Solicitud Aceptada"', [zip].pack('m0'))
    got = sat('DescargaMasivaService' => answer)
          .download('retenciones', 'AAAAAAAA-1111-4222-8333-444444444444_01')

    assert_equal zip, got
    assert_equal 'https://retendescargamasiva.clouda.sat.gob.mx/DescargaMasivaService.svc', @calls.last[0]
    assert_includes @calls.last[1]['SOAPAction'], 'IDescargaMasivaTercerosService/Descargar'
    assert_equal File.read("#{FIXTURES}/descarga.xml"), @calls.last[2]

    spent = sat('DescargaMasivaService' => package.call('CodEstatus="5008" Mensaje="Máximo de descargas permitidas"',
                                                        ''))
    error = assert_raises(Sat::Error) { spent.download('recibidos', 'AAAA_01') }

    assert_equal 'El SAT no entregó el paquete AAAA_01: Máximo de descargas permitidas', error.message
  end

  def test_a_token_serves_four_minutes
    answer = body("<SolicitaDescargaRecibidosResponse #{DES}><SolicitaDescargaRecibidosResult " \
                  'CodEstatus="5000"/></SolicitaDescargaRecibidosResponse>')
    sat = sat('SolicitaDescargaService' => answer)

    2.times { sat.present('recibidos', '2026-12-01', '2026-12-09') }

    assert_equal 3, @calls.size

    @now += 241
    sat.present('recibidos', '2026-12-01', '2026-12-09')

    assert_equal 5, @calls.size, 'it signs in again'
  end

  def test_an_answer_that_is_not_what_the_sat_sends_is_an_error
    assert_includes assert_raises(Sat::Error) {
      sat('SolicitaDescargaService' => 'Service Unavailable').present('recibidos', 'a', 'b')
    }.message,
                    'no es XML'
    assert_includes assert_raises(Sat::Error) {
      sat('SolicitaDescargaService' => body('<Otro/>')).present('recibidos', 'a', 'b')
    }.message,
                    'no se entiende'
  end
end
