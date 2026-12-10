# frozen_string_literal: true

module AjaxTabulatorRails
  # Opt-in sorting for computed and multi-value columns. See "Sorting" in the README.
  module MappedSortable
    def sort_records(records)
      orders = []
      selections = []

      requested_sorts.each do |field, direction|
        next unless sortable_field?(field) && DefaultSortable::SORT_DIRECTIONS.include?(direction)

        expression, selected = resolve_sort_field(records, field, sort_expressions)
        next unless expression

        selections << Arel.sql("#{expression} AS table_sort_#{selections.length}") unless selected
        orders.concat(nulls_last_order(records, expression, direction))
      end

      return apply_default_sort(records) if orders.empty?

      records = select_sort_expressions(records, selections) if distinct_query?(records)
      records.reorder(*orders, *sort_tiebreakers(records))
    end

    private

    def sort_expressions
      {}
    end

    def nulls_last_order(records, expression, direction)
      if records.klass.connection.adapter_name.match?(/mysql|trilogy/i)
        [Arel.sql("(#{expression}) IS NULL"), Arel.sql("#{expression} #{direction}")]
      else
        [Arel.sql("#{expression} #{direction} NULLS LAST")]
      end
    end

    def distinct_query?(records)
      records.distinct_value || records.select_values.any? { |value| value.to_s.match?(/\bDISTINCT\b/i) }
    end

    def select_sort_expressions(records, selections)
      return records if selections.empty?

      records = records.select(records.klass.arel_table[Arel.star]) if records.select_values.empty?
      records.select(*selections)
    end
  end
end
