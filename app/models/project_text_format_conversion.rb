# frozen_string_literal: true

# One conversion (or dry run) of a project's text, and of the sub-projects
# chosen with it: state, counts, summary report, and who started it. Kept as
# a record of what was converted, and when. Its warnings are
# ProjectTextFormatWarning rows.
class ProjectTextFormatConversion < ApplicationRecord
  belongs_to :project
  belongs_to :user, :optional => true
  has_many :warnings, :class_name => 'ProjectTextFormatWarning', :foreign_key => 'conversion_id',
                      :dependent => :delete_all

  MODES = %w(dryrun convert).freeze
  STALE_AFTER = 15.minutes

  validates :mode, :inclusion => {:in => MODES}

  # Projects of this run: the project first, then the chosen sub-projects.
  def scope_projects
    ids = project_ids.present? ? JSON.parse(project_ids) : [project_id]
    ids = [project_id] + (ids - [project_id])
    by_id = Project.where(:id => ids).index_by(&:id)
    ids.filter_map {|id| by_id[id]}
  rescue JSON::ParserError
    [project]
  end

  def running?
    %w(queued running).include?(state)
  end

  # Queued or running, but no progress for a while: the process was likely
  # restarted, and the job is gone.
  def stale?
    return false unless running?

    live = RedmineProjectTextFormat::Progress.get(id)
    last = live ? live[:at] : updated_on
    last.nil? || last < STALE_AFTER.ago
  end

  def report_data
    report.present? ? JSON.parse(report) : {}
  rescue JSON::ParserError
    {}
  end

  # The latest finished run that covered the project (alone or as a sub-project).
  def self.latest_for(project)
    where(:state => %w(done failed)).where("project_id = ? OR project_ids LIKE ?", project.id, "%#{project.id}%").
      order(:id).reverse_each.detect {|c| c.scope_projects.map(&:id).include?(project.id)}
  end
end
