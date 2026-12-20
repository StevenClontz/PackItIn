# The stock direct-upload endpoint (POST /rails/active_storage/direct_uploads) accepts uploads from anyone.
# Refuse it; EventUploadsController (a subclass that checks sign-in and permission) is the only way to upload.
# Blocking this also closes the Disk service's PUT endpoint, which only accepts tokens issued here.
Rails.application.config.to_prepare do
  # The controllers that send stored files' bytes from our origin (see SandboxedFiles).
  [ ActiveStorage::DiskController, ActiveStorage::Blobs::ProxyController, ActiveStorage::Representations::ProxyController ].each do |controller|
    controller.include SandboxedFiles
    controller.sandbox_served_files
  end

  ActiveStorage::DirectUploadsController.before_action(
    -> { head :forbidden }, if: -> { instance_of?(ActiveStorage::DirectUploadsController) }
  )
end
