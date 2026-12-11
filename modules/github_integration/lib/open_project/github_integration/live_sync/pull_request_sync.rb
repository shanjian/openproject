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
  # Finds the pull requests mentioning a work package on GitHub and stores them
  # (and their latest check runs) like the `pull_request` and `check_run` webhooks do.
  #
  # Pull requests are found by searching the configured scopes. Pull requests
  # that are already linked to the work package and still open are refreshed
  # directly, as the search index lags behind and does not see check runs.
  #
  # Unlike the webhook handler, this does not comment on the work packages: it
  # only brings the data of the tab up to date, it is not an event.
  class PullRequestSync
    include OpenProject::GithubIntegration::NotificationHandler::Helper

    MAX_PULL_REQUESTS = 20

    Target = Data.define(:repository, :number)
    CheckRunTarget = Data.define(:repository, :sha)

    def initialize(work_package, config:, client:)
      @work_package = work_package
      @config = config
      @client = client
    end

    def call
      targets = (found_targets | linked_targets).first(MAX_PULL_REQUESTS)
      return if targets.empty?

      stored = client
                 .pull_requests(targets)
                 .zip(targets)
                 .filter_map { |response, target| store_pull_request(response, target) }

      store_check_runs(stored)
    end

    private

    attr_reader :work_package, :config, :client

    def user
      @user ||= config.user
    end

    # Pull requests the search turned up whose body really mentions the work package
    # and that changed since they were last seen.
    def found_targets
      client
        .search_pull_requests(work_package.id)
        .select { |item| extract_work_package_ids(item["body"]).include?(work_package.id) }
        .reject { |item| unchanged?(item) }
        .filter_map { |item| target_of(item) }
    end

    def target_of(item)
      repository = item["repository_url"].to_s.split("/repos/", 2).second
      number = item["number"]

      Target.new(repository, number) if repository.present? && number.present?
    end

    # Finished pull requests only change when they are updated. Pull requests that
    # have been deployed are not touched, the state would be reset.
    def unchanged?(item)
      existing = GithubPullRequest.find_by(github_html_url: item.dig("pull_request", "html_url") || item["html_url"])
      return false if existing.nil? || existing.open?
      return true if existing.deployed?

      existing.github_updated_at.present? && existing.github_updated_at >= Time.zone.parse(item["updated_at"].to_s)
    end

    def linked_targets
      work_package
        .github_pull_requests
        .where(state: "open")
        .map { |pull_request| Target.new(pull_request.repository, pull_request.number) }
    end

    # Returns the stored pull request together with the commit its checks ran on.
    def store_pull_request(response, target)
      return warn_about(response, target) unless response.ok?

      upsert_pull_request(response.json)
    rescue KeyError, ActiveRecord::ActiveRecordError => e
      OpenProject.logger.warn("GitHub live sync: skipped #{target.repository}##{target.number} (#{e.message})")
      nil
    end

    def warn_about(response, target)
      OpenProject.logger.warn(
        "GitHub live sync: could not fetch #{target.repository}##{target.number} (#{response.error})"
      )
      nil
    end

    def upsert_pull_request(payload)
      mentioned = find_mentioned_work_packages(payload["body"], user).select { |work_package| config.may_link?(work_package) }
      existing = GithubPullRequest.find_by_github_identifiers(id: payload["id"], url: payload["html_url"])
      # The pull request does not (or no longer) mention anything it could be linked to.
      return if mentioned.empty? && existing.nil?

      pull_request = OpenProject::GithubIntegration::Services::UpsertPullRequest
                       .new
                       .call(payload, work_packages: mentioned)

      [pull_request, payload.dig("head", "sha")]
    end

    def store_check_runs(stored)
      stored = stored.select { |pull_request, sha| check_runs_needed?(pull_request, sha) }
      return if stored.empty?

      targets = stored.map { |pull_request, sha| CheckRunTarget.new(pull_request.repository, sha) }

      client.check_runs(targets).zip(stored).each do |response, (pull_request, _sha)|
        store_check_runs_of(pull_request, response)
      end
    end

    # Check runs of open pull requests change all the time. For the others, the
    # ones seen last are final, unless there are none yet.
    def check_runs_needed?(pull_request, sha)
      sha.present? && (pull_request.open? || pull_request.github_check_runs.none?)
    end

    def store_check_runs_of(pull_request, response)
      return unless response.ok?

      Array(response.json["check_runs"]).each { |check_run| store_check_run(check_run, pull_request) }
    end

    def store_check_run(check_run, pull_request)
      # Checks of apps that have been removed since carry no app.
      return if check_run["app"].blank?

      OpenProject::GithubIntegration::Services::UpsertCheckRun.new.call(check_run, pull_request:)
    rescue KeyError, ActiveRecord::ActiveRecordError => e
      OpenProject.logger.warn("GitHub live sync: skipped check run #{check_run['id']} (#{e.message})")
    end
  end
end
