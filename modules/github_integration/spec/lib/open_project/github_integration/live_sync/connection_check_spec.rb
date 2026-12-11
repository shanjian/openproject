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

require_relative "../../../../spec_helper"

RSpec.describe OpenProject::GithubIntegration::LiveSync::ConnectionCheck, :webmock do
  subject(:result) { described_class.new(config).call }

  let(:config) do
    OpenProject::GithubIntegration::LiveSync::Configuration.new(
      { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "acme other/repo" }
    )
  end
  let(:rate_limit) do
    { "resources" => { "search" => { "limit" => 30, "remaining" => 27 },
                       "core" => { "limit" => 5000, "remaining" => 4999 } } }
  end

  def stub_ok(path, body)
    stub_request(:get, "#{github_api_url}#{path}").to_return(**github_response(body))
  end

  def stub_failure(path, status, **)
    stub_request(:get, "#{github_api_url}#{path}").to_return(**github_response({ "message" => "Nope" }, status:, **))
  end

  context "when GitHub accepts the token" do
    before do
      stub_ok("/rate_limit", rate_limit)
      stub_ok("/user", { "login" => "octocat" })
      stub_ok("/users/acme", { "login" => "acme" })
      stub_failure("/repos/other/repo", 404)
    end

    it "is ok" do
      expect(result).to be_ok
    end

    it "knows whose token it is" do
      expect(result.user).to eq("octocat")
    end

    it "knows how many requests are left" do
      expect(result.limits).to eq(search: { limit: 30, remaining: 27 }, core: { limit: 5000, remaining: 4999 })
    end

    it "knows which places to search can be seen" do
      expect(result.scopes.map { |scope, found| [scope.qualifier, found] })
        .to eq([["user:acme", true], ["repo:other/repo", false]])
    end

    context "when the token does not belong to a user (e.g. of a GitHub App)" do
      before { stub_failure("/user", 403) }

      it "is ok all the same, without a user" do
        expect(result).to be_ok
        expect(result.user).to be_nil
      end
    end
  end

  context "when GitHub rejects the token" do
    before { stub_request(:get, /api.github.com/).to_return(**github_response({}, status: 401)) }

    it "says so" do
      expect(result).not_to be_ok
      expect(result.error).to include("rejected the token")
    end
  end

  context "when the rate limit is reached" do
    before do
      stub_request(:get, /api.github.com/).to_return(**github_response({}, status: 403, headers: { "Retry-After" => "30" }))
    end

    it "says when to try again" do
      expect(result.error).to include("Try again in 30 seconds")
    end
  end

  context "when GitHub cannot be asked" do
    before { stub_request(:get, /api.github.com/).to_timeout }

    it "says so" do
      expect(result).not_to be_ok
      expect(result.error).to include("could not be asked")
      expect(result.scopes).to eq([])
    end
  end

  context "when GitHub answers with an error" do
    before do
      stub_failure("/rate_limit", 500)
      stub_failure("/user", 500)
      stub_failure("/users/acme", 500)
      stub_failure("/repos/other/repo", 500)
    end

    it "says so" do
      expect(result.error).to include("could not be asked (HTTP 500: Nope)")
    end
  end
end
