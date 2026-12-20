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

require "spec_helper"

RSpec.describe Queries::WorkPackages::Filter::AssigneeOrReviewerFilter do
  let(:instance) do
    filter = described_class.create!
    filter.values = values
    filter.operator = operator
    filter
  end

  let(:operator) { "=" }
  let(:values) { [] }

  describe "where filter results" do
    shared_let(:project) { create(:project) }
    shared_let(:roy) { create(:user, member_with_permissions: { project => %i[view_work_packages] }) }
    shared_let(:eugene) { create(:user, member_with_permissions: { project => %i[view_work_packages] }) }

    shared_let(:assigned_to_roy) { create(:work_package, project:, assigned_to: roy) }
    shared_let(:reviewed_by_roy) { create(:work_package, project:, assigned_to: eugene, reviewer: roy) }
    shared_let(:assigned_and_reviewed_by_roy) { create(:work_package, project:, assigned_to: roy, reviewer: roy) }
    shared_let(:eugene_only) { create(:work_package, project:, assigned_to: eugene, reviewer: eugene) }
    shared_let(:reviewer_only) { create(:work_package, project:, reviewer: eugene) }
    shared_let(:nobody) { create(:work_package, project:) }

    subject { WorkPackage.where(instance.where) }

    context "for 'is' with a user" do
      let(:values) { [roy.id.to_s] }

      it "returns the work packages the user is assignee or reviewer of" do
        expect(subject)
          .to contain_exactly(assigned_to_roy, reviewed_by_roy, assigned_and_reviewed_by_roy)
      end
    end

    context "for 'is' with several users" do
      let(:values) { [roy.id.to_s, eugene.id.to_s] }

      it "returns the work packages any of them is assignee or reviewer of" do
        expect(subject)
          .to contain_exactly(assigned_to_roy, reviewed_by_roy, assigned_and_reviewed_by_roy, eugene_only, reviewer_only)
      end
    end

    context "for 'is' with the me value" do
      let(:values) { ["me"] }

      current_user { roy }

      it "returns the work packages the current user is assignee or reviewer of" do
        expect(subject)
          .to contain_exactly(assigned_to_roy, reviewed_by_roy, assigned_and_reviewed_by_roy)
      end
    end

    context "for 'is' with an unmatched value" do
      let(:values) { ["0"] }

      it "returns nothing" do
        expect(subject).to be_empty
      end
    end

    context "for 'is not' with a user" do
      let(:operator) { "!" }
      let(:values) { [roy.id.to_s] }

      it "returns the work packages the user is neither assignee nor reviewer of" do
        expect(subject)
          .to contain_exactly(eugene_only, reviewer_only, nobody)
      end
    end

    context "for 'is not empty'" do
      let(:operator) { "*" }

      it "returns the work packages with an assignee or a reviewer" do
        expect(subject)
          .to contain_exactly(assigned_to_roy, reviewed_by_roy, assigned_and_reviewed_by_roy, eugene_only, reviewer_only)
      end
    end

    context "for 'is empty'" do
      let(:operator) { "!*" }

      it "returns the work packages with neither an assignee nor a reviewer" do
        expect(subject)
          .to contain_exactly(nobody)
      end
    end

    context "when combined with another filter in a query" do
      shared_let(:in_review) { create(:status) }

      let(:query) do
        build(:query, project:, user: roy).tap do |query|
          query.filters.clear
          query.add_filter("assignee_or_reviewer", "=", [roy.id.to_s])
          query.add_filter("status_id", "=", [in_review.id.to_s])
        end
      end

      before do
        reviewed_by_roy.update_column(:status_id, in_review.id)
        eugene_only.update_column(:status_id, in_review.id)
      end

      current_user { roy }

      it "keeps the OR inside the filter and ANDs it with the other filters" do
        expect(query).to be_valid
        expect(query.results.work_packages)
          .to contain_exactly(reviewed_by_roy)
      end
    end
  end

  it_behaves_like "basic query filter" do
    let(:type) { :list_optional }
    let(:class_key) { :assignee_or_reviewer }
    let(:human_name) { "Assignee or reviewer" }

    describe "#ar_object_filter?" do
      it "is true" do
        expect(instance).to be_ar_object_filter
      end
    end
  end
end
