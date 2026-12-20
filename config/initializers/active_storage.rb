# The stock direct-upload endpoint (POST /rails/active_storage/direct_uploads) accepts uploads from anyone.
# Refuse it; EventUploadsController (a subclass that checks sign-in and permission) is the only way to upload.
# Blocking this also closes the Disk service's PUT endpoint, which only accepts tokens issued here.
Rails.application.config.to_prepare do
  ActiveStorage::DirectUploadsController.before_action(
    -> { head :forbidden }, if: -> { instance_of?(ActiveStorage::DirectUploadsController) }
  )
end
