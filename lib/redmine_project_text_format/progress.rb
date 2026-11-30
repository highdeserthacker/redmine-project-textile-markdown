# frozen_string_literal: true

module RedmineProjectTextFormat
  # Live progress of running conversions, in this process's memory. The
  # conversion runs in one database transaction, so its progress can't be
  # read from the database meanwhile. With several Redmine processes, the
  # progress page shows "running" without counts.
  module Progress
    @map = Concurrent::Map.new

    def self.set(id, done, total)
      @map[id] = {done: done, total: total, at: Time.now}
    end

    def self.get(id)
      @map[id]
    end

    def self.clear(id)
      @map.delete(id)
    end
  end
end
