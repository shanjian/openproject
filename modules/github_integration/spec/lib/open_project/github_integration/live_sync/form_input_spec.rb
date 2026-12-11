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

RSpec.describe OpenProject::GithubIntegration::LiveSync::FormInput do
  def from(values)
    described_class.from(ActionController::Parameters.new(github_live_sync: values))
  end

  it "reads what is submitted" do
    input = from(access_token: " ghp_new ", scopes: "acme", user_login: " bot ", ttl: " 90 ")

    expect(input).to have_attributes(access_token: "ghp_new", scopes: "acme", user_login: "bot", ttl: "90", ttl_value: 90)
  end

  it "copes with nothing submitted" do
    input = described_class.from(ActionController::Parameters.new)

    expect(input).to have_attributes(access_token: nil, scopes: "", user_login: "", ttl: "", ttl_value: nil)
  end

  it "ignores everything else" do
    input = from(access_token: "ghp_new", admin: "1")

    expect(input.values.keys).to contain_exactly(:scopes, :user_login, :ttl)
  end

  describe "#token_for" do
    it "takes a new token" do
      expect(from(access_token: "ghp_new").token_for("ghp_old")).to eq("ghp_new")
    end

    it "keeps the saved token when the field is empty" do
      expect(from(access_token: "").token_for("ghp_old")).to eq("ghp_old")
    end

    it "removes the saved token on request" do
      expect(from(remove_token: "1").token_for("ghp_old")).to be_nil
    end

    it "prefers a new token to removing the old one" do
      expect(from(access_token: "ghp_new", remove_token: "1").token_for("ghp_old")).to eq("ghp_new")
    end

    it "has none when there is none" do
      expect(from({}).token_for(nil)).to be_nil
      expect(from({}).token_for("")).to be_nil
    end
  end
end
