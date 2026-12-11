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
  # What was submitted with the settings forms (instance wide and per project).
  class FormInput
    attr_reader :access_token, :scopes, :user_login, :ttl

    def self.from(params)
      submitted = params.fetch(:github_live_sync, {}).permit(:access_token, :remove_token, :scopes, :user_login, :ttl)

      new(access_token: submitted[:access_token].to_s.strip.presence,
          remove_token: submitted[:remove_token] == "1",
          scopes: submitted[:scopes].to_s,
          user_login: submitted[:user_login].to_s.strip,
          ttl: submitted[:ttl].to_s.strip)
    end

    def initialize(access_token:, remove_token:, scopes:, user_login:, ttl:)
      @access_token = access_token
      @remove_token = remove_token
      @scopes = scopes
      @user_login = user_login
      @ttl = ttl
    end

    # A new token replaces the saved one, leaving the field empty keeps it, and
    # removing it takes an explicit request.
    def token_for(saved)
      access_token || (saved.presence unless @remove_token)
    end

    # The places to search the way they are saved, `nil` for none.
    def normalized_scopes
      Configuration.new({ "github_live_search_scopes" => scopes }).scopes.join(" ").presence
    end

    # The seconds between checks, once they have been validated.
    def ttl_value
      ttl.presence&.to_i
    end

    # What the form shows again when it has to be corrected.
    def values
      { scopes:, user_login:, ttl: }
    end
  end
end
