# frozen_string_literal: true

require 'json'
require 'open3'

module CfdiCli
  # The 1Password command line (`op`), which asks the person to unlock it: bin/cfdi never
  # sees how. `read` gives the bytes of a field or of a file of an item, and nothing here
  # writes them anywhere.
  class OnePassword
    class Error < StandardError; end

    Choice = Data.define(:label, :reference, :file)

    REFERENCE = %r{\Aop://}

    # `run` is ->(*arguments) { [output, ok?] }: the tests give their own.
    def initialize(run: OnePassword.method(:run))
      @run = run
    end

    def self.reference?(value) = value.to_s.match?(REFERENCE)

    def self.run(*)
      output, error, status = Open3.capture3('op', *, binmode: true)
      [status.success? ? output : error, status.success?]
    rescue Errno::ENOENT
      ['No está la línea de comandos de 1Password (op): https://developer.1password.com/docs/cli', false]
    end

    def read(reference) = op('read', '--no-newline', reference)

    # The items whose title has `part`: [{ 'id', 'title', 'vault' => { 'id', 'name' } }].
    def search(part)
      JSON.parse(text(op('item', 'list', '--format', 'json')))
          .select { |item| item['title'].to_s.downcase.include?(part.to_s.downcase) }
          .sort_by { |item| item['title'].to_s.downcase }
    end

    # What an item has to read: each field with a value and each file.
    def choices(item)
      vault = item.dig('vault', 'id')
      detail = JSON.parse(text(op('item', 'get', item['id'], '--vault', vault, '--format', 'json')))
      root = "op://#{vault}/#{item['id']}"
      fields(root, detail['fields'].to_a) +
        detail['files'].to_a.map { |file| Choice.new(file['name'], "#{root}/#{file['id']}", true) }
    end

    private

    def fields(root, fields)
      fields.select { |field| field['value'] }.map do |field|
        Choice.new(field['label'] || field['id'], field['reference'] || "#{root}/#{field['id']}", false)
      end
    end

    # `op` gives bytes, which is what a certificate and a key are. Its lists and its errors are text.
    def text(bytes) = bytes.to_s.dup.force_encoding(Encoding::UTF_8).scrub

    def op(*)
      output, ok = @run.call(*)
      raise Error, text(output).strip.sub(%r{\A\[ERROR\] [\d/ :]+}, '') unless ok

      output
    end
  end
end
