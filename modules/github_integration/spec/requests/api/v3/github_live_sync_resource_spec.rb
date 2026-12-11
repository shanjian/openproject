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

require_relative "../../../spec_helper"
require "rack/test"

# The API endpoints the tab (and its badge) load the pull requests and branches from
# ask GitHub first when live sync is configured.
RSpec.describe "GitHub live sync through the API", :webmock, content_type: :json do
  include API::V3::Utilities::PathHelper

  let(:type) { create(:type, name: "Feature") }
  let(:project) { create(:project, types: [type]) }
  let(:work_package) { create(:work_package, project:, type:) }
  let(:permissions) { %i[view_work_packages show_github_content] }
  let(:current_user) { create(:user, member_with_roles: { project => create(:project_role, permissions:) }) }

  let(:settings) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => github_repository } }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }

  let(:pull_request) { github_api_pull_request(number: 7, body: "Implements OP##{work_package.id}") }
  let(:branch_name) { "feature/#{work_package.id}-add-live-sync" }
  let(:sha) { "a265d6b7bcf836b77ed9e32f824b231585c6a355" }

  before do
    allow(User).to receive(:current).and_return(current_user)
    allow(Rails).to receive(:cache).and_return(cache)
    allow(Setting).to receive(:plugin_openproject_github_integration).and_return(settings)
  end

  def elements
    JSON.parse(last_response.body).dig("_embedded", "elements")
  end

  def stub_github
    stub_request(:get, "#{github_api_url}/search/issues")
      .with(query: hash_including({}))
      .to_return(**github_response(github_search_result(pull_request)))
    stub_request(:get, "#{github_api_url}/repos/#{github_repository}/pulls/7")
      .to_return(**github_response(pull_request))
    stub_request(:get, %r{#{github_api_url}/repos/#{github_repository}/commits/.*/check-runs})
      .with(query: hash_including({}))
      .to_return(**github_response(github_check_runs_result(github_api_check_run(id: 1))))
    stub_request(:get, "#{github_api_url}/repos/#{github_repository}/git/matching-refs/heads/feature/#{work_package.id}-")
      .to_return(**github_response(github_matching_refs(branch_name)))
    stub_request(:get, "#{github_api_url}/repos/#{github_repository}/branches/#{branch_name}")
      .to_return(**github_response(github_api_branch(name: branch_name, sha:)))
  end

  describe "GET /api/v3/work_packages/:id/github_pull_requests" do
    let(:path) { api_v3_paths.github_pull_requests_by_work_package(work_package.id) }

    context "when configured" do
      before do
        stub_github
        get path
      end

      it "lists the pull request found on GitHub, which has not been sent by a webhook" do
        expect(last_response).to have_http_status(:ok)
        expect(elements.pluck("number")).to eq([7])
        expect(elements.first.dig("_embedded", "checkRuns").pluck("name")).to eq(["build"])
      end

      it "asks GitHub only once for subsequent requests" do
        get path
        get path

        expect(WebMock).to have_requested(:get, /search\/issues/).once
        expect(elements.pluck("number")).to eq([7])
      end

      it "does not touch the branches" do
        expect(WebMock).not_to have_requested(:get, /matching-refs/)
      end
    end

    context "when GitHub cannot be reached" do
      let!(:stored) { create(:github_pull_request, work_packages: [work_package], number: 3) }

      before do
        stub_request(:any, /api.github.com/).to_timeout
        get path
      end

      it "serves what is stored" do
        expect(last_response).to have_http_status(:ok)
        expect(elements.pluck("number")).to eq([3])
      end
    end

    context "when GitHub rejects the token" do
      let!(:stored) { create(:github_pull_request, work_packages: [work_package], number: 3) }

      before do
        stub_request(:any, /api.github.com/).to_return(**github_response({ "message" => "Bad credentials" }, status: 401))
        allow(OpenProject.logger).to receive(:error)
        get path
      end

      it "serves what is stored" do
        expect(last_response).to have_http_status(:ok)
        expect(elements.pluck("number")).to eq([3])
      end
    end

    context "when not configured" do
      let(:settings) { {} }
      let!(:stored) { create(:github_pull_request, work_packages: [work_package], number: 3) }

      before { get path }

      it "serves what is stored without asking GitHub" do
        expect(last_response).to have_http_status(:ok)
        expect(elements.pluck("number")).to eq([3])
        expect(WebMock).not_to have_requested(:any, /github/)
      end
    end

    context "without the permission to see the GitHub content" do
      let(:permissions) { %i[view_work_packages] }

      before do
        stub_github
        get path
      end

      it "responds with 403 and does not ask GitHub on behalf of the user" do
        expect(last_response).to have_http_status(:forbidden)
        expect(WebMock).not_to have_requested(:any, /github/)
      end
    end
  end

  describe "GET /api/v3/work_packages/:id/github_branches" do
    let(:path) { api_v3_paths.github_branches_by_work_package(work_package.id) }

    context "when configured" do
      before do
        stub_github
        get path
      end

      it "lists the branch found on GitHub, which has not been sent by a webhook" do
        expect(last_response).to have_http_status(:ok)
        expect(elements.pluck("name")).to eq([branch_name])
        expect(elements.first).to include("lastCommitSha" => sha, "repository" => github_repository)
      end

      it "does not touch the pull requests" do
        expect(WebMock).not_to have_requested(:get, /search\/issues/)
      end

      it "removes the branch once it is gone from GitHub" do
        travel(2.minutes) do
          stub_request(:get, "#{github_api_url}/repos/#{github_repository}/git/matching-refs/heads/feature/#{work_package.id}-")
            .to_return(**github_response([]))
          stub_request(:get, "#{github_api_url}/repos/#{github_repository}/branches/#{branch_name}")
            .to_return(**github_response({ "message" => "Branch not found" }, status: 404))

          get path
        end

        expect(elements).to eq([])
      end
    end

    context "when not configured" do
      let(:settings) { {} }
      let!(:stored) { create(:github_branch, name: branch_name, work_packages: [work_package]) }

      before { get path }

      it "serves what is stored without asking GitHub" do
        expect(elements.pluck("name")).to eq([branch_name])
        expect(WebMock).not_to have_requested(:any, /github/)
      end
    end
  end

  describe "with settings of the project" do
    def searches
      WebMock::RequestRegistry.instance.requested_signatures.hash.keys.select { |request| request.uri.path == "/search/issues" }
    end

    def search_queries = searches.map { |search| search.uri.query_values["q"] }

    let(:path) { api_v3_paths.github_pull_requests_by_work_package(work_package.id) }
    let(:other_project) { create(:project, types: [type]) }
    let(:other_work_package) { create(:work_package, project: other_project, type:) }
    let(:settings) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "instance-org" } }
    let(:pull_request) do
      github_api_pull_request(number: 7, body: "OP##{work_package.id} and OP##{other_work_package.id}")
    end

    before do
      create(:github_project_setting, project:, search_scopes: github_repository, access_token: "ghp_team")
      stub_request(:get, "#{github_api_url}/search/issues")
        .with(query: hash_including({}))
        .to_return(**github_response(github_search_result(pull_request)))
      stub_request(:get, "#{github_api_url}/repos/#{github_repository}/pulls/7")
        .to_return(**github_response(pull_request))
      stub_request(:get, %r{#{github_api_url}/repos/#{github_repository}/commits/.*/check-runs})
        .with(query: hash_including({}))
        .to_return(**github_response(github_check_runs_result))
    end

    it "searches where the project says, with the token of the project" do
      get path

      expect(searches).not_to be_empty
      expect(searches.map { |search| search.headers["Authorization"] }).to all(eq("Bearer ghp_team"))
      expect(search_queries.join(" ")).to include("repo:#{github_repository}")
      expect(search_queries.join(" ")).not_to include("instance-org")
      expect(elements.pluck("number")).to eq([7])
    end

    it "links the work packages of the project only" do
      get path

      expect(GithubPullRequest.find_by!(number: 7).work_packages).to eq([work_package])
    end

    context "when the instance has no live sync set up" do
      let(:settings) { {} }

      it "searches nevertheless, as the project brings a token" do
        get path

        expect(elements.pluck("number")).to eq([7])
      end
    end

    context "for a work package of a project without settings of its own" do
      let(:path) { api_v3_paths.github_pull_requests_by_work_package(other_work_package.id) }
      let(:current_user) do
        create(:user, member_with_roles: { other_project => create(:project_role, permissions:) })
      end

      it "searches where the instance says" do
        stub_request(:get, "#{github_api_url}/search/issues")
          .with(query: hash_including({}))
          .to_return(**github_response(github_search_result))

        get path

        expect(searches.map { |search| search.headers["Authorization"] }).to all(eq("Bearer ghp_secret"))
        expect(search_queries.join(" ")).to include("user:instance-org")
        expect(search_queries.join(" ")).not_to include(github_repository)
      end
    end
  end
end
