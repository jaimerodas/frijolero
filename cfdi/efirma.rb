# frozen_string_literal: true

require 'openssl'

module CfdiCli
  # The e.firma of a person: the certificate (.cer) and the private key (.key) of the SAT,
  # opened with its password. It lives in the memory of bin/cfdi and nowhere else: nothing
  # here writes it, and the only thing that leaves is a signature.
  class Efirma
    class Invalid < StandardError; end

    def initialize(cer, key, password)
      @certificate = certificate_of(cer)
      @key = key_of(key, password)
      raise Invalid, 'La llave (.key) no es la de ese certificado (.cer)' unless @certificate.check_private_key(@key)
    end

    # The RFC is the first part of the subject's unique identifier: "RFC / CURP".
    def rfc = subject('x500UniqueIdentifier').to_s.split('/').first.to_s.strip
    def name = subject('CN')
    def expires = @certificate.not_after

    # The three things that a signature says about its certificate.
    def issuer = @certificate.issuer.to_a.reverse.map { |name, value,| "#{name}=#{utf8(value)}" }.join(',')
    def serial = @certificate.serial.to_s
    def certificate = [@certificate.to_der].pack('m0')

    # The RSA-SHA1 signature that the SAT's service asks for, in base 64.
    def sign(text) = [@key.sign('SHA1', text)].pack('m0')

    private

    def subject(field) = @certificate.subject.to_a.assoc(field)&.then { |_, value,| utf8(value) }
    def utf8(value) = value.dup.force_encoding(Encoding::UTF_8)

    def certificate_of(cer)
      OpenSSL::X509::Certificate.new(cer)
    rescue OpenSSL::X509::CertificateError
      raise Invalid, 'El .cer no es un certificado'
    end

    # A password that is not nil keeps OpenSSL from asking for one in the terminal.
    def key_of(key, password)
      OpenSSL::PKey.read(key, password.to_s)
    rescue OpenSSL::PKey::PKeyError
      raise Invalid, 'La contraseña no abre la llave (.key)'
    end
  end
end
