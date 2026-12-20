# For controllers that send uploaded files (receipt photos and scans, ActiveStorage blobs). An image or
# other file opened directly gets a sandboxed policy that runs no script and loads nothing else, so a
# file that slips past the content-type checks can't act as a page on our origin.
#
# PDFs get no policy at all: browsers' built-in PDF viewers refuse to render under `sandbox` or
# `object-src 'none'`, and they don't run the file's scripts with our origin's privileges.
module SandboxedFiles
  extend ActiveSupport::Concern

  POLICY = "default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; sandbox".freeze

  class_methods do
    # Options as for before_action, e.g. `only: :file`.
    def sandbox_served_files(**options)
      content_security_policy(false, **options)
      after_action :sandbox_served_file, **options
    end
  end

  private

  def sandbox_served_file
    return if response.media_type == "application/pdf"

    response.headers[ActionDispatch::Constants::CONTENT_SECURITY_POLICY] = POLICY
  end
end
