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

RSpec.describe OpenProject::GithubIntegration::LiveSync::PullRequestSync, :webmock do
  subject(:sync) { described_class.new(work_package, config:, client:).call }

  let(:work_package) { create(:work_package) }
  let(:settings) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "test_user" } }
  let(:config) { OpenProject::GithubIntegration::LiveSync::Configuration.new(settings) }
  let(:client) { OpenProject::GithubIntegration::LiveSync::Client.new(config) }

  let(:pull_request) { github_api_pull_request(number: 7, body: "Fixes OP##{work_package.id}") }

  def stub_search(*pull_requests)
    stub_request(:get, "#{github_api_url}/search/issues")
      .with(query: hash_including({}))
      .to_return(**github_response(github_search_result(*pull_requests)))
  end

  def stub_pull_request(api_pull_request, **response)
    stub_request(:get, "#{github_api_url}/repos/#{github_repository}/pulls/#{api_pull_request['number']}")
      .to_return(**github_response(api_pull_request), **response)
  end

  def stub_check_runs(api_pull_request, *check_runs)
    stub_request(:get, "#{github_api_url}/repos/#{github_repository}/commits/#{api_pull_request.dig('head', 'sha')}/check-runs")
      .with(query: hash_including({}))
      .to_return(**github_response(github_check_runs_result(*check_runs)))
  end

  def stored_pull_request(number)
    GithubPullRequest.find_by!(number:)
  end

  context "with a pull request mentioning the work package" do
    before do
      stub_search(pull_request)
      stub_pull_request(pull_request)
      stub_check_runs(pull_request, github_api_check_run(id: 1), github_api_check_run(id: 2, name: "lint"))
    end

    it "stores it and links it to the work package" do
      expect { sync }.to change(GithubPullRequest, :count).by(1)

      expect(stored_pull_request(7)).to have_attributes(
        title: "Pull request 7",
        state: "open",
        repository: github_repository,
        github_html_url: pull_request["html_url"],
        github_id: pull_request["id"],
        draft: false,
        merged: false
      )
      expect(stored_pull_request(7).work_packages).to eq([work_package])
    end

    it "stores its check runs" do
      sync

      expect(stored_pull_request(7).github_check_runs.pluck(:github_id, :name, :conclusion))
        .to contain_exactly([1, "build", "success"], [2, "lint", "success"])
    end

    it "stores the same as the webhook would" do
      sync
      synced = stored_pull_request(7).attributes.except("id", "created_at", "updated_at", "github_user_id")
      GithubPullRequest.find_by!(number: 7).destroy!

      OpenProject::GithubIntegration::Services::UpsertPullRequest
        .new
        .call(pull_request, work_packages: [work_package])

      expect(stored_pull_request(7).attributes.except("id", "created_at", "updated_at", "github_user_id")).to eq(synced)
    end

    it "does not comment on the work package" do
      expect { sync }.not_to change { work_package.journals.count }
    end

    it "updates what it has stored on the next run" do
      sync
      stub_pull_request(pull_request.merge("title" => "Better title"))

      described_class.new(work_package, config:, client:).call

      expect(GithubPullRequest.count).to eq(1)
      expect(stored_pull_request(7).title).to eq("Better title")
      expect(stored_pull_request(7).github_check_runs.count).to eq(2)
    end
  end

  context "with a pull request the search only found because it contains the same words" do
    let(:pull_request) { github_api_pull_request(number: 7, body: "OP##{work_package.id + 1} and OP 5") }

    before { stub_search(pull_request) }

    it "does not fetch or store it" do
      expect { sync }.not_to change(GithubPullRequest, :count)

      expect(WebMock).not_to have_requested(:get, /pulls\//)
    end
  end

  context "with a pull request that does not mention the work package any more when fetched" do
    before do
      stub_search(pull_request)
      stub_pull_request(pull_request.merge("body" => "Edited, nothing to see here"))
    end

    it "does not store it" do
      expect { sync }.not_to change(GithubPullRequest, :count)
    end
  end

  context "with a pull request mentioning more work packages" do
    let(:other_work_package) { create(:work_package) }
    let(:pull_request) do
      github_api_pull_request(number: 7, body: "OP##{work_package.id} and OP##{other_work_package.id} but not OP#999999")
    end

    before do
      stub_search(pull_request)
      stub_pull_request(pull_request)
      stub_check_runs(pull_request)
    end

    it "links all of them, like the webhook does" do
      sync

      expect(stored_pull_request(7).work_packages).to contain_exactly(work_package, other_work_package)
    end
  end

  context "with the settings of a project" do
    let(:config) { OpenProject::GithubIntegration::LiveSync::Configuration.new(settings, project: work_package.project) }
    let(:same_project_work_package) { create(:work_package, project: work_package.project) }
    let(:other_project_work_package) { create(:work_package) }
    let(:pull_request) do
      github_api_pull_request(
        number: 7,
        body: "OP##{work_package.id}, OP##{same_project_work_package.id} and OP##{other_project_work_package.id}"
      )
    end

    before do
      stub_search(pull_request)
      stub_pull_request(pull_request)
      stub_check_runs(pull_request)
    end

    it "links the work packages of the project only" do
      sync

      expect(stored_pull_request(7).work_packages).to contain_exactly(work_package, same_project_work_package)
    end

    it "does not take over the links of other projects" do
      create(:github_pull_request,
             number: 7,
             github_id: pull_request["id"],
             github_html_url: pull_request["html_url"],
             repository: github_repository,
             work_packages: [other_project_work_package])

      sync

      expect(stored_pull_request(7).work_packages)
        .to contain_exactly(work_package, same_project_work_package, other_project_work_package)
    end
  end

  context "with a user configured that may not comment on the work package" do
    let(:settings) { super().merge("github_user_id" => create(:user).id) }

    before do
      stub_search(pull_request)
      stub_pull_request(pull_request)
    end

    it "does not link anything" do
      expect { sync }.not_to change(GithubPullRequest, :count)
    end
  end

  context "with an open pull request that is linked already, but not found by the search (yet)" do
    let!(:existing) do
      create(:github_pull_request,
             number: 7,
             github_id: pull_request["id"],
             github_html_url: pull_request["html_url"],
             repository: github_repository,
             state: "open",
             work_packages: [work_package])
    end
    let(:merged) do
      pull_request.merge("state" => "closed", "merged" => true, "merged_at" => "2026-12-02T10:00:00Z",
                         "updated_at" => "2026-12-02T10:00:00Z", "merge_commit_sha" => "a" * 40)
    end

    before do
      stub_search
      stub_pull_request(merged)
      stub_check_runs(merged, github_api_check_run(id: 3))
    end

    it "refreshes it directly" do
      sync

      expect(existing.reload).to have_attributes(state: "closed", merged: true, merge_commit_sha: "a" * 40)
      expect(existing.work_packages).to eq([work_package])
      expect(existing.github_check_runs.pluck(:github_id)).to eq([3])
    end

    context "when it does not mention the work package any more" do
      before { stub_pull_request(merged.merge("body" => "Reworded")) }

      it "keeps it linked, like the webhook does" do
        sync

        expect(existing.reload).to have_attributes(state: "closed", body: "Reworded")
        expect(existing.work_packages).to eq([work_package])
      end
    end
  end

  context "with a finished pull request that is stored already" do
    let(:stored_at) { Time.zone.parse("2026-12-02T10:00:00Z") }
    let!(:existing) do
      create(:github_pull_request,
             number: 7,
             github_id: pull_request["id"],
             github_html_url: pull_request["html_url"],
             repository: github_repository,
             state: "closed",
             github_updated_at: stored_at,
             work_packages: [work_package])
    end

    before { stub_search(pull_request.merge("state" => "closed", "updated_at" => found_updated_at)) }

    context "and did not change since" do
      let(:found_updated_at) { "2026-12-01T10:00:00Z" }

      it "is not fetched again" do
        sync

        expect(WebMock).not_to have_requested(:get, /pulls\//)
      end
    end

    context "and was updated since" do
      let(:found_updated_at) { "2026-12-03T10:00:00Z" }
      let(:updated) { pull_request.merge("state" => "closed", "title" => "Renamed", "updated_at" => found_updated_at) }

      before do
        stub_pull_request(updated)
        stub_check_runs(updated)
      end

      it "is fetched again" do
        sync

        expect(existing.reload).to have_attributes(title: "Renamed", github_updated_at: Time.zone.parse(found_updated_at))
      end

      it "does not ask for its check runs again once it has some" do
        create(:github_check_run, github_pull_request: existing)

        sync

        expect(WebMock).not_to have_requested(:get, /check-runs/)
      end
    end

    context "and has been deployed" do
      let(:found_updated_at) { "2026-12-03T10:00:00Z" }

      before { existing.update!(state: "deployed") }

      it "is left alone, as fetching it would reset its state" do
        sync

        expect(WebMock).not_to have_requested(:get, /pulls\//)
        expect(existing.reload.state).to eq("deployed")
      end
    end
  end

  context "when fetching one of the pull requests fails" do
    let(:second) { github_api_pull_request(number: 8, body: "OP##{work_package.id}") }

    before do
      stub_search(pull_request, second)
      stub_pull_request(pull_request, status: 404, body: { "message" => "Not Found" }.to_json)
      stub_pull_request(second)
      stub_check_runs(second)
      allow(OpenProject.logger).to receive(:warn)
    end

    it "stores the others and logs it" do
      sync

      expect(GithubPullRequest.pluck(:number)).to eq([8])
      expect(OpenProject.logger).to have_received(:warn).with(/could not fetch #{github_repository}#7.*404/)
    end
  end

  context "with check runs that cannot be stored" do
    before do
      stub_search(pull_request)
      stub_pull_request(pull_request)
      stub_check_runs(pull_request,
                      github_api_check_run(id: 1, app: nil),
                      github_api_check_run(id: 2, name: "lint"))
    end

    it "skips them and stores the rest" do
      sync

      expect(stored_pull_request(7).github_check_runs.pluck(:github_id)).to eq([2])
    end
  end

  context "when GitHub rejects the token" do
    before { stub_request(:get, /api.github.com/).to_return(**github_response({}, status: 401)) }

    it "raises, so that it is not retried right away" do
      expect { sync }.to raise_error(OpenProject::GithubIntegration::LiveSync::Client::Unauthorized)
    end
  end

  context "with nothing found and nothing linked" do
    before { stub_search }

    it "does nothing" do
      expect { sync }.not_to change(GithubPullRequest, :count)
      expect(WebMock).not_to have_requested(:get, /pulls\//)
    end
  end
end
