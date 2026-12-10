# frozen_string_literal: true

require 'tmpdir'

module CfdiCli
  # The XML files of what the person gives to send: the zips of the SAT, or folders.
  module Packages
    class Error < StandardError; end

    module_function

    # Yields the paths of every .xml of `sources`. A zip is unpacked into a temporary folder
    # that is gone when the block ends.
    def open(sources)
      Dir.mktmpdir do |tmp|
        yield sources.each_with_index.flat_map { |source, index| files(source, File.join(tmp, index.to_s)) }.sort
      end
    end

    def files(source, tmp)
      return Dir.glob(File.join(source, '**/*.xml'), File::FNM_CASEFOLD) if File.directory?(source)
      unless File.file?(source) && source.downcase.end_with?('.zip')
        raise Error,
              "#{source} no es un zip ni una carpeta"
      end

      system('unzip', '-q', '-o', source, '-d', tmp) or raise Error, "unzip no pudo abrir #{source}"
      Dir.glob(File.join(tmp, '**/*.xml'), File::FNM_CASEFOLD)
    end
  end
end
