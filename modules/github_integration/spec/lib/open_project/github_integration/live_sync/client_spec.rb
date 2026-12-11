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

RSpec.describe OpenProject::GithubIntegration::LiveSync::Client, :webmock do
  subject(:client) { described_class.new(config) }

  let(:config) do
    OpenProject::GithubIntegration::LiveSync::Configuration.new(
      { "github_access_token" => "ghp_secret", "github_live_search_scopes" => scopes }
    )
  end
  let(:scopes) { "acme other/repo" }

  let(:repo_target) { Struct.new(:repository, :number, :sha, :prefix, :name) }

  describe "#search_pull_requests" do
    subject(:items) { client.search_pull_requests(42) }

    let(:pull_request) { github_api_pull_request(number: 7, body: "OP#42") }
    let(:requests) { Set.new } # WebMock evaluates the stub block more than once per request
    let!(:search) do
      stub_request(:get, %r{\A#{github_api_url}/search/issues})
        .with { |request| requests << request.uri.query_values }
        .to_return(**github_response(github_search_result(pull_request)))
    end

    it "returns the hits" do
      expect(items.pluck("number")).to eq([7])
    end

    it "searches the bodies of pull requests of the scopes for all ways to reference the work package" do
      items

      expect(requests.size).to eq(1)
      expect(requests.first).to include(
        "q" => %[("OP#42" OR "work_packages/42" OR "wp/42") is:pr in:body user:acme repo:other/repo],
        "sort" => "updated", "order" => "desc", "per_page" => "100"
      )
    end

    it "authenticates with the token and asks for the versioned JSON API" do
      items

      expect(WebMock).to have_requested(:get, /search\/issues/).with(
        headers: { "Authorization" => "Bearer ghp_secret",
                   "Accept" => "application/vnd.github+json",
                   "X-GitHub-Api-Version" => "2022-11-28" }
      )
    end

    context "with so many scopes that the query would get too long" do
      let(:scopes) { (1..12).map { |i| "organisation-with-a-long-name-#{i}" }.join(" ") }

      it "splits them into multiple queries, each within the limit" do
        items

        queries = requests.pluck("q")
        expect(queries.size).to be > 1
        expect(queries).to all(satisfy { |q| q.length <= 256 })
        expect(queries.join(" ").scan(/user:organisation-with-a-long-name-\d+/).uniq.size).to eq(12)
      end
    end

    context "when the search fails" do
      let!(:search) do
        stub_request(:get, "#{github_api_url}/search/issues")
          .with(query: hash_including({}))
          .to_return(**github_response({ "message" => "Validation Failed" }, status: 422))
      end

      it "returns nothing and logs it" do
        allow(OpenProject.logger).to receive(:warn)

        expect(items).to eq([])
        expect(OpenProject.logger).to have_received(:warn).with(/pull request search failed.*422.*Validation Failed/)
      end
    end
  end

  describe "fetching many resources" do
    let(:targets) do
      [repo_target.new(repository: "acme/web", number: 1), repo_target.new(repository: "acme/web", number: 2)]
    end

    it "returns the responses in the order of the targets" do
      stub_request(:get, "#{github_api_url}/repos/acme/web/pulls/1").to_return(**github_response({ "number" => 1 }))
      stub_request(:get, "#{github_api_url}/repos/acme/web/pulls/2").to_return(**github_response({ "number" => 2 }))

      responses = client.pull_requests(targets)

      expect(responses.map { |response| response.json["number"] }).to eq([1, 2])
      expect(responses).to all(be_ok)
    end

    it "does not fail as a whole when single requests do" do
      stub_request(:get, "#{github_api_url}/repos/acme/web/pulls/1")
        .to_return(**github_response({ "message" => "Not Found" }, status: 404))
      stub_request(:get, "#{github_api_url}/repos/acme/web/pulls/2").to_timeout

      first, second = client.pull_requests(targets)

      expect(first).to have_attributes(ok?: false, not_found?: true, error: "HTTP 404: Not Found")
      expect(second).to have_attributes(ok?: false, status: nil, error: be_present)
    end

    it "does not send requests when there is nothing to fetch" do
      expect(client.pull_requests([])).to eq([])
    end

    it "copes with a body that is not JSON" do
      stub_request(:get, "#{github_api_url}/repos/acme/web/pulls/1").to_return(status: 200, body: "<html>")

      response = client.pull_requests(targets.first(1)).first

      expect(response).to have_attributes(ok?: true, json: nil)
    end

    context "when GitHub rejects the token" do
      it "raises" do
        stub_request(:get, /pulls/).to_return(**github_response({ "message" => "Bad credentials" }, status: 401))

        expect { client.pull_requests(targets) }.to raise_error(described_class::Unauthorized)
      end
    end

    context "when the rate limit is exhausted" do
      it "raises with the time to wait given by a Retry-After header" do
        stub_request(:get, /pulls/)
          .to_return(**github_response({}, status: 403, headers: { "Retry-After" => "75" }))

        expect { client.pull_requests(targets) }
          .to raise_error(described_class::RateLimited) { |error| expect(error.retry_in).to eq(75) }
      end

      it "raises with the time left until the limit resets for the primary limit" do
        reset = 5.minutes.from_now.to_i
        stub_request(:get, /pulls/)
          .to_return(**github_response({}, status: 403,
                                           headers: { "X-RateLimit-Remaining" => "0", "X-RateLimit-Reset" => reset.to_s }))

        expect { client.pull_requests(targets) }
          .to raise_error(described_class::RateLimited) { |error| expect(error.retry_in).to be_between(290, 300) }
      end

      it "raises for a 429" do
        stub_request(:get, /pulls/).to_return(**github_response({}, status: 429))

        expect { client.pull_requests(targets) }
          .to raise_error(described_class::RateLimited) { |error| expect(error.retry_in).to eq(60) }
      end

      it "does not treat a 403 for missing permissions as such" do
        denied = github_response({ "message" => "Resource not accessible" },
                                 status: 403,
                                 headers: { "X-RateLimit-Remaining" => "4000" })
        stub_request(:get, /pulls/).to_return(**denied)

        expect(client.pull_requests(targets.first(1)).first).to have_attributes(ok?: false, status: 403)
      end
    end
  end

  describe "#check_runs" do
    it "asks for the check runs of the commit" do
      request = stub_request(:get, "#{github_api_url}/repos/acme/web/commits/abc123/check-runs")
                  .with(query: { per_page: 100 })
                  .to_return(**github_response(github_check_runs_result))

      client.check_runs([repo_target.new(repository: "acme/web", sha: "abc123")])

      expect(request).to have_been_requested
    end
  end

  describe "#matching_branches and #branches" do
    it "looks for the refs starting with the prefix" do
      request = stub_request(:get, "#{github_api_url}/repos/acme/web/git/matching-refs/heads/feature/42-")
                  .to_return(**github_response(github_matching_refs("feature/42-a")))

      response = client.matching_branches([repo_target.new(repository: "acme/web", prefix: "feature/42-")]).first

      expect(request).to have_been_requested
      expect(response.json.pluck("ref")).to eq(["refs/heads/feature/42-a"])
    end

    it "keeps the slashes of branch names but escapes everything else" do
      request = stub_request(:get, "#{github_api_url}/repos/acme/web/branches/feature/42-fix%20%23it%3F")
                  .to_return(**github_response(github_api_branch(name: "feature/42-fix #it?", sha: "abc")))

      response = client.branches([repo_target.new(repository: "acme/web", name: "feature/42-fix #it?")]).first

      expect(request).to have_been_requested
      expect(response).to be_ok
    end
  end

  describe "#check_connection" do
    it "asks for the rate limit, the user and each of the places to search, in this order" do
      stub_request(:get, "#{github_api_url}/rate_limit").to_return(**github_response({ "resources" => {} }))
      stub_request(:get, "#{github_api_url}/user").to_return(**github_response({ "login" => "octocat" }))
      stub_request(:get, "#{github_api_url}/users/acme").to_return(**github_response({ "login" => "acme" }))
      stub_request(:get, "#{github_api_url}/repos/other/repo")
        .to_return(**github_response({ "message" => "Not Found" }, status: 404))

      responses = client.check_connection(config.scopes)

      expect(responses.map(&:status)).to eq([200, 200, 200, 404])
      expect(responses.second.json).to eq("login" => "octocat")
    end
  end

  describe "#repositories" do
    it "lists the non archived repositories of an organization" do
      stub_request(:get, "#{github_api_url}/orgs/acme/repos")
        .with(query: hash_including("sort" => "pushed", "per_page" => "100", "type" => "all"))
        .to_return(**github_response([{ "full_name" => "acme/web" },
                                      { "full_name" => "acme/old", "archived" => true },
                                      { "full_name" => "acme/gone", "disabled" => true },
                                      { "full_name" => "acme/api" }]))

      expect(client.repositories("acme")).to eq(%w[acme/web acme/api])
    end

    it "falls back to the repositories of a user" do
      stub_request(:get, "#{github_api_url}/orgs/alice/repos")
        .with(query: hash_including({})).to_return(**github_response({ "message" => "Not Found" }, status: 404))
      stub_request(:get, "#{github_api_url}/users/alice/repos")
        .with(query: hash_including("sort" => "pushed")).to_return(**github_response([{ "full_name" => "alice/dots" }]))

      expect(client.repositories("alice")).to eq(%w[alice/dots])
    end

    it "returns nil when they cannot be listed" do
      stub_request(:get, "#{github_api_url}/orgs/acme/repos")
        .with(query: hash_including({})).to_return(**github_response({ "message" => "Server Error" }, status: 500))
      allow(OpenProject.logger).to receive(:warn)

      expect(client.repositories("acme")).to be_nil
    end
  end
end
