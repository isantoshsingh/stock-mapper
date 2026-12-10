# frozen_string_literal: true

module Mappings
  module ColumnOptions
    module_function

    # Disambiguate duplicate header labels in the mapping select.
    def label(headers, index)
      list = Array(headers)
      header = list[index].to_s
      display = header.presence || "(blank)"
      return display if list.count(header) <= 1

      "#{display} (column #{index + 1})"
    end

    def first_index_for(headers, name)
      return nil if name.blank?

      Array(headers).index(name.to_s)
    end
  end
end
