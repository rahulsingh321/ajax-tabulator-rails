# AjaxTabulatorRails

**AjaxTabulatorRails** is a lightweight wrapper around Tabulator's Ajax methods, designed to integrate seamlessly with server-side processing in Ruby on Rails applications. It provides an efficient way to handle large datasets by enabling dynamic, server-synced tables with features like sorting, filtering, and pagination.

## Features

- **Seamless Integration**: Syncs Tabulator's front-end functionality with Rails server-side logic.
- **Dynamic Tables**: Supports sorting, filtering, pagination, and inline editing.
- **Efficient Data Handling**: Optimized for large datasets with server-side processing.
- **Customizable**: Easily customize table appearance and behavior through Tabulator's API.

## Installation

Add this line to your application's `Gemfile`:

```ruby
gem 'ajax-tabulator-rails'
```

Then, execute:

```ruby
bundle install
```

Or install it yourself as:

```ruby
gem install ajax-tabulator-rails
```

## Usage
**Setup Tabulator in your Rails views:** Include the necessary Tabulator assets and initialize the table in your JavaScript.

**Server-side Processing:** Use the gem’s helper methods to sync the table with your Rails controllers.

Example of how to initialize Tabulator with Ajax:

```javascript
var table = new Tabulator("#example-table", {
    ajaxURL: "/your_data_endpoint",
    pagination: "remote",
    paginationSize: 10,
    sortMode: "remote",
    filterMode: "remote",
    columns: [
        { title: "ID", field: "id" },
        { title: "Name", field: "name" },
        // other columns
    ]
});
```
In your Rails controller:

```ruby
class DataController < ApplicationController
  def index
    data = YourModel.all
    render json: {
      data: data, # Send the data
      last_page: (data.size / params[:paginationSize].to_i).ceil
    }
  end
end
```

## Sorting

### The order a table opens in

Without an order, rows come back however the database likes and can shuffle between loads and pages. Give each
table an opening order, and name the column it belongs to:

```ruby
def default_sort
  'LOWER(plans.name) asc, plans.id asc' # SQL the table writes itself
end

def default_sort_column
  { field: 'name', dir: 'asc' }
end
```

The first load uses `default_sort`. The JSON response sends `initial_sort: [{ column: 'name', dir: 'asc' }]`. Mark
that column as sorted in the browser so its arrow shows the order and the first click reverses it. Tabulator's
`setSort()` fetches the data again in remote mode, so set the sort list directly once the columns exist:

```javascript
table.modules.sort.setSort(response.initial_sort) // e.g. in ajaxResponse, right after setColumns()
```

Later requests then send that column as their sort, and a request sorted by exactly the opening column and
direction gets `default_sort` again, so every page keeps the same order. Clicking any other column, or the same
column the other way, sorts by the click.

### Which order wins

1. A clicked column (any sort the request names) replaces every other order, including one in `get_raw_records`.
2. Otherwise `default_sort`, when the table has one, replaces the order in `get_raw_records`.
3. A table with no `default_sort` keeps its query's own order.

Several clicked columns (shift- or ctrl-click) sort in the order they were clicked. Only columns the table marks
sortable (`headerSort` not `false`) are accepted. Field names from the request never reach SQL unchecked, and a
request with no usable column falls back to rule 2 or 3. A clicked field uses the table's `field_mappings` entry,
or else the model's own column of that name, qualified with its table so it stays unambiguous across joins.

### Columns that are not a plain database column

Columns holding a value from another table, or several values per row (a user's departments, a note's tags), sort
through `AjaxTabulatorRails::MappedSortable` (PostgreSQL, MySQL and SQLite):

```ruby
include AjaxTabulatorRails::MappedSortable

private

def sort_expressions
  {
    'departments' => <<~SQL.squish
      (SELECT STRING_AGG(departments.name, ', ' ORDER BY departments.name)
       FROM departments INNER JOIN department_users ON department_users.department_id = departments.id
       WHERE department_users.user_id = users.id)
    SQL
  }
end
```

Each expression must give one value per row, ideally the text the column shows. Joining a has-many association
instead repeats rows and breaks paging, so aggregate in a correlated subquery (`STRING_AGG` on PostgreSQL,
`GROUP_CONCAT` on MySQL and SQLite). A clicked column uses its `sort_expressions` entry, then its `field_mappings`
entry, then the model's own column. On top of the plain sort it:

- puts empty values last in both directions (emulated on MySQL, which has no `NULLS LAST`);
- breaks ties by primary key so rows don't swap places between pages. Override the private `sort_tiebreakers`
  to change that, or return `[]` when your query's `SELECT` leaves the key out;
- selects each expression under a numbered alias when the query uses `DISTINCT`, which PostgreSQL requires.

## Development

```sh
ruby -Ilib -Itest -e 'Dir["test/**/*_test.rb"].each { |f| require "./#{f}" }'
```

The sorting tests that need a database run when `AJAX_TABULATOR_TEST_DATABASE_URL` points at a PostgreSQL
database. They only create temporary tables inside a transaction that is rolled back.

## Contributing
Bug reports and pull requests are welcome on GitHub at https://github.com/rahulsingh321/ajax-tabulator-rails.

## License
The gem is available as open-source under the terms of the MIT License.
