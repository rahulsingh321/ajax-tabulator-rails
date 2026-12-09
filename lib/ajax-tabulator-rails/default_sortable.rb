# frozen_string_literal: true

module AjaxTabulatorRails
  # Opening order of a table and the column header that shows it. See "Sorting" in the README.
  module DefaultSortable
    SORT_DIRECTIONS = %w[asc desc].freeze

    def default_sort
      nil
    end

    def default_sort_column
      nil
    end

    def initial_sort
      column = normalized_default_sort_column
      return [] unless column && visible_columns.any? { |view_column| sortable_column?(view_column, column[:field]) }

      [{ column: column[:field], dir: column[:dir] }]
    end

    def apply_default_sort(records)
      return records if default_sort.blank?

      records.reorder(Arel.sql(default_sort))
    end

    private

    def order_records(records)
      return apply_default_sort(records) if !table.sortable? || default_sort_requested?

      sort_records(records)
    end

    def default_sort_requested?
      column = normalized_default_sort_column
      return false unless column && default_sort.present?

      sorts = requested_sorts
      sorts.one? && sorts.first == [column[:field], column[:dir]]
    end

    def requested_sorts
      sorts = params[:sort]
      return [] if sorts.blank?

      sorts = sorts.values unless sorts.is_a?(Array)
      sorts.map do |sort|
        [(sort['field'] || sort[:field]).to_s, (sort['dir'] || sort[:dir]).presence&.to_s || 'asc']
      end
    end

    def sortable_field?(field)
      view_columns.any? { |column| sortable_column?(column, field) }
    end

    def sortable_column?(column, field)
      column[:field].to_s == field.to_s && column[:headerSort] != false
    end

    def normalized_default_sort_column
      column = default_sort_column
      return nil if column.blank?

      field = (column[:field] || column['field']).to_s
      dir = (column[:dir] || column['dir'] || 'asc').to_s
      return nil if field.blank? || SORT_DIRECTIONS.exclude?(dir)

      { field: field, dir: dir }
    end
  end
end
