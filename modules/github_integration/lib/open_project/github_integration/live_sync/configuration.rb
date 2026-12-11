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
  # Reads the live sync settings from the plugin settings
  # (`Setting.plugin_openproject_github_integration`):
  #
  # - `github_access_token`: token used for all GitHub requests. It only needs
  #   read access (pull requests, checks and contents/metadata of the repositories).
  #   Shared with the deploy status check.
  # - `github_live_search_scopes`: where to look for pull requests and branches.
  #   Space/comma separated list of repositories (`owner/repo`) and/or
  #   owners (`owner`, which covers all repositories of that user or organization).
  # - `github_user_id`: the user pull requests and branches are linked as, i.e.
  #   the user the webhook's API key belongs to. Defaults to the system user.
  #   Shared with the deploy status check.
  # - `github_live_search_ttl`: seconds before the same work package is asked
  #   about again. Defaults to 60.
  #
  # These are the instance wide settings. A project can override them with its own
  # (see GithubProjectSetting), which is what {.for} resolves.
  class Configuration
    ##
    # A place to search: a single repository or everything of an owner.
    Scope = Data.define(:kind, :name) do
      # The GitHub search qualifier. `user:` also matches organizations.
      def qualifier
        repository? ? "repo:#{name}" : "user:#{name}"
      end

      def repository?
        kind == :repository
      end

      # How it is written in the settings: `owner/repository` or `owner`.
      def to_s = name
    end

    API_URL = "https://api.github.com"
    WEB_URL = "https://github.com"
    DEFAULT_TTL = 60
    MAX_SCOPES = 20
    MAX_REPOSITORIES = 20

    NAME = /[\w.-]+/
    REPOSITORY_SCOPE = %r{\A(?:repo:)?(?<name>#{NAME}/#{NAME})\z}
    OWNER_SCOPE = /\A(?:(?:org|user):)?(?<name>#{NAME})\z/

    # The instance wide settings.
    def self.current
      new(Setting.plugin_openproject_github_integration)
    end

    ##
    # The settings that apply to the work packages of the project: its own if it
    # overrides the instance wide ones, otherwise those.
    #
    # An override replaces where to search and, when it has one, the token and the
    # time between checks. Without a token of its own the instance's token is used.
    def self.for(project)
      override = project&.github_project_setting
      return current unless override&.overriding?

      instance = Hash(Setting.plugin_openproject_github_integration).with_indifferent_access

      new(instance.merge("github_access_token" => override.access_token.presence || instance[:github_access_token],
                         "github_live_search_scopes" => override.search_scopes,
                         "github_live_search_ttl" => override.search_ttl || instance[:github_live_search_ttl]),
          project:)
    end

    # The project whose own settings these are, `nil` for the instance wide ones.
    attr_reader :project

    def initialize(settings, project: nil)
      @settings = Hash(settings).with_indifferent_access
      @project = project
    end

    def enabled?
      token.present? && scopes.any?
    end

    def token
      settings[:github_access_token].presence
    end

    # The places that are searched, at most MAX_SCOPES.
    def scopes
      @scopes ||= valid_scopes.first(MAX_SCOPES)
    end

    # Whether there are more places configured than are searched.
    def too_many_scopes?
      valid_scopes.size > MAX_SCOPES
    end

    # The entries of the scope setting that are not understood (and thus not searched).
    def ignored_scope_entries
      scope_entries.reject { |entry| parse_scope(entry) }
    end

    def ttl
      seconds = settings[:github_live_search_ttl].presence&.to_i

      seconds&.positive? ? seconds.clamp(10, 3600) : DEFAULT_TTL
    end

    # Whether these are the settings of a project, not the instance wide ones.
    def project_override?
      project.present?
    end

    # Who pull requests and branches are linked as. A project that has set up live
    # on its own does not need a user to be restricted to: it can only link its own
    # work packages (see #may_link?).
    def user
      return User.system if project_override?

      user_id = settings[:github_user_id].presence

      (user_id && User.find_by(id: user_id)) || User.system
    end

    # Settings of a project must not link work packages of other projects, even if
    # a pull request mentions them.
    def may_link?(work_package)
      project.nil? || work_package.project_id == project.id
    end

    # Tells tokens apart (without exposing them), e.g. to pause only the one that
    # ran into a rate limit.
    def token_fingerprint
      Digest::SHA256.hexdigest(token.to_s).first(12)
    end

    def api_url = API_URL

    def web_url = WEB_URL

    # Upper bound of repositories looked at for branches. Every one of them costs
    # an API request each time a work package is opened.
    def repository_limit = MAX_REPOSITORIES

    private

    attr_reader :settings

    def valid_scopes
      @valid_scopes ||= scope_entries.filter_map { |entry| parse_scope(entry) }.uniq
    end

    def scope_entries
      raw = settings[:github_live_search_scopes]
      entries = raw.is_a?(Array) ? raw : raw.to_s.split(/[\s,]+/)

      entries.map { |entry| entry.to_s.strip }.compact_blank
    end

    def parse_scope(entry)
      if (match = REPOSITORY_SCOPE.match(entry))
        Scope.new(:repository, match[:name])
      elsif (match = OWNER_SCOPE.match(entry))
        Scope.new(:owner, match[:name])
      end
    end
  end
end
