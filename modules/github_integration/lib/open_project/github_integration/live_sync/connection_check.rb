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
  # Asks GitHub whether the configured token works and can see the configured
  # places to search. Used by the "Check connection" button of the settings page.
  #
  # Never raises: whatever goes wrong comes back as the `error` of the result.
  class ConnectionCheck
    ##
    # @!attribute error [String, nil] what is wrong with the token or the connection, if anything
    # @!attribute user [String, nil] the GitHub login the token belongs to
    # @!attribute limits [Hash] the remaining requests per kind (`:search`, `:core`) as `{ limit:, remaining: }`
    # @!attribute scopes [Array<Array(Configuration::Scope, Boolean)>] each place to search and whether it can be seen
    Result = Data.define(:error, :user, :limits, :scopes) do
      def ok? = error.nil?
    end

    def initialize(config, client: Client.new(config))
      @config = config
      @client = client
    end

    def call
      rate_limit, user, *scopes = client.check_connection(config.scopes)

      return failure(connection_error(rate_limit)) unless rate_limit.ok?

      success(rate_limit, user, scopes)
    rescue Client::Unauthorized
      failure(I18n.t("github_live_sync.check.rejected"))
    rescue Client::RateLimited => e
      failure(I18n.t("github_live_sync.check.rate_limited", seconds: e.retry_in))
    end

    private

    attr_reader :config, :client

    def success(rate_limit, user, scopes)
      Result.new(error: nil,
                 user: (user.json.try(:[], "login") if user.ok?),
                 limits: limits(rate_limit.json),
                 scopes: config.scopes.zip(scopes.map(&:ok?)))
    end

    def failure(message)
      Result.new(error: message, user: nil, limits: {}, scopes: [])
    end

    def connection_error(response)
      I18n.t("github_live_sync.check.failed", reason: response.error.presence || "unknown")
    end

    def limits(json)
      resources = json.try(:[], "resources") || {}

      %w[search core].index_with do |kind|
        { limit: resources.dig(kind, "limit"), remaining: resources.dig(kind, "remaining") }
      end.symbolize_keys
    end
  end
end
