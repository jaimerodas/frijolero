# frozen_string_literal: true

require_relative 'efirma'
require_relative 'one_password'

module CfdiCli
  # Opens the secrets that the settings point to. One in 1Password comes from `op`, which
  # asks the person to unlock it once for the run. The certificate and the key can also be
  # files. Without a place for the password of the e.firma, the person types it, and it is
  # not kept.
  class Vault
    def initialize(settings, screen:, one_password: OnePassword.new)
      @settings = settings
      @ui = screen
      @one_password = one_password
    end

    def efirma = Efirma.new(bytes(@settings.cer), bytes(@settings.key), password)

    def token
      OnePassword.reference?(@settings.token) ? @one_password.read(@settings.token).strip : @settings.token.to_s
    end

    private

    def password
      return @one_password.read(@settings.password) if OnePassword.reference?(@settings.password)

      @ui.secret('Contraseña de tu e.firma (no se guarda)')
    end

    def bytes(source)
      return @one_password.read(source) if OnePassword.reference?(source)

      File.binread(File.expand_path(source.to_s))
    rescue SystemCallError
      raise Efirma::Invalid, "No se pudo leer #{source}"
    end
  end
end
