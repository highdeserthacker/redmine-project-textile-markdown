# frozen_string_literal: true

# Confirmation page, start, progress page and warning log of a project text
# conversion. Who: users with the Edit project permission on the project
# (and on each sub-project they include), or admins.
class ProjectTextFormatConversionsController < ApplicationController
  menu_item :settings

  WARNINGS_PER_PAGE = 100

  before_action :find_project_by_project_id
  before_action :authorize_convert, :only => [:new, :create]
  before_action :find_conversion, :only => [:show, :restore, :warnings]

  def new
    @converter = RedmineProjectTextFormat::Converter.new
    @pandoc_version = @converter.version
    @running = @project.rptf_conversion_running
    project_converter = RedmineProjectTextFormat::ProjectConverter.new(@project, :converter => @converter)
    @counts = project_converter.counts
    @total = @counts.values.sum
    @includes = project_converter.include_links
    @subprojects, @subprojects_excluded = subproject_choices
    @subproject_totals = @subprojects.to_h do |p|
      [p.id, RedmineProjectTextFormat::ProjectConverter.new(p, :converter => @converter).total]
    end
    @estimate = ((@total + @subproject_totals.values.sum) * RedmineProjectTextFormat::ProjectConverter::MS_PER_ITEM / 1000.0).ceil
    @last_dryrun = ProjectTextFormatConversion.where(:project_id => @project.id, :mode => 'dryrun', :state => 'done').
      order(:id).last
  end

  def create
    mode = params[:mode_convert].present? ? 'convert' : 'dryrun'
    ids = [@project.id]
    ids += subproject_choices.first.map(&:id) if params[:include_subprojects] == '1'
    if (running = Project.where(:id => ids).to_a.filter_map(&:rptf_conversion_running).first)
      redirect_to project_text_format_conversion_path(running.project, running)
      return
    end
    unless RedmineProjectTextFormat::Converter.new.available?
      flash[:error] = l(:rptf_error_no_pandoc)
      redirect_to new_project_text_format_conversion_path(@project)
      return
    end

    conversion = ProjectTextFormatConversion.create!(:project => @project, :project_ids => ids.to_json,
                                                     :user => User.current, :mode => mode, :state => 'queued')
    ProjectTextFormatConversionJob.perform_later(conversion.id)
    redirect_to project_text_format_conversion_path(@project, conversion)
  end

  def show
    @live = RedmineProjectTextFormat::Progress.get(@conversion.id)
    @report = @conversion.report_data
    scope = @conversion.warnings
    @category_counts = scope.group(:category).count
    @category = params[:category].presence_in(RedmineProjectTextFormat::Warnings::CATEGORIES)
    scope = scope.where(:category => @category) if @category
    @warning_count = scope.count
    @warning_pages = Redmine::Pagination::Paginator.new(@warning_count, WARNINGS_PER_PAGE, params['page'])
    @warnings = scope.includes(:project).order(:category, :id).
      limit(@warning_pages.per_page).offset(@warning_pages.offset).to_a
  end

  # The whole warning log as CSV, no limit.
  def warnings
    rows = @conversion.warnings.includes(:project).order(:category, :id)
    send_data RedmineProjectTextFormat::Warnings.to_csv(rows),
              :type => 'text/csv; header=present',
              :filename => "text-format-warnings-#{@project.identifier}-#{@conversion.id}.csv"
  end

  # Puts back the project's status after a conversion that died (stale).
  def restore
    unless @conversion.stale? && (User.current.admin? || @conversion.user_id == User.current.id)
      deny_access
      return
    end

    @conversion.scope_projects.each do |p|
      p.update_column(:status, Project::STATUS_ACTIVE) if p.status == Project::STATUS_CLOSED && p.id != @project.id
    end
    @project.update_column(:status, @conversion.previous_status) if @conversion.previous_status
    @conversion.update_columns(:state => 'failed', :message => l(:rptf_text_restored),
                               :finished_on => Time.now, :updated_on => Time.now)
    flash[:notice] = l(:rptf_text_restored)
    redirect_to project_text_format_conversion_path(@project, @conversion)
  end

  private

  # [offered, [[project, reason], ...]]: sub-projects (all levels) that use
  # Textile. Offered: active, and the user may edit them.
  def subproject_choices
    offered = []
    excluded = []
    @project.descendants.visible.to_a.each do |p|
      next unless RedmineProjectTextFormat.format_for(p) == RedmineProjectTextFormat::TEXTILE

      if p.status != Project::STATUS_ACTIVE
        excluded << [p, l(:rptf_text_excluded_not_active)]
      elsif !User.current.allowed_to?(:edit_project, p)
        excluded << [p, l(:rptf_text_excluded_no_permission)]
      else
        offered << p
      end
    end
    [offered, excluded]
  end

  def authorize_convert
    allowed = User.current.allowed_to?(:edit_project, @project)
    textile = RedmineProjectTextFormat.format_for(@project) == RedmineProjectTextFormat::TEXTILE
    return if allowed && textile

    if allowed
      flash[:error] = l(:rptf_error_not_textile)
      redirect_to settings_project_path(@project)
    else
      deny_access
    end
  end

  def find_conversion
    @conversion = ProjectTextFormatConversion.find_by(:id => params[:id], :project_id => @project.id)
    render_404 unless @conversion && @project.visible?
  end
end
