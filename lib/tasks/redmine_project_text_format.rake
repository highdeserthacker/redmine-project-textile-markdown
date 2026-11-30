# frozen_string_literal: true

# Command-line conversions (terminal only). Back up the database first.
namespace :redmine_project_text_format do
  helpers = Module.new do
    module_function

    def logger(prefix)
      last = Time.at(0)
      lambda do |msg|
        if msg.match?(%r{\A\d+/\d+\z})
          next if Time.now - last < 5

          last = Time.now
        end
        puts "#{Time.now.utc.strftime('%F %T')} #{prefix}: #{msg}"
      end
    end

    def check_pandoc
      converter = RedmineProjectTextFormat::Converter.new
      abort "Pandoc not available: #{converter.command}" unless converter.available?
    end

    def user
      ENV['user'].present? ? User.find_by(:login => ENV['user']) : nil
    end

    # Runs one conversion record and prints its summary and warning log.
    def run(projects, mode, csv_rows)
      main = projects.first
      conversion = ProjectTextFormatConversion.create!(:project => main, :project_ids => projects.map(&:id).to_json,
                                                       :user => user, :mode => mode, :state => 'queued')
      RedmineProjectTextFormat::ConversionRunner.run(conversion, :log => logger(main.identifier))
      conversion.reload
      report = conversion.report_data
      puts JSON.pretty_generate(report.except('per_project')) if report.present?
      warnings = conversion.warnings.includes(:project).order(:category, :id).to_a
      warnings.each do |w|
        puts "#{w.category} #{w.project&.identifier} #{w.label} #{RedmineProjectTextFormat::Warnings.absolute(w.url)} #{w.detail}"
      end
      csv_rows.concat(warnings)
      puts "conversion ##{conversion.id}: #{conversion.state} #{conversion.message}"
      conversion
    end

    def write_csv(rows)
      return if ENV['csv'].blank?

      File.write(ENV['csv'], RedmineProjectTextFormat::Warnings.to_csv(rows))
      puts "warning log: #{rows.size} rows written to #{ENV['csv']}"
    end
  end

  desc <<~DESC
    Convert one project's text from Textile to CommonMark (one way, no undo).
      project=<identifier>   required
      subprojects=1          also convert its sub-projects (all levels) that use Textile,
                             together, in one transaction
      dryrun=1               convert in memory only, write nothing
      csv=<file>             also write the warning log as CSV
      user=<login>           recorded as the user who ran it (optional)
    Back up the database first. The projects are closed (read-only) while they convert.
  DESC
  task :convert => :environment do
    project = Project.find_by(:identifier => ENV['project'].to_s)
    abort "Project not found: #{ENV['project'].inspect}" unless project

    textile = ->(p) {RedmineProjectTextFormat.format_for(p) == RedmineProjectTextFormat::TEXTILE}
    abort "#{project.identifier} doesn't use Textile" unless textile.call(project)
    helpers.check_pandoc
    dryrun = ENV['dryrun'] == '1'
    puts 'WARNING: one-way conversion, no undo. Back up the database first.' unless dryrun

    projects = [project]
    projects += project.descendants.to_a.select {|p| textile.call(p) && p.status != Project::STATUS_ARCHIVED} if ENV['subprojects'] == '1'
    rows = []
    conversion = helpers.run(projects, dryrun ? 'dryrun' : 'convert', rows)
    helpers.write_csv(rows)
    exit(conversion.state == 'done' ? 0 : 1)
  end

  desc <<~DESC
    Convert every project that uses Textile to CommonMark (one way, no undo).
    Each project converts on its own (own transaction), in order; stops at the first failure.
      dryrun=1               convert in memory only, write nothing (one combined warning log)
      archived=1             include archived projects (default: active and closed only)
      csv=<file>             also write the combined warning log as CSV
      user=<login>           recorded as the user who ran it (optional)
    Back up the database first. Each project is closed (read-only) while it converts.
    When all projects are CommonMark, you can set the global text formatting
    (Administration > Settings > General) to CommonMark.
  DESC
  task :convert_all => :environment do
    helpers.check_pandoc
    dryrun = ENV['dryrun'] == '1'
    puts 'WARNING: one-way conversion of all Textile projects, no undo. Back up the database first.' unless dryrun

    statuses = [Project::STATUS_ACTIVE, Project::STATUS_CLOSED]
    statuses << Project::STATUS_ARCHIVED if ENV['archived'] == '1'
    projects = Project.where(:status => statuses).order(:lft).to_a.select do |p|
      RedmineProjectTextFormat.format_for(p) == RedmineProjectTextFormat::TEXTILE
    end
    puts "#{projects.size} project(s) use Textile."
    rows = []
    failed = nil
    projects.each_with_index do |project, i|
      puts "--- #{i + 1}/#{projects.size} #{project.identifier}"
      conversion = helpers.run([project], dryrun ? 'dryrun' : 'convert', rows)
      next if conversion.state == 'done'

      failed = project
      break
    end
    helpers.write_csv(rows)
    if failed
      puts "Stopped at #{failed.identifier}: it failed, and is unchanged. The projects before it are converted."
      exit 1
    end
    puts "All #{projects.size} project(s) #{dryrun ? 'dry-run' : 'converted'}."
  end
end
