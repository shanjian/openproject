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
  # A small, read-only client for the parts of the GitHub REST API live sync needs.
  #
  # Requests of one kind are sent concurrently (`get_many`). A request that fails
  # on its own (404, timeout, ...) comes back as a {Response} that is not `ok?`,
  # so one broken repository does not stop the others. Conditions that make
  # every further request pointless raise instead: an invalid token
  # ({Unauthorized}) and exhausted rate limits ({RateLimited}).
  class Client
    class Error < StandardError; end

    class Unauthorized < Error
      def initialize(msg = "GitHub rejected the configured access token")
        super
      end
    end

    class RateLimited < Error
      attr_reader :retry_in

      def initialize(retry_in)
        @retry_in = retry_in
        super("GitHub rate limit reached, not retrying for #{retry_in}s")
      end
    end

    Response = Data.define(:status, :json, :error) do
      def ok? = status == 200

      def not_found? = status == 404
    end

    API_VERSION = "2022-11-28"
    REQUEST_TIMEOUT = 8
    SEARCH_QUERY_LIMIT = 256
    REPOSITORIES_PER_PAGE = 100

    def initialize(config)
      @config = config
    end

    ##
    # Pull requests whose body mentions the work package, as returned by the search API.
    #
    # GitHub's search treats `OP#123` as the words "OP" and "123", so it also
    # returns pull requests that merely contain both. It is only used to find
    # candidates, callers have to check the bodies themselves.
    #
    # Returns the search result items (not necessarily all hits: the most recently
    # updated 100 per request).
    def search_pull_requests(work_package_id)
      paths = search_queries(work_package_id).map do |query|
        "/search/issues?#{{ q: query, sort: 'updated', order: 'desc', per_page: 100 }.to_query}"
      end

      get_many(paths).flat_map do |response|
        warn_about(response, "pull request search")
        response.ok? ? Array(response.json["items"]) : []
      end
    end

    # @param targets [Array<#repository, #number>]
    def pull_requests(targets)
      get_many(targets.map { |t| "/repos/#{t.repository}/pulls/#{t.number}" })
    end

    # @param targets [Array<#repository, #sha>]
    def check_runs(targets)
      get_many(targets.map { |t| "/repos/#{t.repository}/commits/#{t.sha}/check-runs?per_page=100" })
    end

    # Refs (of branches) starting with the prefix.
    # @param targets [Array<#repository, #prefix>]
    def matching_branches(targets)
      get_many(targets.map { |t| "/repos/#{t.repository}/git/matching-refs/heads/#{encode(t.prefix)}" })
    end

    # @param targets [Array<#repository, #name>]
    def branches(targets)
      get_many(targets.map { |t| "/repos/#{t.repository}/branches/#{encode(t.name)}" })
    end

    ##
    # What an administrator wants to know before relying on the settings: does GitHub
    # accept the token (`/rate_limit` is available to every valid token and does not
    # count against the limits), whose is it (not available to every kind of token)
    # and can it see the places to search.
    #
    # Returns the responses in this order: rate limit, user, then one per scope.
    def check_connection(scopes)
      scope_paths = scopes.map { |scope| scope.repository? ? "/repos/#{scope.name}" : "/users/#{scope.name}" }

      get_many(["/rate_limit", "/user", *scope_paths])
    end

    ##
    # Full names of the (non archived) repositories of a user or organization, the
    # most recently pushed to first. `nil` when they could not be listed.
    def repositories(owner)
      query = { per_page: REPOSITORIES_PER_PAGE, sort: "pushed" }.to_query
      response = get_many(["/orgs/#{owner}/repos?#{query}&type=all"]).first
      response = get_many(["/users/#{owner}/repos?#{query}"]).first if response.not_found?

      unless response.ok?
        warn_about(response, "repository listing of #{owner}")
        return
      end

      response.json.reject { |repo| repo["archived"] || repo["disabled"] }.pluck("full_name")
    end

    private

    attr_reader :config

    def search_queries(work_package_id)
      id = work_package_id.to_i
      base = %[("OP##{id}" OR "work_packages/#{id}" OR "wp/#{id}") is:pr in:body]

      # The query length is limited, so many scopes need more than one query.
      chunks = [[]]
      config.scopes.map(&:qualifier).each do |qualifier|
        chunks << [] if [base, *chunks.last, qualifier].join(" ").length > SEARCH_QUERY_LIMIT
        chunks.last << qualifier
      end

      chunks.map { |qualifiers| [base, *qualifiers].join(" ") }
    end

    def get_many(paths)
      return [] if paths.empty?

      responses = http.get(*paths.map { |path| "#{config.api_url}#{path}" })
      responses = [responses] unless responses.is_a?(Array)

      responses.map { |response| wrap(response) }
    end

    def http
      OpenProject
        .httpx
        .with(
          headers: {
            "Accept" => "application/vnd.github+json",
            "Authorization" => "Bearer #{config.token}",
            "X-GitHub-Api-Version" => API_VERSION
          },
          timeout: { request_timeout: REQUEST_TIMEOUT }
        )
    end

    def wrap(response)
      return Response.new(status: nil, json: nil, error: response.error.to_s) if response.is_a?(HTTPX::ErrorResponse)

      check_limits!(response)
      json = parse(response)

      Response.new(status: response.status,
                   json:,
                   error: response.status == 200 ? nil : "HTTP #{response.status}: #{json.try(:[], 'message')}")
    end

    def check_limits!(response)
      case response.status
      when 401 then raise Unauthorized
      when 429 then raise RateLimited, retry_in(response)
      when 403 then raise RateLimited, retry_in(response) if rate_limited?(response)
      end
    end

    # Primary limits answer with 403 and no requests remaining, secondary limits with a Retry-After.
    def rate_limited?(response)
      response.headers["x-ratelimit-remaining"] == "0" || response.headers["retry-after"].present?
    end

    def retry_in(response)
      seconds = response.headers["retry-after"].presence&.to_i
      seconds ||= response.headers["x-ratelimit-reset"].presence&.to_i&.-(Time.now.to_i)

      (seconds || 60).clamp(1, 3600)
    end

    def parse(response)
      JSON.parse(response.body.to_s)
    rescue JSON::ParserError
      nil
    end

    # Keeps the slashes of branch names, escapes everything else.
    def encode(path)
      path.to_s.split("/", -1).map { |segment| ERB::Util.url_encode(segment) }.join("/")
    end

    def warn_about(response, what)
      return if response.ok?

      OpenProject.logger.warn("GitHub live sync: #{what} failed (#{response.error})")
    end
  end
end
