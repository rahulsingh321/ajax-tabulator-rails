# frozen_string_literal: true

require 'minitest/autorun'
require 'active_support'
require 'active_support/core_ext'
require 'active_record'
require 'ajax-tabulator-rails'

# Needs AJAX_TABULATOR_TEST_DATABASE_URL (PostgreSQL). Only temporary tables are created, in a rolled-back transaction.
class SortingDatabaseTest < Minitest::Test
  DATABASE_URL = ENV.fetch('AJAX_TABULATOR_TEST_DATABASE_URL', nil)

  class GemTeam < ActiveRecord::Base
    self.table_name = 'gem_teams'
  end

  class GemTag < ActiveRecord::Base
    self.table_name = 'gem_tags'
  end

  class GemPerson < ActiveRecord::Base
    self.table_name = 'gem_people'
    belongs_to :team, class_name: 'SortingDatabaseTest::GemTeam'
    has_many :tags, class_name: 'SortingDatabaseTest::GemTag', foreign_key: :person_id
  end

  TAGS_SQL = <<~SQL.squish
    (SELECT STRING_AGG(gem_tags.label, ', ' ORDER BY gem_tags.label) FROM gem_tags
     WHERE gem_tags.person_id = gem_people.id)
  SQL

  class PeopleTable < AjaxTabulatorRails::ActiveRecord
    def view_columns
      [
        { title: 'Name', field: 'name' },
        { title: 'Nickname', field: 'nickname' },
        { title: 'Team', field: 'team_name' },
        { title: 'Tags', field: 'tags' },
        { title: 'Actions', field: 'actions', headerSort: false }
      ]
    end

    def data = []
    def get_raw_records = GemPerson.joins(:team)
    def field_mappings = { 'team_name' => 'gem_teams.name' }
  end

  class OrderedPeopleTable < PeopleTable
    def get_raw_records = super.order('gem_people.id desc')
  end

  class DefaultSortPeopleTable < OrderedPeopleTable
    def default_sort = 'LOWER(gem_people.name) asc, gem_people.id asc'
    def default_sort_column = { field: 'name', dir: 'asc' }
  end

  class SelectedNicknamePeopleTable < PeopleTable
    def get_raw_records = GemPerson.joins(:team).select('gem_people.id, gem_people.name, UPPER(gem_teams.name) AS nickname')
  end

  class MappedPeopleTable < PeopleTable
    include AjaxTabulatorRails::MappedSortable

    def get_raw_records = GemPerson.joins(:team).left_joins(:tags).distinct

    private

    def sort_expressions = { 'tags' => TAGS_SQL }
  end

  class OrderedMappedPeopleTable < MappedPeopleTable
    def get_raw_records = super.order('gem_people.id desc')
  end

  def setup
    skip 'Set AJAX_TABULATOR_TEST_DATABASE_URL to a PostgreSQL database to run' unless DATABASE_URL

    ActiveRecord::Base.establish_connection(DATABASE_URL) unless ActiveRecord::Base.connected?
    connection.begin_transaction(joinable: false)
    connection.execute(<<~SQL.squish)
      CREATE TEMP TABLE gem_teams (id serial PRIMARY KEY, name text);
      CREATE TEMP TABLE gem_people (id serial PRIMARY KEY, name text, nickname text, team_id integer);
      CREATE TEMP TABLE gem_tags (id serial PRIMARY KEY, person_id integer, label text);
    SQL
    [GemTeam, GemPerson, GemTag].each(&:reset_column_information)

    blue = GemTeam.create!(name: 'Blue')
    red = GemTeam.create!(name: 'Red')
    person('bob', 'Al', blue, %w[a])
    person('dave', 'Dee', red, %w[c])
    person('alice', 'Al', red, %w[z b])
    person('carol', nil, blue, [])
  end

  def teardown
    connection.rollback_transaction if DATABASE_URL && connection.transaction_open?
  end

  def test_a_clicked_column_replaces_the_query_order
    assert_equal %w[alice bob carol dave], names(OrderedPeopleTable, %w[name asc])
    assert_equal %w[alice bob carol dave], names(OrderedMappedPeopleTable, %w[name asc])
  end

  def test_without_a_click_the_default_sort_replaces_the_query_order
    assert_equal %w[alice bob carol dave], names(DefaultSortPeopleTable)
  end

  def test_without_a_click_or_default_sort_the_query_keeps_its_own_order
    assert_equal %w[carol alice dave bob], names(OrderedPeopleTable)
  end

  def test_a_column_shared_with_a_joined_table_sorts_by_the_table_model
    assert_equal %w[dave carol bob alice], names(PeopleTable, %w[name desc])
  end

  def test_a_value_the_query_selects_under_a_column_name_sorts_by_that_value
    assert_equal %w[bob carol alice dave], names(SelectedNicknamePeopleTable, %w[nickname asc], %w[name asc])
  end

  def test_several_columns_sort_in_the_order_they_were_clicked
    expected = %w[carol bob dave alice]
    assert_equal expected, names(PeopleTable, %w[team_name asc], %w[name desc])
    assert_equal expected, names(MappedPeopleTable, %w[team_name asc], %w[name desc])
  end

  def test_a_multi_value_column_sorts_by_its_joined_text_on_a_distinct_query
    assert_equal %w[bob alice dave carol], names(MappedPeopleTable, %w[tags asc])
    assert_equal %w[dave alice bob carol], names(MappedPeopleTable, %w[tags desc])
  end

  def test_a_multi_value_column_pages_without_repeating_rows
    pages = [1, 2].map { |page| names(MappedPeopleTable, %w[tags asc], size: 2, page: page) }

    assert_equal [%w[bob alice], %w[dave carol]], pages
  end

  def test_empty_values_sort_last_and_ties_break_by_primary_key_both_ways
    assert_equal %w[bob alice dave carol], names(MappedPeopleTable, %w[nickname asc])
    assert_equal %w[dave bob alice carol], names(MappedPeopleTable, %w[nickname desc])
  end

  def test_unsortable_or_unknown_columns_are_ignored
    assert_equal %w[carol alice dave bob], names(OrderedPeopleTable, %w[actions asc])
    assert_equal %w[carol alice dave bob], names(OrderedPeopleTable, ['name; DROP TABLE gem_people', 'asc'])
    assert_equal 4, names(MappedPeopleTable, %w[missing asc]).size
  end

  private

  def connection = ActiveRecord::Base.connection

  def person(name, nickname, team, tags)
    GemPerson.create!(name: name, nickname: nickname, team: team).tap do |created|
      tags.each { |label| GemTag.create!(person_id: created.id, label: label) }
    end
  end

  def names(table_class, *sorts, size: 50, page: 1)
    params = { page: page, size: size }
    params[:sort] = sorts.each_with_index.to_h { |(field, dir), i| [i.to_s, { 'field' => field, 'dir' => dir }] }
    params.delete(:sort) if sorts.empty?
    table_class.new(params).records.map(&:name)
  end
end
