# frozen_string_literal: true

require 'test_helper'

class StatementRowsTest < Minitest::Test
  include TestHelpers

  CONFIG = { 'beancount_account' => 'Liabilities:Amex' }.freeze

  def test_a_row_carries_its_transactions_header_line
    with_temp_dir do |dir|
      path = File.join(dir, 'sample.beancount')
      File.write(path, <<~BEANCOUNT)
        2025-08-01 * "OXXO"
          Liabilities:Amex  -100.00 MXN
          Expenses:Food

        2025-08-02 * "UBER"
          Liabilities:Amex  -50.00 MXN
          Expenses:FIXME
      BEANCOUNT

      rows = Frijolero::StatementRows.read(path, CONFIG)

      assert_equal([1, 5], rows.map { |row| row[:line] })
    end
  end

  # Ver shows what each account of a split takes. The parts add up to the row's amount.
  def test_a_split_row_has_the_share_of_each_account_in_the_sign_of_the_row
    with_temp_dir do |dir|
      path = File.join(dir, 'sample.beancount')
      File.write(path, <<~BEANCOUNT)
        2025-08-01 * "FARMACIA"
          Liabilities:Amex  -850.00 MXN
          Expenses:Salud  520.00 MXN
          Assets:Por-cobrar:Ana  330.00 MXN

        2025-08-02 * "FARMACIA"
          Liabilities:Amex  -850.00 MXN
          Expenses:FIXME
          Assets:Por-cobrar:Ana  330.00 MXN

        2025-08-03 * "VIAJE"
          Liabilities:Amex  -850.00 MXN
          Expenses:Viajes  40.00 USD @ 17.00 MXN
          Expenses:FIXME

        2025-08-04 * "OXXO"
          Liabilities:Amex  -100.00 MXN
          Expenses:Food
      BEANCOUNT

      rows = Frijolero::StatementRows.read(path, CONFIG)

      split = [BigDecimal('-520'), BigDecimal('-330')]
      assert_equal([split, split, [nil, nil], nil], rows.map { |row| row[:shares] })
      refute rows.last.key?(:shares)
    end
  end
end
