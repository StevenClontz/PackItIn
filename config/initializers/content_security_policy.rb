# Be sure to restart your server when you modify this file.

# Application-wide Content-Security-Policy: defence in depth against XSS in admin-written Markdown and
# other user text. Scripts and inline styles need the per-session nonce (importmap tags, Turbo's progress
# bar and csp_meta_tag get it automatically). See the Securing Rails Applications Guide:
# https://guides.rubyonrails.org/security.html#content-security-policy-header
#
# Responses that serve uploaded files get their own, stricter policy instead (SandboxedFiles).

# EasyMDE (the event description editor) loads Font Awesome for its toolbar icons from this CDN.
EASYMDE_FONT_AWESOME_HOST = "https://maxcdn.bootstrapcdn.com"

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.script_src  :self
    policy.style_src   :self, EASYMDE_FONT_AWESOME_HOST
    policy.font_src    :self, :data, EASYMDE_FONT_AWESOME_HOST
    # Event descriptions may link images from anywhere; the editor previews pasted images as blobs.
    policy.img_src     :self, :https, :data, :blob
    policy.connect_src :self
    policy.object_src  :none
    policy.base_uri    :self
    policy.frame_ancestors :self
    # No form_action: paying online POSTs here and is redirected to Stripe Checkout, which form-action
    # would block.
  end

  # Session nonces: stable across Turbo Drive visits, so scripts Turbo adds keep working. A first visit has no
  # session id yet, so it gets a random one (an empty nonce would block the importmap scripts).
  config.content_security_policy_nonce_generator = ->(request) { request.session.id.to_s.presence || SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src style-src]
end

# letter_opener_web's pages use inline scripts without nonces; it only exists in development.
if Rails.env.development?
  Rails.application.config.to_prepare do
    LetterOpenerWeb::ApplicationController.content_security_policy false
  end
end
