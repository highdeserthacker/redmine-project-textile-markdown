# frozen_string_literal: true

module RedmineProjectTextFormat
  # Runs one ProjectTextFormatConversion record: a dry run, or a real
  # conversion of one project and, if chosen, its Textile sub-projects
  # (Q34.1). In a real conversion every selected project is frozen (closed,
  # read-only), all are converted in one transaction (all or nothing), and
  # each gets its former status back. Warnings are saved in
  # project_text_format_warnings. Used by the job and by the rake tasks.
  module ConversionRunner
    def self.run(conversion, log: nil)
      projects = []
      reports = []
      frozen = {}
      warnings = []
      projects = conversion.scope_projects
      now = Time.now
      conversion.update_columns(:state => 'running', :started_on => now, :updated_on => now,
                                :previous_status => conversion.project.status)
      grand_total = 0
      offset = 0
      progress = lambda do |done, _total|
        Progress.set(conversion.id, offset + done, grand_total)
        log&.call("#{offset + done}/#{grand_total}")
      end
      converters = projects.map {|p| ProjectConverter.new(p, :progress => progress, :warnings => warnings)}
      grand_total = converters.sum(&:total)

      run_each = lambda do |method|
        converters.each do |converter|
          reports << converter.public_send(method)
          offset += reports.last['total']
        end
      end
      if conversion.mode == 'convert'
        projects.each do |p|
          next unless p.status == ::Project::STATUS_ACTIVE

          frozen[p.id] = p.status
          p.update_column(:status, ::Project::STATUS_CLOSED) # freeze: read-only for everyone
        end
        ::ActiveRecord::Base.transaction do
          converters.each do |converter|
            reports << converter.convert!(:transaction => false)
            offset += reports.last['total']
          end
        end
      else
        run_each.call(:dry_run)
      end

      summary = summarize(reports, projects)
      save_warnings(conversion, warnings)
      conversion.update_columns(:state => 'done', :report => summary.to_json, :total => summary['total'],
                                :done_count => summary['converted'], :finished_on => Time.now,
                                :updated_on => Time.now)
      log&.call("done: #{summary['converted']} of #{summary['total']} items in #{projects.size} project(s), " \
                "#{summary['failures'].size} failures, #{warnings.size} warnings, #{summary['seconds']} s")
      conversion
    rescue StandardError => e
      Rails.logger.error("redmine_project_text_format: conversion #{conversion&.id} failed: #{e.class}: #{e.message}")
      if e.is_a?(ProjectConverter::FailedItems)
        # The transaction rolled back: keep only the failures (W9), which name what to fix.
        warnings = warnings.select {|w| w[:category] == 'W9'}
        reports << e.report
      end
      save_warnings(conversion, warnings) if conversion
      summary = begin
        summarize(reports, projects)
      rescue StandardError
        {}
      end
      conversion&.update_columns(:state => 'failed', :message => "#{e.class}: #{e.message}"[0, 2000],
                                 :report => summary.to_json, :finished_on => Time.now, :updated_on => Time.now)
      log&.call("failed: #{e.class}: #{e.message}")
      conversion
    ensure
      frozen&.each {|id, status| ::Project.where(:id => id).update_all(:status => status)}
      Progress.clear(conversion.id) if conversion
    end

    def self.summarize(reports, projects)
      counts = Hash.new(0)
      warnings = Hash.new(0)
      reports.each do |r|
        r['counts'].to_h.each {|k, v| counts[k] += v}
        r['warnings'].to_h.each {|k, v| warnings[k] += v}
      end
      {
        'mode' => reports.first&.dig('mode'),
        'projects' => projects.map(&:identifier),
        'pandoc' => reports.first&.dig('pandoc'),
        'counts' => counts, 'warnings' => warnings,
        'total' => reports.sum {|r| r['total'].to_i},
        'converted' => reports.sum {|r| r['converted'].to_i},
        'failures' => reports.flat_map {|r| Array(r['failures'])},
        'seconds' => reports.sum {|r| r['seconds'].to_f}.round(1),
        'per_project' => reports.map {|r| r.slice('project', 'total', 'converted', 'seconds')}
      }
    end

    def self.save_warnings(conversion, warnings)
      ::ProjectTextFormatWarning.where(:conversion_id => conversion.id).delete_all
      warnings.each_slice(1000) do |slice|
        rows = slice.map {|w| w.merge(:conversion_id => conversion.id)}
        ::ProjectTextFormatWarning.insert_all(rows)
      end
    end
  end
end
