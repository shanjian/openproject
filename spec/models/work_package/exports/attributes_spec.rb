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

RSpec.describe WorkPackage::Exports::Attributes do
  subject(:exporter) { Class.new { include WorkPackage::Exports::Attributes }.new }

  shared_let(:project) { create(:project) }
  shared_let(:hidden_project) { create(:project) }
  shared_let(:visible_related) { create(:work_package, project:) }
  shared_let(:hidden_related) { create(:work_package, project: hidden_project) }

  current_user { create(:user, member_with_permissions: { project => %i[view_work_packages] }) }

  %i[parent epic].each do |attribute|
    describe attribute.to_s do
      # Stubbed, as only the visibility is of interest here and not who may become a parent or an epic.
      def allowed?(attribute, related)
        work_package = build_stubbed(:work_package, project:)
        allow(work_package).to receive(attribute).and_return(related)

        exporter.allowed_to_view_attribute?(work_package, attribute)
      end

      it "is visible when the user can see the #{attribute}" do
        expect(allowed?(attribute, visible_related)).to be(true)
      end

      it "is hidden when the #{attribute} is in a project the user cannot see" do
        expect(allowed?(attribute, hidden_related)).to be(false)
      end

      it "is allowed on a work package without one" do
        expect(allowed?(attribute, nil)).to be(true)
      end
    end
  end
end
