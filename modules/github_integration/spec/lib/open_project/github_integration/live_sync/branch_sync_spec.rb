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

RSpec.describe OpenProject::GithubIntegration::LiveSync::BranchSync, :webmock do
  subject(:sync) { described_class.new(work_package, config:, client:).call }

  let(:type) { create(:type, name: "Feature") }
  let(:project) { create(:project, types: [type]) }
  let(:work_package) { create(:work_package, project:, type:) }
  let(:prefix) { "feature/#{work_package.id}-" }
  let(:branch_name) { "#{prefix}fix-the-crash" }
  let(:sha) { "a265d6b7bcf836b77ed9e32f824b231585c6a355" }

  let(:scopes) { github_repository }
  let(:settings) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => scopes } }
  let(:config) { OpenProject::GithubIntegration::LiveSync::Configuration.new(settings) }
  let(:client) { OpenProject::GithubIntegration::LiveSync::Client.new(config) }

  let(:cache) { ActiveSupport::Cache::MemoryStore.new }

  before { allow(Rails).to receive(:cache).and_return(cache) }

  def stub_matching(repository, *names, **)
    stub_request(:get, "#{github_api_url}/repos/#{repository}/git/matching-refs/heads/#{prefix}")
      .to_return(**github_response(github_matching_refs(*names)), **)
  end

  def stub_branch(name, repository: github_repository, **)
    stub_request(:get, "#{github_api_url}/repos/#{repository}/branches/#{name}")
      .to_return(**github_response(github_api_branch(name:, sha:, repository:, **)))
  end

  def stub_missing_branch(name, repository: github_repository)
    stub_request(:get, "#{github_api_url}/repos/#{repository}/branches/#{name}")
      .to_return(**github_response({ "message" => "Branch not found" }, status: 404))
  end

  def branch_url(name, repository: github_repository)
    GithubBranch.build_html_url("https://github.com/#{repository}", name)
  end

  context "with a branch following the naming convention in a configured repository" do
    before do
      stub_matching(github_repository, branch_name)
      stub_branch(branch_name, message: "Fix the crash\n\nLong explanation", author: "Jane Doe", date: "2026-12-01T09:30:00Z")
    end

    it "stores it, linked to the work package" do
      expect { sync }.to change(GithubBranch, :count).by(1)

      branch = GithubBranch.last
      expect(branch).to have_attributes(
        name: branch_name,
        repository: github_repository,
        github_html_url: branch_url(branch_name),
        last_commit_sha: sha,
        last_commit_message: "Fix the crash",
        last_commit_html_url: "https://github.com/#{github_repository}/commit/#{sha}",
        last_commit_author: "Jane Doe",
        github_updated_at: Time.zone.parse("2026-12-01T09:30:00Z")
      )
      expect(branch.work_packages).to eq([work_package])
    end

    it "updates the branch on the next run instead of creating another one" do
      sync
      other_sha = "b" * 40
      stub_request(:get, "#{github_api_url}/repos/#{github_repository}/branches/#{branch_name}")
        .to_return(**github_response(github_api_branch(name: branch_name, sha: other_sha)))

      described_class.new(work_package, config:, client:).call

      expect(GithubBranch.count).to eq(1)
      expect(GithubBranch.last.last_commit_sha).to eq(other_sha)
    end

    it "does not comment on the work package" do
      expect { sync }.not_to change { work_package.journals.count }
    end

    context "when the branch is known from a push webhook already" do
      before do
        OpenProject::GithubIntegration::NotificationHandler::Helper::Payload.new(
          webhook_payload("push", "branch_pushed", branch: branch_name)
        ).then do |payload|
          OpenProject::GithubIntegration::Services::UpsertBranch.new.call(payload, work_packages: [work_package])
        end
      end

      it "is the same branch, as it is identified by its URL" do
        expect { sync }.not_to change(GithubBranch, :count)

        expect(GithubBranch.find_by!(github_html_url: branch_url(branch_name)))
          .to have_attributes(last_commit_sha: sha, work_packages: [work_package])
      end
    end
  end

  context "with the settings of a project" do
    let(:config) { OpenProject::GithubIntegration::LiveSync::Configuration.new(settings, project:) }

    before do
      stub_matching(github_repository, branch_name)
      stub_branch(branch_name)
    end

    it "links the branch to the work package of the project" do
      sync

      expect(GithubBranch.last.work_packages).to eq([work_package])
    end

    context "when the work package belongs to another project" do
      let(:config) do
        OpenProject::GithubIntegration::LiveSync::Configuration.new(settings, project: create(:project))
      end

      it "does not link it" do
        expect { sync }.not_to change(GithubBranch, :count)
      end
    end
  end

  context "with several repositories, one of which cannot be asked" do
    let(:scopes) { "acme/web acme/broken acme/api" }

    before do
      stub_matching("acme/web")
      stub_matching("acme/broken", status: 500, body: "{}")
      stub_matching("acme/api", branch_name)
      stub_branch(branch_name, repository: "acme/api")
      allow(OpenProject.logger).to receive(:warn)
    end

    it "stores what is found in the others" do
      sync

      expect(GithubBranch.pluck(:repository, :name)).to eq([["acme/api", branch_name]])
    end
  end

  context "with an owner as scope" do
    let(:scopes) { "acme" }

    before do
      stub_request(:get, "#{github_api_url}/orgs/acme/repos")
        .with(query: hash_including({}))
        .to_return(**github_response([{ "full_name" => "acme/web" }, { "full_name" => "acme/api" }]))
      stub_matching("acme/web")
      stub_matching("acme/api", branch_name)
      stub_branch(branch_name, repository: "acme/api")
    end

    it "looks in all of the owner's repositories" do
      sync

      expect(GithubBranch.pluck(:repository)).to eq(["acme/api"])
    end

    it "remembers the repositories of the owner" do
      sync
      described_class.new(work_package, config:, client:).call

      expect(WebMock).to have_requested(:get, %r{/orgs/acme/repos}).once
    end

    context "when the repositories cannot be listed" do
      before do
        stub_request(:get, "#{github_api_url}/orgs/acme/repos")
          .with(query: hash_including({}))
          .to_return(**github_response({}, status: 500))
        allow(OpenProject.logger).to receive(:warn)
      end

      it "stores nothing and does not remember the failure" do
        expect { sync }.not_to change(GithubBranch, :count)
        expect(cache.exist?("github_live_sync/repositories/#{config.token_fingerprint}/acme")).to be(false)
      end
    end
  end

  context "with more repositories than are looked at" do
    let(:scopes) { "acme/one acme/two acme/three" }

    before do
      allow(config).to receive(:repository_limit).and_return(2)
      stub_matching("acme/one")
      stub_matching("acme/two")
      allow(OpenProject.logger).to receive(:warn)
    end

    it "only asks for the first ones and says so" do
      sync

      expect(WebMock).to have_requested(:get, %r{acme/one/git/matching-refs})
      expect(WebMock).to have_requested(:get, %r{acme/two/git/matching-refs})
      expect(WebMock).not_to have_requested(:get, %r{acme/three})
      expect(OpenProject.logger).to have_received(:warn).with(/only looking .* 2 of 3 repositories/)
    end
  end

  context "with a branch that is tracked already" do
    let!(:tracked) do
      create(:github_branch,
             name: branch_name,
             repository: github_repository,
             github_html_url: branch_url(branch_name),
             last_commit_sha: "c" * 40,
             work_packages: [work_package])
    end

    context "and still there" do
      before do
        stub_matching(github_repository, branch_name)
        stub_branch(branch_name)
      end

      it "brings it up to date" do
        expect { sync }.not_to change(GithubBranch, :count)

        expect(tracked.reload.last_commit_sha).to eq(sha)
      end
    end

    context "and gone from GitHub" do
      before do
        stub_matching(github_repository)
        stub_missing_branch(branch_name)
      end

      it "is removed" do
        expect { sync }.to change(GithubBranch, :count).by(-1)
      end

      context "in a repository that could not be asked" do
        before { stub_matching(github_repository, status: 404, body: { "message" => "Not Found" }.to_json) }

        it "is kept: a 404 can just as well mean that the token has no access" do
          allow(OpenProject.logger).to receive(:warn)

          expect { sync }.not_to change(GithubBranch, :count)
        end
      end

      context "in a repository that is not part of the scopes" do
        let(:scopes) { "acme/other" }

        before do
          stub_matching("acme/other")
          allow(OpenProject.logger).to receive(:warn)
        end

        it "is kept" do
          expect { sync }.not_to change(GithubBranch, :count)
        end
      end
    end

    context "with a name that GitHub's prefix lookup cannot find, but that is known" do
      let(:branch_name) { "hotfix-OP##{work_package.id}-crash" }

      before do
        stub_matching(github_repository)
        stub_branch("hotfix-OP%23#{work_package.id}-crash")
      end

      it "is refreshed all the same" do
        sync

        expect(tracked.reload.last_commit_sha).to eq(sha)
      end
    end
  end

  context "with nothing found and nothing tracked" do
    before { stub_matching(github_repository) }

    it "does not ask for branches" do
      expect { sync }.not_to change(GithubBranch, :count)

      expect(WebMock).not_to have_requested(:get, %r{/branches/})
    end
  end

  context "with a type whose name has to be sanitized for the branch name" do
    let(:type) { create(:type, name: "Bug & Fix") }
    let(:prefix) { "bug-and-fix/#{work_package.id}-" }

    before do
      stub_matching(github_repository, branch_name)
      stub_branch(branch_name)
    end

    it "looks for the prefix the Git snippets of the tab produce" do
      sync

      expect(GithubBranch.pluck(:name)).to eq([branch_name])
    end
  end
end
