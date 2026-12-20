require "test_helper"

class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  def policy
    response.headers["Content-Security-Policy"].split(/;\s*/).to_h { |directive| directive.split(" ", 2) }
  end

  test "pages get a nonce-based policy" do
    get new_family_session_path
    assert_response :success

    nonce = css_select("meta[name=csp-nonce]").first["content"]
    assert nonce.present?
    assert_equal "'self' 'nonce-#{nonce}'", policy["script-src"]
    assert_includes policy["style-src"], "'nonce-#{nonce}'"
    assert_equal "'none'", policy["object-src"]
    assert_equal "'self'", policy["frame-ancestors"]
    assert_not_includes response.headers["Content-Security-Policy"], "unsafe-inline"

    # The importmap tags carry the nonce, and the page has no other inline scripts.
    scripts = css_select("script")
    assert scripts.any?
    scripts.each { |script| assert(script["nonce"] == nonce || script["src"], "inline script without the nonce: #{script}") }
  end

  test "stored files are served with a sandboxed policy" do
    blob = ActiveStorage::Blob.create_and_upload!(io: file_fixture("receipt.png").open, filename: "flyer.png", content_type: "image/png")
    get rails_blob_path(blob)
    follow_redirect!
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal SandboxedFiles::POLICY, response.headers["Content-Security-Policy"]
  end

  test "stored PDFs get no policy, so browsers' PDF viewers work" do
    blob = ActiveStorage::Blob.create_and_upload!(io: file_fixture("receipt.pdf").open, filename: "flyer.pdf", content_type: "application/pdf")
    get rails_blob_path(blob)
    follow_redirect!
    assert_response :success
    assert_nil response.headers["Content-Security-Policy"]
  end
end
