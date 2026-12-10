# frozen_string_literal: true

module Frijolero
  # The page of one tax document, /facturas/<uuid>, and its XML. Reopens App, after
  # app/facturas.rb: /facturas/lista is a route of that file, and it must match first.
  class App
    # One document in full, read from its XML in the bucket (CfdiDetail). When the bucket or
    # the file fails, the page says so and keeps what the row has.
    get '/facturas/:uuid' do
      row = document
      locals = { row: row, links: cfdi_links.fetch(row['uuid'], []), around: neighbors(row) }
      erb :factura, locals: locals.merge(detail: CfdiDetail.read(self.class.s3.get(Config.cfdi_key(row['uuid']))))
    rescue S3::Error, CfdiDocument::Invalid
      status 502
      erb :factura, locals: locals.merge(detail: nil)
    end

    # The XML as the SAT gave it: a signed URL of the bucket, or the app's own /pdfs route.
    get '/facturas/:uuid/xml' do
      redirect self.class.s3.presigned_url(Config.cfdi_key(document['uuid'])), 302
    end

    helpers do
      # The row of the document of the URL, which must be one of the current ledger. Nothing
      # reads the bucket before this.
      def document
        uuid = params[:uuid].to_s.downcase
        (uuid.match?(CfdiDocument::UUID) && Cfdis.find(Ledger.current.id, uuid)) || halt(404, 'No hay esa factura')
      end

      # { earlier:, later: }: the documents before and after `row` in the list that the person
      # came from, which is the list of its year with the filters of the URL. The list has the
      # latest first. Nothing for a document that the list does not have.
      def neighbors(row)
        rows = list_rows(row['year'])
        index = rows.index { |other| other['uuid'] == row['uuid'] } or return {}
        { earlier: rows[index + 1], later: (rows[index - 1] if index.positive?) }
      end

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
    end
  end
end
