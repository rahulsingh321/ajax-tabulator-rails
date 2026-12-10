# frozen_string_literal: true

require 'logger'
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

  class ReverseTiebreakerPeopleTable < OrderedPeopleTable
    private

    def sort_tiebreakers(records) = [records.klass.arel_table[:id].desc]
  end

  class MappedReverseTiebreakerPeopleTable < ReverseTiebreakerPeopleTable
    include AjaxTabulatorRails::MappedSortable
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

  def test_qualified_column_does_not_override_a_selected_value
    table = SelectedNicknamePeopleTable.new({})

    assert_nil table.qualified_column(table.get_raw_records, 'nickname')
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

  def test_plain_sorts_page_every_tied_record_exactly_once_in_both_directions
    30.times { |index| person("extra#{index}", 'same', GemTeam.first, []) }
    GemPerson.update_all(nickname: 'same')
    expected = GemPerson.order(:id).pluck(:name)

    %w[asc desc].each do |direction|
      pages = (1..7).flat_map { |page| names(OrderedPeopleTable, ['nickname', direction], size: 5, page: page) }

      assert_equal expected, pages, direction
    end
  end

  def test_tiebreakers_can_be_overridden_in_both_sorters
    [ReverseTiebreakerPeopleTable, MappedReverseTiebreakerPeopleTable].each do |table_class|
      assert_equal %w[alice bob dave carol], names(table_class, %w[nickname asc])
    end
  end

  def test_an_explicit_primary_key_sort_keeps_its_direction
    [PeopleTable, MappedPeopleTable].each do |parent|
      table_class = Class.new(parent) do
        def view_columns = super + [{ field: 'id' }]
      end

      assert_equal %w[carol alice dave bob], names(table_class, %w[id desc])
    end
  end

  def test_selected_aliases_sort_the_displayed_value_across_projection_types_and_sorters
    [false, true].repeated_permutation(3) do |mapped, arel, distinct|
      %w[nickname display_name].each do |field|
        table_class = selected_alias_table(mapped: mapped, arel: arel, distinct: distinct, field: field)
        context = "mapped=#{mapped}, arel=#{arel}, distinct=#{distinct}, field=#{field}"

        assert_equal %w[bob carol alice dave], names(table_class, [field, 'asc'], %w[name asc]), context
        assert_equal %w[alice dave bob carol], names(table_class, [field, 'desc'], %w[name asc]), context
        pages = (1..4).flat_map { |page| names(table_class, [field, 'asc'], size: 1, page: page) }
        assert_equal %w[bob carol dave alice], pages, context
      end
    end
  end

  def test_explicit_field_mappings_take_precedence_over_selected_aliases
    [false, true].each do |mapped|
      table_class = Class.new(selected_alias_table(mapped: mapped)) do
        def field_mappings = super.merge('nickname' => 'gem_people.nickname')
      end

      assert_equal %w[bob alice dave carol], names(table_class, %w[nickname asc])
    end
  end

  def test_explicit_sort_expressions_take_precedence_over_mappings_and_selected_aliases
    table_class = Class.new(selected_alias_table(mapped: true, distinct: true)) do
      def field_mappings = super.merge('nickname' => 'gem_people.nickname')

      private

      def sort_expressions = { 'nickname' => 'gem_people.name' }
    end

    assert_equal %w[alice bob carol dave], names(table_class, %w[nickname asc])
  end

  def test_grouped_projections_can_override_the_primary_key_tiebreaker
    [false, true].each do |mapped|
      table_class = Class.new(PeopleTable) do
        include AjaxTabulatorRails::MappedSortable if mapped

        def get_raw_records = GemPerson.select('team_id, COUNT(*) AS people_count').group(:team_id)
        def view_columns = [{ field: 'people_count' }]

        private

        def sort_tiebreakers(records) = [records.klass.arel_table[:team_id].asc]
      end

      table = table_class.new({ sort: [{ field: 'people_count', dir: 'desc' }], page: 1, size: 10 })
      assert_equal GemTeam.order(:id).pluck(:id), table.records.map(&:team_id)
    end
  end

  def test_distinct_projections_without_a_primary_key_can_disable_tiebreaking
    [false, true].each do |mapped|
      table_class = Class.new(PeopleTable) do
        include AjaxTabulatorRails::MappedSortable if mapped

        def get_raw_records = GemPerson.select('nickname AS label').distinct
        def view_columns = [{ field: 'label' }]

        private

        def sort_tiebreakers(_records) = []
      end

      table = table_class.new({ sort: { '0' => { field: 'label', dir: 'asc' } }, page: 1, size: 10 })
      assert_equal ['Al', 'Dee', nil], table.records.map(&:label)
    end
  end

  def test_eager_loaded_mapped_sorts_keep_their_association_order_across_pages
    [false, true].each do |distinct|
      table_class = Class.new(MappedPeopleTable) do
        define_method(:get_raw_records) do
          records = GemPerson.includes(:team, :tags).references(:gem_teams, :gem_tags)
          distinct ? records.distinct : records
        end
      end

      pages = (1..4).flat_map { |page| names(table_class, %w[tags asc], size: 1, page: page) }
      assert_equal %w[bob alice dave carol], pages
    end
  end

  def test_mapped_sorting_handles_distinct_written_in_the_projection
    table_class = Class.new(MappedPeopleTable) do
      def get_raw_records = GemPerson.joins(:team).left_joins(:tags).select('DISTINCT gem_people.*')
    end

    assert_equal %w[bob alice dave carol], names(table_class, %w[tags asc])
  end

  def test_an_unmapped_computed_field_falls_back_to_the_default_order
    table_class = Class.new(DefaultSortPeopleTable) do
      include AjaxTabulatorRails::MappedSortable

      def view_columns = super + [{ field: 'unavailable' }]
    end

    assert_equal %w[alice bob carol dave], names(table_class, %w[unavailable desc])
  end

  def test_quoted_sql_and_arel_aliases_can_be_sorted
    [false, true].repeated_permutation(2) do |mapped, arel|
      table_class = Class.new(PeopleTable) do
        include AjaxTabulatorRails::MappedSortable if mapped

        define_method(:get_raw_records) do
          expression = Arel::Nodes::NamedFunction.new('UPPER', [GemTeam.arel_table[:name]])
          projection = arel ? Arel::Nodes::As.new(expression, Arel.sql('"Display Name"')) : 'UPPER(gem_teams.name) AS "Display Name"'
          GemPerson.joins(:team).select('gem_people.*', projection).distinct
        end

        def view_columns = super + [{ field: 'Display Name' }]
      end

      assert_equal %w[bob carol dave alice], names(table_class, ['Display Name', 'asc'])
    end
  end

  def test_arel_aliases_can_override_star_selected_model_columns_without_ambiguity
    [false, true].repeated_permutation(3) do |mapped, distinct, arel|
      table_class = Class.new(PeopleTable) do
        include AjaxTabulatorRails::MappedSortable if mapped

        define_method(:get_raw_records) do
          projection = if arel
                         [GemPerson.arel_table[Arel.star], Arel::Nodes::NamedFunction.new('UPPER', [GemTeam.arel_table[:name]]).as('nickname')]
                       else
                         ['gem_people.*, UPPER(gem_teams.name) AS nickname']
                       end
          records = GemPerson.joins(:team).select(*projection)
          distinct ? records.distinct : records
        end
      end

      table = table_class.new({ sort: [{ field: 'nickname', dir: 'asc' }], size: 10, page: 1 })
      assert_equal %w[bob carol dave alice], table.records.map(&:name)
      assert_equal %w[BLUE BLUE RED RED], table.records.map(&:nickname)
    end
  end

  def test_unaliased_arel_functions_do_not_override_model_column_sorting
    table_class = Class.new(PeopleTable) do
      def get_raw_records
        projection = Arel::Nodes::NamedFunction.new('UPPER', [GemTeam.arel_table[:name]])
        GemPerson.joins(:team).select('gem_people.*', projection)
      end
    end

    assert_equal %w[bob alice dave carol], names(table_class, %w[nickname asc])
  end

  private

  def connection = ActiveRecord::Base.connection

  def person(name, nickname, team, tags)
    GemPerson.create!(name: name, nickname: nickname, team: team).tap do |created|
      tags.each { |label| GemTag.create!(person_id: created.id, label: label) }
    end
  end

  def selected_alias_table(mapped: false, arel: false, distinct: false, field: 'nickname')
    Class.new(PeopleTable) do
      include AjaxTabulatorRails::MappedSortable if mapped

      define_method(:get_raw_records) do
        projection = if arel
                       Arel::Nodes::NamedFunction.new('UPPER', [GemTeam.arel_table[:name]]).as(field)
                     else
                       "UPPER(gem_teams.name) AS #{field}"
                     end
        columns = %w[id name team_id].map { |name| GemPerson.arel_table[name] }
        records = GemPerson.joins(:team).select(*columns, projection)
        records = records.left_joins(:tags) if distinct
        distinct ? records.distinct : records
      end

      define_method(:view_columns) { super() + [{ field: field }] }
    end
  end

  def names(table_class, *sorts, size: 50, page: 1)
    params = { page: page, size: size }
    params[:sort] = sorts.each_with_index.to_h { |(field, dir), i| [i.to_s, { 'field' => field, 'dir' => dir }] }
    params.delete(:sort) if sorts.empty?
    table_class.new(params).records.map(&:name)
  end
end
