# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Renders stored text in the format of the project that owns it, wherever
    # it's shown (cross-project lists, My page, mail, PDF, {{include}}).
    # Core prefers @project (the page being viewed); for the format we want
    # the owner. Link resolution is left to core.
    module ApplicationHelperPatch
      def textilizable(*args)
        options = args.last.is_a?(Hash) ? args.last : {}
        count = args.last.is_a?(Hash) ? args.size - 1 : args.size
        obj = count == 2 ? args.first : options[:object]

        format = RedmineProjectTextFormat.format_for_object(obj) ||
                 RedmineProjectTextFormat.format_for(options[:project])
        RedmineProjectTextFormat.with_format(format) { super }
      end
    end
  end
end
