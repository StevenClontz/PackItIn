class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  # A controller can exempt actions by overriding #any_browser_allowed? (see EventsController).
  allow_browser versions: :modern, unless: :any_browser_allowed?

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  # CanCanCan defaults to `current_user`; our Devise resource is Family.
  def current_ability
    @current_ability ||= Ability.new(current_family)
  end

  rescue_from CanCan::AccessDenied do |_exception|
    redirect_to(family_signed_in? ? root_path : new_family_session_path, alert: "You are not authorized to access that page.")
  end

  private

  def any_browser_allowed?
    false
  end
end
