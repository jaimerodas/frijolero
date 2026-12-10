# frozen_string_literal: true

require_relative 'setup'
require_relative 'requests'
require_relative 'download'
require_relative 'upload'

module CfdiCli
  # bin/cfdi: brings a person's tax documents from the SAT to Frijolero.
  class Cli
    USAGE = <<~TEXT
      bin/cfdi                         baja del SAT lo que le falta a Frijolero, y lo sube
      bin/cfdi configurar              pregunta otra vez dónde está cada cosa
      bin/cfdi subir <zip o carpeta>…  sube XML que ya tienes
    TEXT
    FAILURES = [Efirma::Invalid, OnePassword::Error, Frijolero::Error, Sat::Error, Packages::Error].freeze
    SOON = 60 # days before the e.firma ends
    LONG = 60 # seconds of a run after which its end is worth a notification
    NOTICE = 'display notification "El SAT terminó: subiendo tus facturas" with title "Frijolero"'
    PARTIAL = 'El SAT no dio todo lo que se le pidió: corre esto otra vez más tarde'
    STOPPED = "\n\n  Lo dejo aquí. Lo que el SAT prepara sigue en espera: la próxima corrida continúa."

    # `clients` makes the two clients (see Setup), and `timing` is the clock of Download:
    # the tests give their own.
    def initialize(screen: Ui.new, one_password: OnePassword.new, timing: {}, **clients)
      @ui = screen
      @one_password = one_password
      @timing = timing
      @clients = { frijolero: Frijolero.method(:new), sat: Sat.method(:new) }.merge(clients)
    end

    # Runs a command and gives the exit status: 0 when everything went.
    def call(arguments)
      action = action_for(*arguments) or return ended(2, USAGE)
      @ui.title('facturas del SAT')
      action.call
      0
    rescue *FAILURES => e
      ended(1, @ui.line(:no, 'No se pudo', e.message))
    rescue Interrupt
      ended(130, STOPPED)
    end

    private

    def action_for(command = nil, *rest)
      case command
      when nil then method(:sync)
      when 'configurar' then method(:configure)
      when 'subir' then -> { send_all(frijolero, rest) } unless rest.empty?
      end
    end

    def ended(status, text)
      @ui.say(text)
      status
    end

    def settings = @settings ||= Settings.load || configure
    def vault = Vault.new(settings, screen: @ui, one_password: @one_password)
    def frijolero = @clients[:frijolero].call(settings.url, vault.token)

    def configure
      @settings = Setup.new(screen: @ui, one_password: @one_password, **@clients).run(Settings.load || Settings.new)
    end

    def sync
      efirma = opened
      frijolero = self.frijolero
      latest = ledger(frijolero, efirma)
      requests = Requests.new(settings.folder)
      rows = download(efirma, requests, latest)
      send_pending(frijolero, requests)
      raise Sat::Error, PARTIAL if rows.any? { |row| row.mark == :no }
    end

    # The SAT can take long, and the person is elsewhere by then: macOS tells them.
    def download(efirma, requests, latest)
      @ui.say
      started = Time.now
      rows = Download.new(sat: @clients[:sat].call(efirma), requests: requests, screen: @ui, **@timing).run(latest)
      if Time.now - started > LONG && RUBY_PLATFORM.include?('darwin')
        system('osascript', '-e', NOTICE,
               err: File::NULL)
      end
      rows
    end

    def opened
      efirma = vault.efirma
      days = ((efirma.expires - Time.now) / 86_400).floor
      @ui.report(:ok, 'e.firma', "#{efirma.name} · #{efirma.rfc}")
      @ui.report(:warn, 'e.firma', "vence en #{days} días: renuévala en el SAT antes") if days < SOON
      efirma
    end

    # The days of the ledger's latest documents. The token and the e.firma must be of one person.
    def ledger(frijolero, efirma)
      latest = frijolero.latest
      unless latest['rfc'] == efirma.rfc
        raise Frijolero::Error, "El token es del ledger de #{latest['rfc'] || 'nadie: falta su RFC'}, " \
                                "y la e.firma es de #{efirma.rfc}"
      end
      @ui.report(:ok, 'Frijolero', URI(settings.url).host)
      latest
    end

    # The zips that Frijolero does not have: the ones of this run, and the ones that an
    # earlier run could not send.
    def send_pending(frijolero, requests)
      pending = requests.pending
      return @ui.say("\n  Nada nuevo que subir.\n\n") if pending.empty?

      send_all(frijolero, pending.map { |_, package| requests.zip(package) })
      pending.each { |request, package| request['uploaded'] << package }
      requests.save
    end

    def send_all(frijolero, sources)
      @ui.say
      upload = Upload.new(frijolero: frijolero, screen: @ui)
      upload.send_all(sources)
    ensure
      upload&.summary
      @ui.say("\n  #{@ui.paint("#{settings.url}/facturas", :cyan)}\n\n")
    end
  end
end
