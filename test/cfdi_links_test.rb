# frozen_string_literal: true

require 'test_helper'

# The link of a transaction to its tax documents is a line of the ledger, and the way back is a scan.
class CfdiLinksTest < Minitest::Test
  include TestHelpers

  ONE = 'aaaaaaaa-0000-4000-8000-000000000001'
  TWO = 'aaaaaaaa-0000-4000-8000-000000000002'
  THREE = 'aaaaaaaa-0000-4000-8000-000000000003'

  def setup
    @dir = enter_test_ledger
    File.write(File.join(@dir, 'main.beancount'), <<~BEAN)
      2026-01-01 open Assets:Bank
      include "accounts/AMEX/AMEX 2610.beancount"

      2026-10-21 * "Patrón" "Finiquito"
        cfdi: "#{TWO} #{THREE.upcase}"
        Assets:Bank  100.00 MXN
        Income:Salary
    BEAN
    FileUtils.mkdir_p(File.join(@dir, 'accounts', 'AMEX'))
    File.write(File.join(@dir, 'accounts', 'AMEX', 'AMEX 2610.beancount'), <<~BEAN)
      2026-10-04 * "Sin factura"
        Liabilities:Amex  -1.00 MXN
        Expenses:FIXME

      2026-10-05 ! "Amazon" "Jabón"
        source_desc: "AMAZON MX"
        cfdi: "#{ONE}"
        Liabilities:Amex  -205.50 MXN
        Expenses:Home
    BEAN
  end

  def teardown = leave_test_ledger

  def test_each_document_leads_to_the_transaction_that_names_it
    links = Frijolero::CfdiLinks.all

    assert_equal({ file: 'accounts/AMEX/AMEX 2610.beancount', line: 5, date: '2026-10-05' }, links[ONE])
    assert_equal({ file: 'main.beancount', line: 4, date: '2026-10-21' }, links[TWO])
    assert_equal links[TWO], links[THREE], 'one transaction can name several documents, in any case'
    assert_equal 3, links.size
  end

  def test_a_ledger_without_a_main_file_has_no_links
    File.delete(File.join(@dir, 'main.beancount'))

    assert_empty Frijolero::CfdiLinks.all
  end
end
