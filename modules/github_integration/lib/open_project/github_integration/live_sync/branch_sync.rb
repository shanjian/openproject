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
  # Finds the branches of a work package on GitHub and stores them like the `push`
  # webhook does, and removes tracked branches that are gone.
  #
  # Branches are looked up by OpenProject's naming convention (`<type>/<id>-<title>`,
  # which is what the "Git snippets" of the GitHub tab produce): GitHub can list the
  # refs starting with a prefix per repository, but cannot search for a name that
  # contains `OP#<id>`. Branches named that way are therefore only kept up to date
  # once they are known (e.g. from a webhook).
  #
  # Every repository of the configured scopes is asked once, so the number of
  # repositories is limited, see {Configuration#repository_limit}.
  class BranchSync
    include OpenProject::GithubIntegration::NotificationHandler::Helper

    MAX_BRANCHES = 30
    REPOSITORIES_TTL = 1.hour
    REF_PREFIX = OpenProject::GithubIntegration::NotificationHandler::Push::BRANCH_REF_PREFIX

    PrefixTarget = Data.define(:repository, :prefix)
    Target = Data.define(:repository, :name)

    def initialize(work_package, config:, client:)
      @work_package = work_package
      @config = config
      @client = client
    end

    def call
      found = find_branch_names(repositories)
      targets = (found_targets(found) | tracked_targets).first(MAX_BRANCHES)
      return if targets.empty?

      client.branches(targets).zip(targets).each do |response, target|
        process(response, target, askable: found.keys)
      end
    end

    private

    attr_reader :work_package, :config, :client

    def user
      @user ||= config.user
    end

    # A branch that is gone is only removed when its repository could be asked: a
    # 404 for a repository the token has no access to means nothing.
    def process(response, target, askable:)
      if response.ok?
        store_branch(response.json, target)
      elsif response.not_found? && askable.include?(target.repository)
        remove_branch(target)
      else
        OpenProject.logger.warn(
          "GitHub live sync: could not fetch branch #{target.name} of #{target.repository} (#{response.error})"
        )
      end
    end

    def repositories
      repositories = scoped_repositories | scoped_owners.flat_map { |owner| owner_repositories(owner) }
      warn_about_limit(repositories.size) if repositories.size > config.repository_limit

      repositories.first(config.repository_limit)
    end

    def scoped_repositories
      config.scopes.select(&:repository?).map(&:name)
    end

    def scoped_owners
      config.scopes.reject(&:repository?).map(&:name)
    end

    def warn_about_limit(count)
      OpenProject.logger.warn(
        "GitHub live sync: only looking for branches in #{config.repository_limit} of #{count} repositories, " \
        "list the relevant ones explicitly in the search scopes"
      )
    end

    def owner_repositories(owner)
      # What an owner has depends on who is asking, so the token is part of the key.
      key = "github_live_sync/repositories/#{config.token_fingerprint}/#{owner}"

      Rails.cache.fetch(key, expires_in: REPOSITORIES_TTL, skip_nil: true) do
        client.repositories(owner)
      end || []
    end

    # The names of the branches following the work package's convention, per
    # repository. Only repositories that could be asked are part of the result.
    def find_branch_names(repositories)
      prefix = branch_convention_prefix(work_package)
      targets = repositories.map { |repository| PrefixTarget.new(repository, prefix) }

      client.matching_branches(targets).zip(repositories).each_with_object({}) do |(response, repository), found|
        found[repository] = convention_branch_names(response.json) if response.ok?
      end
    end

    def convention_branch_names(refs)
      Array(refs)
        .filter_map { |ref| ref["ref"]&.delete_prefix(REF_PREFIX) }
        .select { |name| branch_follows_convention?(name, work_package) }
    end

    def found_targets(found)
      found.flat_map { |repository, names| names.map { |name| Target.new(repository, name) } }
    end

    def tracked_targets
      work_package.github_branches.map { |branch| Target.new(branch.repository, branch.name) }
    end

    def store_branch(branch, target)
      work_packages = linkable_work_packages(target.name)
      return if work_packages.empty? && existing_branch(target).nil?

      OpenProject::GithubIntegration::Services::UpsertBranch
        .new
        .call(wrap_payload(push_payload(branch, target)), work_packages:)
    rescue KeyError, ActiveRecord::ActiveRecordError => e
      OpenProject.logger.warn("GitHub live sync: skipped branch #{target.name} of #{target.repository} (#{e.message})")
    end

    def linkable_work_packages(branch_name)
      find_branch_work_packages(branch_name, user).select { |work_package| config.may_link?(work_package) }
    end

    def remove_branch(target)
      existing_branch(target)&.destroy!
    end

    def existing_branch(target)
      GithubBranch.find_by_github_identifiers(url: GithubBranch.build_html_url(repository_url(target), target.name))
    end

    def repository_url(target)
      "#{config.web_url}/#{target.repository}"
    end

    # Shaped like the data of a push event, which is what the upsert service reads.
    def push_payload(branch, target)
      commit = branch.fetch("commit")
      details = commit.fetch("commit", {})

      {
        "ref" => "#{REF_PREFIX}#{target.name}",
        "after" => commit["sha"],
        "repository" => { "full_name" => target.repository, "html_url" => repository_url(target) },
        "head_commit" => {
          "id" => commit["sha"],
          "message" => details["message"],
          "timestamp" => details.dig("committer", "date") || details.dig("author", "date"),
          "url" => commit["html_url"],
          "author" => { "name" => details.dig("author", "name") }
        }
      }
    end
  end
end
