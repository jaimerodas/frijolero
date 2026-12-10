# frozen_string_literal: true

require 'test_helper'

# What the page of one document shows. The fixtures in test/fixtures/cfdi are invented.
class CfdiDetailTest < Minitest::Test
  include TestHelpers

  def xml(name) = File.binread(fixture_path("cfdi/#{name}.xml"))
  def read(name) = Frijolero::CfdiDetail.read(xml(name))
  def section(detail, title) = detail.sections.find { |section| section[:title] == title }

  def test_an_invoice_gives_its_parties_its_concepts_and_its_sums
    detail = read('ingreso')

    assert_equal 'A 17', detail.folio
    assert_equal [{ title: 'Emisor', name: 'TIENDA DE EJEMPLO & HIJOS',
                    facts: { 'RFC' => 'TIE010101AB2', 'Régimen fiscal' => 'General de Ley Personas Morales' } },
                  { title: 'Receptor', name: 'JUAN PEREZ PEREZ',
                    facts: { 'RFC' => 'PEPJ800101AB1', 'Uso' => 'Gastos en general',
                             'Régimen fiscal' => 'Sueldos y Salarios e Ingresos Asimilados a Salarios',
                             'Código postal' => '01000' } }], detail.parties
    assert_equal({ 'Fecha' => '2025-03-10 09:58:12', 'Lugar de expedición' => '01000',
                   'Forma de pago' => 'Tarjeta de crédito', 'Método de pago' => 'Pago en una sola exhibición',
                   'Moneda' => 'MXN', 'Folio fiscal' => 'AAAAAAAA-0000-4000-8000-000000000001',
                   'Timbrado' => '2025-03-10 10:00:00' }, detail.facts)
    assert_equal [{ kind: :concepts, title: 'Conceptos', facts: {},
                    heads: ['Descripción', 'Cantidad', 'Unidad', 'Precio unitario', 'Descuento', 'Importe'],
                    rows: [[['Jabón de manos, 500 ml', '53131600 · 1_B000000001_1'], '2', 'H87', 250_000_000,
                            100_000_000, 500_000_000],
                           [['Papel, 12 rollos', '14111700'], '1', 'H87', 500_000_000, nil, 500_000_000]] }],
                 detail.sections
    assert_equal({ 'Subtotal' => 1_000_000_000, 'Descuento' => 100_000_000, 'IVA 16%' => 144_000_000,
                   'Total' => 1_044_000_000 }, detail.totals)
  end

  # A code that a catalog lacks shows as it is, and so does a tax with no rate.
  def test_a_code_outside_the_catalogs_shows_as_it_is
    changed = xml('ingreso').sub('FormaPago="04"', 'FormaPago="77"').sub('TasaOCuota="0.160000"', '')
                            .sub('TipoFactor="Tasa"', 'TipoFactor="Exento"')
    detail = Frijolero::CfdiDetail.read(changed)

    assert_equal '77', detail.facts['Forma de pago']
    assert_includes detail.totals.keys, 'IVA exento'
  end

  def test_a_payroll_receipt_gives_each_block_with_its_lines
    detail = read('nomina')

    assert_equal(['Conceptos', 'Nómina', 'Percepciones', 'Deducciones', 'Otros pagos', 'Nómina', 'Percepciones',
                  'Deducciones'], detail.sections.map { |section| section[:title] })
    assert_equal(%i[concepts payroll payroll_lines payroll_lines payroll_lines payroll payroll_lines payroll_lines],
                 detail.sections.map { |section| section[:kind] }, 'what each section is, for the page')
    assert_equal({ 'Fecha de pago' => '2025-12-30', 'Días pagados' => '15', 'Periodo' => '2025-12-16 a 2025-12-31' },
                 section(detail, 'Nómina')[:facts])
    assert_equal [[%w[Sueldo P1], 9_000_000_000, 0], [%w[Aguinaldo P2], 700_000_000, 300_000_000]],
                 section(detail, 'Percepciones')[:rows]
  end

  # Its one concept says nothing, and it has no amounts of its own.
  def test_a_payment_receipt_gives_each_payment_with_the_invoices_that_it_pays
    detail = read('pago')

    assert_equal(['Pago del 2025-05-02'], detail.sections.map { |section| section[:title] })
    payment = detail.sections.first
    assert_equal({ 'Forma de pago' => 'Transferencia electrónica de fondos', 'Moneda' => 'MXN', 'Tipo de cambio' => '1',
                   'Monto' => 499_000_000 }, payment[:facts])
    assert_equal ['Documento', 'Parcialidad', 'Saldo anterior', 'Pagado', 'Saldo insoluto'], payment[:heads]
    assert_equal [[{ uuid: 'AAAAAAAA-0000-4000-8000-000000000001' }, 'A 17'], '1', 1_044_000_000, 499_000_000,
                  545_000_000], payment[:rows].first
    assert_empty detail.totals
  end

  def test_a_retencion_gives_its_period_its_taxes_and_its_complement
    detail = read('intereses')

    assert_equal 'Meses 01 a 12 de 2025', detail.facts['Periodo']
    assert_equal [['ISR', 1_000_000_000, '04', 70_500_000]], section(detail, 'Impuestos retenidos')[:rows]
    assert_equal({ 'Del sistema financiero' => 'SI', 'Retiro en el periodo' => 'NO',
                   'De operaciones financieras derivadas' => 'NO', 'Interés nominal' => 1_000_000_000,
                   'Interés real' => 600_000_000, 'Pérdida' => 0 }, section(detail, 'Intereses')[:facts])
    assert_equal 70_500_000, detail.totals['Retenido']
  end

  # A retención 1.0, with its own names, and no code for the tax: that amount is ISR.
  def test_the_first_version_of_a_retencion_reads_the_same
    detail = read('renta')

    assert_equal 'ISR', section(detail, 'Impuestos retenidos')[:rows].first.first
    assert_equal 123_240_000, detail.totals['Monto de la operación']
  end

  # A block that the page does not know shows with the names of the XML.
  def test_an_unknown_complement_is_the_list_of_its_attributes
    block = '<x:Aerolineas xmlns:x="http://example.com/a" Version="1.0" TUA="250.50"><x:Cargo Codigo="YR"/>' \
            '</x:Aerolineas>'
    detail = Frijolero::CfdiDetail.read(xml('ingreso').sub('<cfdi:Complemento>', "<cfdi:Complemento>#{block}"))

    assert_equal({ 'TUA' => 250_500_000, 'Codigo' => 'YR' }, section(detail, 'Aerolineas')[:facts])
  end

  def test_each_section_says_what_it_is
    kinds = ->(name) { read(name).sections.map { |section| section[:kind] } }

    assert_equal [:concepts], kinds.call('ingreso')
    assert_equal [:payment], kinds.call('pago')
    assert_equal %i[withheld other], kinds.call('intereses')
  end

  def test_it_makes_the_checks_of_the_intake
    doctype = xml('ingreso').sub('<cfdi:Comprobante', '<!DOCTYPE x [<!ENTITY a "b">]><cfdi:Comprobante')

    assert_raises(Frijolero::CfdiDocument::Invalid) { Frijolero::CfdiDetail.read(doctype) }
    assert_raises(Frijolero::CfdiDocument::Invalid) { Frijolero::CfdiDetail.read('<html/>') }
    assert_raises(Frijolero::CfdiDocument::Invalid) { Frijolero::CfdiDetail.read(xml('ingreso').sub('"1044.00"', '"x"')) }
  end
end
