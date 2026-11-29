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

class UsersController < ApplicationController
  include OpTurbo::ComponentStream

  layout "admin"

  before_action :authorize_global, except: %i[show deletion_info destroy]

  before_action :find_user, only: %i[show
                                     edit
                                     update
                                     change_status_info
                                     change_status
                                     destroy
                                     deletion_info
                                     resend_invitation
                                     invitation_link
                                     password_reset_link]
  # should also contain destroy but post data can not be redirected
  before_action :require_login, only: [:deletion_info]
  before_action :authorize_for_user, only: [:destroy]
  before_action :check_if_deletion_allowed, only: %i[deletion_info
                                                     destroy]
  no_authorization_required! :show
  authorization_checked! :destroy, :deletion_info

  # Password confirmation helpers and actions
  include PasswordConfirmation

  before_action :check_password_confirmation, only: [:destroy]

  include Accounts::UserLimits

  before_action :enforce_user_limit, only: [:create]
  before_action -> { enforce_user_limit flash_now: true }, only: [:new]

  include SortHelper
  include CustomFieldsHelper
  include PaginationHelper

  def index
    @groups = Group.visible.sort
    @status = Users::UserFilterComponent.status_param params
    @users = Users::UserFilterComponent.filter params
  end

  def show
    if can_show_user?
      render layout: (can_manage_or_create_users? ? "admin" : "no_menu")
    else
      render_404
    end
  end

  def new
    @user = User.new(language: Setting.default_language)
    @contract = Users::CreateContract.new(@user, current_user)
  end

  def edit
    @membership ||= Member.new
    @individual_principal = @user
    @contract = Users::UpdateContract.new(@user, current_user)
  end

  def create # rubocop:disable Metrics/AbcSize
    call = Users::CreateService
           .new(user: current_user)
           .call(create_params)

    @user = call.result

    if call.success?
      flash[:notice] = I18n.t(:notice_successful_create)
      redirect_to(params[:continue] ? new_user_path : helpers.allowed_management_user_profile_path(@user))
    else
      @contract = Users::CreateContract.new(@user, current_user)
      render action: :new, status: :unprocessable_entity
    end
  end

  def update # rubocop:disable Metrics/AbcSize, Metrics/PerceivedComplexity
    update_params = build_user_update_params
    call = ::Users::UpdateService
             .new(model: @user, user: current_user)
             .with_state(session:)
             .call(update_params.merge(current_password_input: params[:_password_confirmation]))

    if call.success?
      department_result = update_department

      if update_params[:password].present? && @user.change_password_allowed?
        send_information = params[:send_information]

        if @user.invited?
          # setting a password for an invited user activates them implicitly
          if OpenProject::Enterprise.user_limit_reached?
            @user.register!
            show_user_limit_warning!
          else
            @user.activate!
          end

          send_information = true
        end

        if @user.active? && send_information
          UserMailer.account_information(@user, update_params[:password]).deliver_later
        end
      end

      respond_to do |format|
        format.html do
          if department_result&.failure?
            flash[:error] = department_result.errors.full_messages.join("\n")
          else
            flash[:notice] = I18n.t(:notice_successful_update)
          end
          redirect_to action: :edit
        end
      end
    else
      @membership ||= Member.new
      # Clear password input
      @user = call.result
      @user.password = @user.password_confirmation = nil

      respond_to do |format|
        format.html do
          @contract = Users::UpdateContract.new(@user, current_user)
          render action: :edit, status: :unprocessable_entity
        end
      end
    end
  end

  def change_status_info
    @status_change = params[:change_action].to_sym

    render_400 unless %i(activate lock unlock).include? @status_change
  end

  def change_status # rubocop:disable Metrics/AbcSize, Metrics/PerceivedComplexity
    if @user.id == current_user.id
      # user is not allowed to change own status
      flash[:error] = I18n.t("user.error_status_change_self")
      redirect_back_or_default({ action: "edit", id: @user })
      return
    end

    if @user.admin? && !current_user.admin?
      # non-admin users are not allowed to change admin status
      flash[:error] = I18n.t("user.error_admin_change_on_non_admin")
      redirect_back_or_default({ action: "edit", id: @user })
      return
    end

    if (params[:unlock] || params[:activate]) && user_limit_reached?
      show_user_limit_error!

      return redirect_back_or_default({ action: "edit", id: @user })
    end

    activated_account = false

    if params[:unlock]
      @user.failed_login_count = 0
      @user.activate
      activated_account = true
    elsif params[:lock]
      @user.lock
    elsif params[:activate]
      @user.activate
      activated_account = true
    end

    # Was the account activated? (do it before User#save clears the change)
    should_deliver_activation_mail = (@user.status_change == %w[registered active])

    if activated_account && @user.missing_authentication_method?
      flash[:error] = I18n.t("user.error_status_change_failed",
                             errors: I18n.t(:notice_user_missing_authentication_method))
    elsif @user.save
      flash[:notice] = I18n.t(:notice_successful_update)
      if should_deliver_activation_mail
        UserMailer.account_activated(@user).deliver_later
      end
    else
      flash[:error] = I18n.t("user.error_status_change_failed",
                             errors: @user.errors.full_messages.join(", "))
    end
    redirect_back_or_default({ action: "edit", id: @user })
  end

  def resend_invitation # rubocop:disable Metrics/AbcSize
    if @user.admin? && !current_user.admin?
      # non-admin users are not allowed to change admin status
      flash[:error] = I18n.t("user.error_admin_change_on_non_admin")
      redirect_to helpers.allowed_management_user_profile_path(@user)
      return
    end

    status = Principal.statuses[:invited]
    @user.update!(status: status) if @user.status != status

    token = UserInvitation.reinvite_user @user.id

    if token.persisted?
      flash[:notice] = I18n.t(:notice_user_invitation_resent, email: @user.mail)
    else
      logger.error "could not re-invite #{@user.mail}: #{token.errors.full_messages.join(' ')}"
      flash[:error] = I18n.t(:notice_internal_server_error, app_title: Setting.app_title)
    end

    redirect_to helpers.allowed_management_user_profile_path(@user)
  end

  def invitation_link # rubocop:disable Metrics/AbcSize
    if @user.admin? && !current_user.admin?
      # non-admin users are not allowed to change admin status
      render_error_flash_message_via_turbo_stream(message: I18n.t("user.error_admin_change_on_non_admin"))
      respond_with_turbo_streams
      return
    end

    status = Principal.statuses[:invited]
    @user.update!(status: status) if @user.status != status

    token = UserInvitation.reinvite_user(@user.id, send_notification: false)

    if token.persisted?
      link = url_for(controller: "/account", action: :activate, token: token.value)
      respond_with_dialog Users::ShareableLinkDialogComponent.new(
        link:,
        title: I18n.t(:label_invitation_link_dialog_title),
        description: I18n.t(:text_invitation_link_dialog_description)
      )
    else
      logger.error "could not generate invitation link for #{@user.mail}: #{token.errors.full_messages.join(' ')}"
      render_error_flash_message_via_turbo_stream(message: I18n.t(:notice_internal_server_error, app_title: Setting.app_title))
      respond_with_turbo_streams
    end
  end

  def password_reset_link # rubocop:disable Metrics/AbcSize
    if @user.admin? && !current_user.admin?
      # A reset link lets its holder set the target's password, i.e. take over the account.
      # Mirrors Users::UpdateContract#can_manage_user?: only admins may manage other admins.
      render_error_flash_message_via_turbo_stream(message: I18n.t("user.error_password_reset_link_admin_on_non_admin"))
      respond_with_turbo_streams
      return
    end

    unless @user.active? && @user.change_password_allowed?
      render_error_flash_message_via_turbo_stream(message: I18n.t("user.error_password_reset_link_not_allowed"))
      respond_with_turbo_streams
      return
    end

    token = Token::Recovery.new(user_id: @user.id, data: { channel: Token::Recovery::CHANNEL_CHAT_LINK })

    if token.save
      link = url_for(controller: "/account", action: :lost_password, token: token.value)
      respond_with_dialog Users::ShareableLinkDialogComponent.new(
        link:,
        title: I18n.t(:label_password_reset_link_dialog_title),
        description: I18n.t(:text_password_reset_link_dialog_description)
      )
    else
      logger.error "could not generate password reset link for #{@user.mail}: #{token.errors.full_messages.join(' ')}"
      render_error_flash_message_via_turbo_stream(message: I18n.t(:notice_internal_server_error, app_title: Setting.app_title))
      respond_with_turbo_streams
    end
  end

  def destroy
    # true if the user deletes him/herself
    self_delete = (@user == User.current)

    result = Users::DeleteService.new(model: @user, user: User.current).call

    if result.success?
      flash[:notice] = I18n.t("account.deletion_pending")
    else
      flash[:error] = result.errors.full_messages.join(", ")
    end

    respond_to do |format|
      format.html do
        redirect_to self_delete ? signin_path : users_path
      end
    end
  end

  def deletion_info
    respond_with_dialog Users::DeleteDialogComponent.new(user: @user)
  end

  private

  def can_show_user?
    return true if can_manage_or_create_users?
    return true if @user == User.current
    return true if current_user.allowed_globally?(:view_all_principals)

    return false unless @user.active? || @user.registered?

    @user.visible?(current_user)
  end

  def can_manage_or_create_users?
    current_user.allowed_globally?(:manage_user) || current_user.allowed_globally?(:create_user)
  end

  def find_user
    if params[:id] == User::CURRENT_USER_LOGIN_ALIAS || params[:id].nil?
      require_login || return
      @user = User.current
    else
      @user = User.visible.find(params[:id])
    end
  end

  def authorize_for_user
    if (User.current != @user ||
        User.current == User.anonymous) &&
       !User.current.admin?

      respond_to do |format|
        format.html { render_403 }
        format.xml  { head :unauthorized, "WWW-Authenticate" => 'Basic realm="OpenProject API"' }
        format.js   { head :unauthorized, "WWW-Authenticate" => 'Basic realm="OpenProject API"' }
        format.json { head :unauthorized, "WWW-Authenticate" => 'Basic realm="OpenProject API"' }
      end

      false
    end
  end

  def check_if_deletion_allowed
    return if Users::DeleteContract.deletion_allowed?(@user, User.current)

    render_error_flash_message_via_turbo_stream(message: I18n.t("user.error_cannot_delete_user"))
    respond_with_turbo_streams(status: :not_found) do |format|
      format.html { render_404 }
    end
  end

  def my_or_admin_layout
    # TODO: how can this be done better:
    # check if the route used to call the action is in the 'my' namespace
    if url_for(:delete_my_account_info) == request.url
      "my"
    else
      "admin"
    end
  end

  def set_password?(params)
    params[:user][:password].present? && !OpenProject::Configuration.disable_password_choice?
  end

  protected

  def build_user_update_params # rubocop:disable Metrics/AbcSize
    pref_params = permitted_params.pref.to_h
    update_params = permitted_params
      .user_create_as_admin(@user.uses_external_authentication?, @user.change_password_allowed?)
      .to_h
      .merge(pref: pref_params)

    return update_params unless @user.change_password_allowed?

    if params[:user][:assign_random_password]
      password = OpenProject::Passwords::Generator.random_password
      update_params.merge!(
        password:,
        password_confirmation: password,
        force_password_change: true
      )
    elsif set_password? params
      update_params[:password] = params[:user][:password]
      update_params[:password_confirmation] = params[:user][:password_confirmation]
    end

    update_params
  end

  # Reconciles the user's department membership with the submitted department_id.
  # Editing the department is restricted to administrators; the field only appears
  # in the form for admins, and this guard prevents bypassing that via params.
  # Returns the ServiceResult of the membership change, or nil when nothing changed.
  def update_department
    return unless current_user.active_admin?
    return unless params[:user]&.key?(:department_id)

    target_id = params[:user][:department_id].presence&.to_i
    current = @user.department
    return if target_id == current&.id

    target_id ? assign_department(target_id) : remove_department(current)
  end

  def assign_department(department_id)
    department = Group.organizational_units.find_by(id: department_id)
    return unless department

    Departments::AddUserService
      .new(department, user: current_user)
      .call(user_id: @user.id, remove_from_previous_department: true)
  end

  def remove_department(department)
    return unless department

    Departments::RemoveUserService
      .new(department, user: current_user)
      .call(user_id: @user.id)
  end

  def create_params
    permitted_params
      .user_create_as_admin(false, false)
      .merge(admin: params[:user][:admin] || false,
             login: params[:user][:login] || params[:user][:mail],
             status: User.statuses[:invited])
  end
end
