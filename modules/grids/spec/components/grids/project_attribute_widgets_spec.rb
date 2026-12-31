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

require "rails_helper"

RSpec.describe Grids::ProjectAttributeWidgets, type: :component do
  shared_let(:project) { create(:project) }

  subject(:component) { described_class.new(project, current_user: user) }

  let(:user) { create(:user, member_with_permissions: { project => permissions }) }

  context "with the permission to view project attributes" do
    let(:permissions) { %i[view_project view_project_attributes] }

    it "renders" do
      expect(component).to be_render
    end
  end

  context "without the permission to view project attributes" do
    let(:permissions) { %i[view_project] }

    it "does not render" do
      expect(component).not_to be_render
    end

    # Users who may create projects see all project attributes that are not admin only,
    # so the attributes need to be guarded by the permission in the project.
    it "does not render for a user who may create projects" do
      create(:global_member, principal: user, roles: [create(:global_role, permissions: %i[add_project])])

      expect(component).not_to be_render
    end
  end
end
