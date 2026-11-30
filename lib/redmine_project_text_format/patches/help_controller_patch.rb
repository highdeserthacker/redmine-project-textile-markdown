# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # The wiki syntax help has no project. The toolbar passes the format
    # (WikiToolbarPatch); it's kept in the session for the "more" links of
    # the help page, which don't carry it.
    module HelpControllerPatch
      def show_wiki_syntax
        format = params[:text_formatting].to_s
        if Redmine::WikiFormatting.format_names.include?(format)
          session[:rptf_help_format] = format
        else
          format = session[:rptf_help_format].to_s
        end
        if Redmine::WikiFormatting.format_names.include?(format)
          RedmineProjectTextFormat.with_format(format) { super }
        else
          super
        end
      end
    end
  end
end
