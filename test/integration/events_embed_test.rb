require "test_helper"

class EventsEmbedTest < ActionDispatch::IntegrationTest
  def policy
    response.headers["Content-Security-Policy"].split(/;\s*/).to_h { |directive| directive.split(" ", 2) }
  end

  test "guests get the events list without navigation, scripts or a session cookie" do
    get embed_events_path

    assert_response :success
    assert_select "li", text: /Pack Meeting/
    assert_select "a[href=?]", event_path(events(:pack_meeting)), minimum: 1
    assert_select "nav", count: 0
    assert_select "script", count: 0
    assert_select "base[target=_blank]"
    assert_nil response.headers["X-Frame-Options"]
    assert_nil response.headers["Set-Cookie"]
  end

  test "any site may frame it" do
    get embed_events_path
    assert_equal "*", policy["frame-ancestors"]
  end

  test "admins see no Edit or Delete controls in the embed" do
    post family_session_path, params: { family: { login: "adminfamily", password: "password123" } }

    get events_path
    assert_select "a", text: "Edit", minimum: 1

    get embed_events_path
    assert_response :success
    assert_select "a", text: "Edit", count: 0
    assert_select "form button", text: "Delete", count: 0
  end

  test "the rest of the site still can't be framed by other sites" do
    get events_path
    assert_equal "'self'", policy["frame-ancestors"]
    assert_equal "SAMEORIGIN", response.headers["X-Frame-Options"]
  end
end
