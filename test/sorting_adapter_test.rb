# frozen_string_literal: true

require 'logger'
require 'minitest/autorun'
require 'active_support'
require 'active_support/core_ext'
require 'active_record'
require 'ajax-tabulator-rails'

class SortingAdapterTest < Minitest::Test
  class Table < AjaxTabulatorRails::ActiveRecord
    include AjaxTabulatorRails::MappedSortable
  end

  def test_mysql_and_trilogy_emulate_nulls_last_in_both_directions
    %w[Mysql2 Trilogy].product(%w[asc desc]) do |adapter, direction|
      assert_equal ['(score) IS NULL', "score #{direction}"], order_sql(adapter, direction)
    end
  end

  def test_postgresql_and_sqlite_use_nulls_last_in_both_directions
    %w[PostgreSQL SQLite].product(%w[asc desc]) do |adapter, direction|
      assert_equal ["score #{direction} NULLS LAST"], order_sql(adapter, direction)
    end
  end

  def test_composite_primary_keys_are_all_used_as_tiebreakers
    model = Struct.new(:primary_key, :arel_table).new(%w[tenant_id id], Arel::Table.new(:people))
    records = Struct.new(:klass).new(model)

    orders = Table.new({}).send(:sort_tiebreakers, records)
    assert_equal %w[tenant_id id], (orders.map { |order| order.expr.name })
    assert orders.all?(&:ascending?)
  end

  def test_sql_alias_resolution_preserves_nested_and_quoted_expressions
    examples = {
      "people.*, CONCAT(name, ', ', nickname) AS label" => "CONCAT(name, ', ', nickname)",
      'people.*, (SELECT MAX(name) AS nested FROM teams) AS label' => '(SELECT MAX(name) AS nested FROM teams)',
      "COALESCE(name, 'a''b,c') AS label" => "COALESCE(name, 'a''b,c')",
      'COALESCE(name, $$a,b(c)$$) AS label' => 'COALESCE(name, $$a,b(c)$$)',
      'COALESCE(name, $body$a,b(c)$body$) AS label' => 'COALESCE(name, $body$a,b(c)$body$)',
      'name AS "label" /* a, (comment) */' => 'name',
      "name AS label -- a, (comment)\n" => 'name',
      '`name` AS `label`' => '`name`'
    }
    examples.each do |sql, expected|
      assert_equal expected, Table.new({}).send(:sql_sort_expression, sql, 'label'), sql
    end
    assert_nil Table.new({}).send(:sql_sort_expression, '(SELECT name AS label FROM teams) AS other', 'label')
    records = Struct.new(:select_values).new(['(SELECT name AS label FROM teams) AS other'])
    assert_nil Table.new({}).send(:selected_sort_expression, records, 'label')
  end

  private

  def order_sql(adapter, direction)
    connection = Struct.new(:adapter_name).new(adapter)
    model = Struct.new(:connection).new(connection)
    records = Struct.new(:klass).new(model)
    Table.new({}).send(:nulls_last_order, records, 'score', direction).map(&:to_s)
  end
end
