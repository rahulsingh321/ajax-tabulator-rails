module AjaxTabulatorRails
  module ORM
    module ActiveRecord
      TYPE_CAST_DEFAULT = 'VARCHAR'.freeze

      def filter_records(records)
        filter_conditions = build_filter_conditions(records)
        global_search_condition = build_global_search_condition(records)

        if filter_conditions && global_search_condition
          records.where("#{filter_conditions} AND (#{global_search_condition})")
        elsif filter_conditions
          records.where(filter_conditions)
        elsif global_search_condition
          records.where(global_search_condition)
        else
          records
        end
      end

      def sort_records(records)
        sort_conditions = requested_sorts.filter_map do |field, direction|
          next unless sortable_field?(field) && DefaultSortable::SORT_DIRECTIONS.include?(direction)

          expression, = resolve_sort_field(records, field)
          "#{expression || field} #{direction}"
        end
        return apply_default_sort(records) if sort_conditions.empty?

        records.reorder(Arel.sql(sort_conditions.join(', ')), *sort_tiebreakers(records))
      end

      def qualified_column(records, field)
        return unless records.klass.column_names.include?(field)
        return if selected_as?(records, field)

        connection = records.klass.connection
        "#{connection.quote_table_name(records.klass.table_name)}.#{connection.quote_column_name(field)}"
      end

      # A value the query selects "AS <field>" is what the column shows, so it wins over the model's own column.
      def selected_as?(records, field)
        !selected_sort_expression(records, field).nil?
      end

      def selected_sort_expression(records, field)
        records.select_values.reverse_each do |value|
          alias_name = if value.is_a?(Arel::Nodes::As)
                         value.right
                       elsif value.is_a?(Arel::Nodes::Function) && value.respond_to?(:alias)
                         value.alias
                       end
          if alias_name
            next unless alias_name.to_s.delete_prefix('"').delete_suffix('"') == field

            # SELECT model.* can expose the same name twice. Reuse the Arel expression to avoid an ambiguous alias.
            expression = value.is_a?(Arel::Nodes::As) ? value.left : value.dup.tap { |node| node.alias = nil }
            return records.klass.connection.visitor.compile(expression)
          elsif value.is_a?(String)
            expression = sql_sort_expression(value, field)
            return expression if expression
          end
        end
        nil
      end

      def sql_sort_expression(sql, field)
        # Split outer projections without treating commas in calls, quoted text or comments as separators.
        projections = [String.new]
        depth = 0
        tokens = /'(?:''|\\.|[^'\\])*'|"(?:[^"]|"")*"|`(?:[^`]|``)*`|\$(?<tag>[a-zA-Z_]\w*|)\$.*?\$\k<tag>\$|--[^\n]*|\/\*.*?\*\/|[(),]|[^'"`$(),\/-]+|./m
        sql.scan(tokens) do
          token = Regexp.last_match[0]
          if token.start_with?('--', '/*')
            projections.last << ' '
            next
          end
          depth += 1 if token == '('
          depth -= 1 if token == ')'
          if token == ',' && depth.zero?
            projections << String.new
          else
            projections.last << token
          end
        end
        quoted = Regexp.escape(field.gsub('"', '""'))
        backticked = Regexp.escape(field.gsub('`', '``'))
        alias_pattern = /\A(.+)\s+AS\s+(?:"#{quoted}"|`#{backticked}`|#{Regexp.escape(field)})\s*\z/im
        projections.reverse_each do |projection|
          match = projection.match(alias_pattern)
          return match[1].strip if match
        end
        nil
      end

      # The boolean identifies an existing projection: DISTINCT queries must not select an alias again.
      def resolve_sort_field(records, field, expressions = {})
        expression = expressions[field] || field_mappings[field]
        return [expression, false] if expression
        selected = selected_sort_expression(records, field)
        return [selected, true] if selected

        [qualified_column(records, field), false]
      end

      def sort_tiebreakers(records)
        Array(records.klass.primary_key).map { |key| records.klass.arel_table[key].asc }
      end

      private :resolve_sort_field, :selected_sort_expression, :sql_sort_expression, :sort_tiebreakers

      def paginate_records(records)
        records.offset(table.offset).limit(table.per_page)
      end

      def build_filter_conditions(_records)
        filter_params = params.dig(:filter)
        return nil unless filter_params.present?

        conditions = []
        filter_params.each do |_, filter|
          field = filter['field']
          value = filter['value']
          type = filter['type']

          backend_field = field_mappings[field] || field
          conditions << build_condition_for_field(backend_field, type, value)
        end

        conditions.compact.join(' AND ')
      end

      def build_condition_for_field(backend_field, type, value)
        return nil unless value.present?

        sanitized_value = sanitize_sql(value)

        case type
        when "function"
          custom_condition = custom_query(backend_field, value)
          custom_condition if custom_condition.present?
        when "=", "!=", "<", ">", "<=", ">="
          build_comparison_condition(backend_field, type, sanitized_value)
        when 'in'
          values = value.split(',').map { |v| "'#{sanitize_sql(v)}'" }.join(', ')
          "#{backend_field} IN (#{values})" if value.present?
        when 'starts'
          "#{backend_field} ILIKE '#{sanitized_value}%'" if value.present?
        when 'ends'
          "#{backend_field} ILIKE '%#{sanitized_value}'" if value.present?
        when 'like'
          "#{backend_field} ILIKE '%#{sanitized_value}%'" if value.present?
        when 'regex'
          "#{backend_field} ~ '#{sanitized_value}'" if value.present?
        else
          raise ArgumentError, "Unknown filter type: #{type}"
        end
      end

      def build_comparison_condition(field, operator, value)
        "#{field} #{operator} '#{value}'"
      end

      def build_global_search_condition(records)
        search_value = params.dig(:search)
        return nil unless search_value.present?

        escaped_search_value = escape_like_query(search_value)

        conditions = searchable_columns.map do |column|
          field = field_mappings[column[:field]] || column[:field]

          if field.include?('.')
            # For associated table columns
            "CAST(#{field} AS #{TYPE_CAST_DEFAULT}) ILIKE '%#{escaped_search_value}%'"
          else
            # For direct columns
            "CAST(#{records.arel_table[field].name} AS #{TYPE_CAST_DEFAULT}) ILIKE '%#{escaped_search_value}%'"
          end

        end
        conditions.join(' OR ')
      end

      def sanitize_sql(value)
        ::ActiveRecord::Base.sanitize_sql(value)
      end

      def searchable_columns
        view_columns.reject { |column| column[:headerFilter] == false }
      end

      def escape_like_query(value)
        sanitized_value = ::ActiveRecord::Base.connection.quote_string(value)
        ::ActiveRecord::Base.sanitize_sql_like(sanitized_value)
      end
    end
  end
end
