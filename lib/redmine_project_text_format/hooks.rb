# frozen_string_literal: true

module RedmineProjectTextFormat
  # View hooks: the format field on the project form, and the "convert text"
  # box on the issue and bulk edit forms.
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_projects_form, :partial => 'redmine_project_text_format/project_field'
    render_on :view_issues_form_details_bottom, :partial => 'redmine_project_text_format/issue_move'
    render_on :view_issues_bulk_edit_details_bottom, :partial => 'redmine_project_text_format/issue_bulk_move'
  end
end
