# frozen_string_literal: true

#-- copyright
# OpenProject is an open source project management software.
# Copyright (C) the OpenProject GmbH
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License version 3.
#
# OpenProject is a fork of ChiliProject, which is a fork of Redmine. The copyright follows:
# Copyright (C) 2006-2013 Jean-Philippe Lang
# Copyright (C) 2010-2013 the ChiliProject Team
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
#
# See COPYRIGHT and LICENSE files for more details.
#++

module OpenProject::GithubIntegration::LiveSync
  ##
  # Runs a sync for a work package, but not more often than the configured ttl
  # and never concurrently for the same work package.
  #
  # The tab asks for the pull requests and the branches in parallel, and the
  # badge of the tab asks again. The advisory lock makes later requests wait for
  # the first one so they all get the synced data, the freshness marker keeps them
  # from syncing again once it is done.
  #
  # A failing sync must never break the request it is part of: errors are logged
  # and the data stored so far is served. After a failure (or when GitHub rate limits
  # us) it is not tried again for a while. Only the token that ran into the limit
  # (or was rejected) is paused, not those of other projects.
  class Refresher
    LOCK_TIMEOUT = 10 # seconds to wait for another request that is syncing
    FAILURE_BACKOFF = 20.seconds
    UNAUTHORIZED_BACKOFF = 10.minutes

    def self.call(work_package, kind, &)
      new(work_package, kind).call(&)
    end

    def initialize(work_package, kind)
      @work_package = work_package
      @kind = kind
    end

    def call(&)
      config = Configuration.for(work_package.project)
      return unless config.enabled?
      return if paused?(config) || fresh?

      OpenProject::Mutex.with_advisory_lock(WorkPackage, lock_name, timeout_seconds: LOCK_TIMEOUT) do
        refresh(config, &) unless fresh?
      end
    rescue StandardError => e
      # e.g. the database or the cache failing, not the sync itself
      OpenProject.logger.error(e)
    end

    private

    attr_reader :work_package, :kind

    def refresh(config, &)
      succeeded = run(config, &)

      Rails.cache.write(fresh_key, true, expires_in: succeeded ? config.ttl : FAILURE_BACKOFF)
    end

    # Returns whether the sync went through.
    def run(config)
      yield config, Client.new(config)
      true
    rescue Client::RateLimited => e
      OpenProject.logger.warn("GitHub live sync paused: #{e.message}")
      pause(config, e.retry_in)
      false
    rescue Client::Unauthorized => e
      OpenProject.logger.error("GitHub live sync paused: #{e.message}")
      pause(config, UNAUTHORIZED_BACKOFF)
      false
    rescue StandardError => e
      OpenProject.logger.error(e)
      false
    end

    def paused?(config)
      Rails.cache.exist?(paused_key(config))
    end

    def pause(config, duration)
      Rails.cache.write(paused_key(config), true, expires_in: duration)
    end

    def paused_key(config)
      "github_live_sync/paused/#{config.token_fingerprint}"
    end

    def fresh?
      Rails.cache.exist?(fresh_key)
    end

    def fresh_key
      "github_live_sync/#{kind}/#{work_package.id}"
    end

    def lock_name
      "github_live_sync_#{kind}_#{work_package.id}"
    end
  end
end
