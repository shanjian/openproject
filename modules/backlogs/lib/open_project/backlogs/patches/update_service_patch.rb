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

module OpenProject::Backlogs::Patches::UpdateServicePatch
  def self.included(base)
    base.prepend InstanceMethods
  end

  module InstanceMethods
    def update_descendants(work_package)
      super_result = super

      if work_package.in_backlogs_type? && work_package.saved_change_to_version_id?
        super_result += inherit_version_to_descendants(work_package)
      end

      super_result
    end

    # Moves the tasks below the work package along to its new version.
    #
    # Parent and child are allowed to have different versions, so only tasks that are still open and that
    # shared the version the work package had before the change follow. Finished tasks remain in the version
    # they were completed in and tasks placed into another version keep that placement.
    def inherit_version_to_descendants(work_package)
      all_descendants = sorted_descendants(work_package)
      previous_version_id = work_package.saved_change_to_version_id.first
      following_tasks = tasks_following_version_change(all_descendants, previous_version_id)

      attributes = { version_id: work_package.version_id }

      following_tasks.map do |task|
        # Ensure the parent is already moved to new version so that validation errors are avoided.
        task.parent = ([work_package] + all_descendants).detect { |d| d.id == task.parent_id }
        set_descendant_attributes(attributes, task)
      end
    end

    def sorted_descendants(work_package)
      work_package
        .descendants
        .includes(:status, project: :enabled_modules)
        .order_by_ancestors("asc")
        .select("work_packages.*")
    end

    # Expects the descendants to be sorted top down. A descendant that does not follow shields everything
    # below it as the version of the parent does not change for those.
    def tasks_following_version_change(descendants, previous_version_id)
      staying_ids = Set.new

      descendants.reject do |descendant|
        stays = staying_ids.include?(descendant.parent_id) ||
          !follows_version_change?(descendant, previous_version_id)

        staying_ids << descendant.id if stays
        stays
      end
    end

    # A previous_version_id of nil is a match for tasks without a version.
    def follows_version_change?(work_package, previous_version_id)
      work_package.is_task? &&
        !work_package.closed? &&
        work_package.version_id == previous_version_id
    end
  end
end
