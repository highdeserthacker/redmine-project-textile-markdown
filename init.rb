# frozen_string_literal: true

# Redmine Plugin - Project Setting for Text Format
#
# Per-project text formatting (Textile or CommonMark), with a one-way
# conversion of a project's text from Textile to CommonMark.
# See README.md. Loaded by Redmine's plugin loader inside config.to_prepare.

Redmine::Plugin.register :redmine_project_text_format do
  name 'Redmine Plugin - Project Setting for Text Format'
  author 'QPoint Technology'
  description 'Per-project text formatting (Textile or CommonMark), with one-way conversion from Textile to CommonMark.'
  version '1.0.1'
  url 'https://github.com/highdeserthacker/redmine-project-textile-markdown'
  requires_redmine version_or_higher: '6.1.0'

  settings default: {'pandoc_command' => 'pandoc', 'pandoc_timeout' => '120'},
           partial: 'settings/redmine_project_text_format'
end

RedmineProjectTextFormat.apply_patches
