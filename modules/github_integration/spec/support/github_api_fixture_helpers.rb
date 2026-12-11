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

##
# Builders for responses of the GitHub REST API, as consumed by live sync.
#
# The pull request and check run objects of the API have the same schema as the
# ones inside webhook payloads, so the webhook fixtures are reused for them.
module GithubApiFixtureHelpers
  def github_api_url = "https://api.github.com"

  # The repository of the webhook fixtures.
  def github_repository = "test_user/webhooks_playground"

  # A pull request as returned by `GET /repos/:owner/:repo/pulls/:number`.
  def github_api_pull_request(number:, body:, state: "open", updated_at: "2026-12-01T10:00:00Z", **overrides)
    webhook_payload("pull_request", "opened", title: "Pull request #{number}", body:)
      .fetch("pull_request")
      .merge("id" => 9_000 + number,
             "number" => number,
             "state" => state,
             "updated_at" => updated_at,
             "html_url" => "https://github.com/#{github_repository}/pull/#{number}")
      .merge(overrides.stringify_keys)
  end

  # A hit of `GET /search/issues` for the given pull request.
  def github_search_item(pull_request)
    {
      "number" => pull_request["number"],
      "html_url" => pull_request["html_url"],
      "body" => pull_request["body"],
      "state" => pull_request["state"],
      "updated_at" => pull_request["updated_at"],
      "repository_url" => "#{github_api_url}/repos/#{github_repository}",
      "pull_request" => { "html_url" => pull_request["html_url"] }
    }
  end

  def github_search_result(*pull_requests)
    {
      "total_count" => pull_requests.size,
      "incomplete_results" => false,
      "items" => pull_requests.map { |pull_request| github_search_item(pull_request) }
    }
  end

  # An entry of `GET /repos/:owner/:repo/commits/:sha/check-runs`.
  def github_api_check_run(id:, name: "build", conclusion: "success", **overrides)
    webhook_payload("check_run", "completed_success")
      .fetch("check_run")
      .merge("id" => id, "name" => name, "conclusion" => conclusion)
      .merge(overrides.stringify_keys)
  end

  def github_check_runs_result(*check_runs)
    { "total_count" => check_runs.size, "check_runs" => check_runs }
  end

  # `GET /repos/:owner/:repo/branches/:branch`
  def github_api_branch(name:, sha:, repository: github_repository, message: "Fix the crash\n\nLong text",
                        date: "2026-12-01T09:00:00Z", author: "Some Committer")
    {
      "name" => name,
      "commit" => {
        "sha" => sha,
        "html_url" => "https://github.com/#{repository}/commit/#{sha}",
        "commit" => {
          "message" => message,
          "author" => { "name" => author, "date" => "2026-11-30T09:00:00Z" },
          "committer" => { "name" => author, "date" => date }
        }
      }
    }
  end

  # `GET /repos/:owner/:repo/git/matching-refs/heads/:prefix`
  def github_matching_refs(*branch_names)
    branch_names.map do |name|
      { "ref" => "refs/heads/#{name}", "object" => { "sha" => "0" * 40, "type" => "commit" } }
    end
  end

  def github_response(body, status: 200, headers: {})
    { status:, body: body.to_json, headers: { "Content-Type" => "application/json" }.merge(headers) }
  end
end

RSpec.configure do |config|
  config.include GithubApiFixtureHelpers
end
