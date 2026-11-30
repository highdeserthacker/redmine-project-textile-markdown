# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Prepended to the Textile and CommonMark toolbar helpers: the toolbar's
    # help link carries the format in use, so the help shows the right syntax.
    module WikiToolbarPatch
      def wikitoolbar_for(field_id, preview_url = preview_text_path)
        html = super
        path = help_wiki_syntax_path
        with_format = "#{path}?text_formatting=#{Setting.text_formatting}"
        html.to_str.sub("'#{escape_javascript path}'", "'#{escape_javascript with_format}'").html_safe
      end
    end
  end
end
