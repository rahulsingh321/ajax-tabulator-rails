# frozen_string_literal: true

require 'logger'
require 'minitest/autorun'
require 'active_support'
require 'active_support/core_ext'
require 'active_record'
require 'ajax-tabulator-rails'

class DefaultSortableTest < Minitest::Test
  class FakeRecords
    attr_reader :orders

    def initialize(orders = [])
      @orders = orders
    end

    def order(sql)
      FakeRecords.new(orders + [sql.to_s])
    end

    def reorder(sql)
      FakeRecords.new([sql.to_s])
    end

    def klass
      Struct.new(:column_names, :primary_key).new([], nil)
    end

    def select_values = []
    def offset(_) = self
    def limit(_) = self
    def count(*) = 0
  end

  class PlanTable < AjaxTabulatorRails::ActiveRecord
    def view_columns
      [
        { title: 'Name', field: 'name' },
        { title: 'Kind', field: 'kind' },
        { title: 'Actions', field: 'actions', headerSort: false }
      ]
    end

    def get_raw_records = FakeRecords.new
    def data = []
    def default_sort = 'LOWER(plans.name) asc, plans.id asc'
    def default_sort_column = { field: 'name', dir: 'asc' }
  end

  class UnsortedTable < PlanTable
    def default_sort = nil
    def default_sort_column = nil
  end

  def table(klass = PlanTable, **params)
    klass.new({ page: 1, size: 10 }.merge(params))
  end

  def sort(field, dir = nil)
    { '0' => { 'field' => field, 'dir' => dir }.compact }
  end

  def test_first_load_uses_the_default_order
    assert_equal ['LOWER(plans.name) asc, plans.id asc'], table.records.orders
  end

  def test_sorting_by_the_default_column_and_direction_keeps_the_default_order
    assert_equal ['LOWER(plans.name) asc, plans.id asc'], table(sort: sort('name', 'asc')).records.orders
    assert_equal ['LOWER(plans.name) asc, plans.id asc'], table(sort: sort('name')).records.orders
  end

  def test_sorting_the_default_column_the_other_way_uses_the_clicked_sort
    assert_equal ['name desc'], table(sort: sort('name', 'desc')).records.orders
  end

  def test_another_column_uses_the_clicked_sort
    assert_equal ['kind asc'], table(sort: sort('kind', 'asc')).records.orders
  end

  def test_columns_that_are_not_sortable_fall_back_to_the_default_order
    [sort('actions'), sort('missing'), sort('name; DROP TABLE plans'), sort('kind', 'desc; SELECT 1')].each do |bad|
      assert_equal ['LOWER(plans.name) asc, plans.id asc'], table(sort: bad).records.orders, bad.inspect
    end
  end

  def test_initial_sort_names_the_default_column
    assert_equal [{ column: 'name', dir: 'asc' }], table.initial_sort
    assert_equal [{ column: 'name', dir: 'asc' }], table.as_json[:initial_sort]
  end

  def test_initial_sort_is_empty_without_a_default_column_or_when_it_is_not_shown
    assert_empty table(UnsortedTable).initial_sort
    assert_empty PlanTable.new({ page: 1, size: 10 }, columns: %w[kind]).initial_sort
  end

  def test_a_table_without_a_default_order_keeps_the_database_order
    assert_empty table(UnsortedTable).records.orders
  end

  def test_a_table_can_omit_both_default_hooks
    subject = AjaxTabulatorRails::ActiveRecord.new({})

    assert_nil subject.default_sort
    assert_nil subject.default_sort_column
    assert_empty subject.initial_sort
  end

  def test_string_keyed_default_metadata_and_array_requests_are_supported
    klass = Class.new(PlanTable) do
      def default_sort_column = { 'field' => 'name', 'dir' => 'asc' }
    end

    assert_equal [{ column: 'name', dir: 'asc' }], table(klass).initial_sort
    assert_equal ['LOWER(plans.name) asc, plans.id asc'], table(klass, sort: [{ field: :name, dir: :asc }]).records.orders
    assert_equal ['kind desc'], table(klass, sort: [{ field: :kind, dir: :desc }]).records.orders
  end

  def test_missing_or_blank_sort_directions_default_to_ascending
    [nil, ''].each do |direction|
      assert_equal ['kind asc'], table(sort: sort('kind', direction)).records.orders
    end
  end

  def test_blank_sort_collections_normalize_to_no_requested_sorts
    [nil, {}, []].each do |sorts|
      assert_empty table(sort: sorts).send(:requested_sorts)
    end
  end

  def test_invalid_or_unsortable_default_metadata_does_not_mark_a_column
    [{ field: '' }, { field: 'name', dir: 'invalid' }, { field: 'actions' }, { field: 'missing' }].each do |column|
      klass = Class.new(PlanTable) { define_method(:default_sort_column) { column } }

      assert_empty table(klass).initial_sort, column.inspect
    end
  end

  def test_metadata_without_a_direction_defaults_to_ascending
    klass = Class.new(PlanTable) do
      def default_sort_column = { field: 'name' }
    end

    assert_equal [{ column: 'name', dir: 'asc' }], table(klass).initial_sort
  end

  def test_explicit_secondary_sorts_are_not_replaced_by_the_default_order
    sorts = [{ field: 'name', dir: 'asc' }, { field: 'kind', dir: 'desc' }]

    assert_equal ['name asc, kind desc'], table(sort: sorts).records.orders
  end

  def test_invalid_sorts_preserve_query_order_when_there_is_no_default
    klass = Class.new(UnsortedTable) do
      def get_raw_records = FakeRecords.new(['existing order'])
    end

    assert_equal ['existing order'], table(klass, sort: sort('actions')).records.orders
  end
end
