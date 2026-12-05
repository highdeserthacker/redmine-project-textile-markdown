# frozen_string_literal: true

# Read-only REST endpoint giving the text format a project renders in:
# GET /projects/:id/text_format.json (or .xml). Answered to anyone who may
# view the project, with Redmine's usual API authentication; otherwise the
# same 401, 403 or 404 Redmine gives for the project itself.
class ProjectTextFormatsController < ApplicationController
  accept_api_auth :show

  before_action :find_project, :check_project_privacy

  def show
    @text_formatting = RedmineProjectTextFormat.format_for(@project)
    respond_to do |format|
      format.api
    end
  end
end
