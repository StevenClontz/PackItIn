require "test_helper"

class DensTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  test "guests are sent to sign in" do
    get dens_path
    assert_redirected_to new_family_session_path
  end

  test "a signed-in non-admin family can view the page" do
    sign_in_as "examplefamily"
    get dens_path
    assert_response :success
  end

  test "the page counts active scouts in dens, leaving out inactive ones" do
    expected = Person.active.den_scouts.count
    people(:nguyen_webelos).update!(active: false)
    sign_in_as "examplefamily"
    get dens_path
    assert_select "#scout_count", text: "#{expected - 1} active scouts in dens"
  end

  test "each regular den lists its youth and the adults who share a family with them" do
    sign_in_as "examplefamily"
    get dens_path

    assert_select "#den_lion h3", "🦁 Lion Den"
    assert_select "#den_lion li", text: /Lily Smith.*Lion.*The Example Family/
    assert_select "#den_lion li", text: /Sam Smith.*Adult \(Lion\).*The Example Family/

    assert_select "#den_bear h3", "🐻 Bear Den"
    assert_select "#den_bear li", text: /Ben Jones.*Bear.*The Joneses/
  end

  test "non-admin sees links only for their own family and its people, others plain" do
    sign_in_as "examplefamily"
    get dens_path

    assert_select "#den_lion a[href=?]", person_path(people(:smith_lion)), text: "Lily Smith"
    assert_select "#den_lion a[href=?]", family_path(families(:one)), text: "The Example Family"
    assert_select "#den_bear a", text: "Ben Jones", count: 0
    assert_select "#den_bear a", text: "The Joneses", count: 0
  end

  test "admin sees every person and family linked" do
    sign_in_as "adminfamily"
    get dens_path

    assert_select "#den_lion a[href=?]", person_path(people(:smith_lion)), text: "Lily Smith"
    assert_select "#den_bear a[href=?]", family_path(families(:two)), text: "The Joneses"
  end

  test "a den with no youth shows an empty state for both youth and adults" do
    Person.tiger.destroy_all
    sign_in_as "examplefamily"
    get dens_path

    assert_select "#den_tiger h3", "🐯 Tiger Den"
    assert_select "#den_tiger", text: /No youth in this den yet\./
    assert_select "#den_tiger", text: /No adults linked to this den yet\./
  end

  test "an adult with youth in two different dens appears under both dens' adult lists" do
    families(:one).people.create!(first_name: "Wes", last_name: "Smith", den: :wolf)
    sign_in_as "examplefamily"

    get dens_path
    assert_select "#den_lion li", text: /Sam Smith/
    assert_select "#den_wolf li", text: /Sam Smith/
  end

  test "other_youth people appear under Other Personnel, even with a sibling in a regular den" do
    families(:one).people.create!(first_name: "Robin", last_name: "Smith", den: :other_youth)
    sign_in_as "examplefamily"

    get dens_path
    assert_select "#other_personnel li", text: /Robin Smith.*Other Youth/
    assert_select "#den_lion li", text: /Robin Smith/, count: 0
  end

  test "Other Personnel is tucked away in a collapsed section, and left out when empty" do
    sign_in_as "adminfamily"

    get dens_path
    assert_select "#other_personnel", count: 0

    Person.create!(family: families(:one), first_name: "Robin", last_name: "Smith", den: :other_youth)

    get dens_path
    assert_select "details#other_personnel:not([open]) > summary", /Other Personnel \(\d+\)/
  end

  test "adults whose family has no youth in a regular den appear under Other Personnel" do
    families(:admin).people.create!(first_name: "Ada", last_name: "Admin", den: :adult)
    sign_in_as "examplefamily"

    get dens_path
    assert_select "#other_personnel li", text: /Ada Admin.*Adult.*Pack Administrators/
  end

  test "pack leaders and den leaders are listed" do
    sign_in_as "examplefamily"
    get dens_path

    assert_select "#pack_leadership li", text: /Cubmaster: Sam Smith.*The Example Family/
    assert_select "#den_bear li.leader", text: /Den Leader: Tom Jones.*The Joneses/
    assert_select "#pack_leadership li .badge-den", minimum: 1
    assert_select "#den_bear li.leader .badge-den", "Adult (Bear)"
    assert_select "#den_lion", text: /No den leader assigned yet\./
  end

  test "a leader with no youth in a den isn't repeated under Other Personnel" do
    ada = families(:admin).people.create!(first_name: "Ada", last_name: "Admin", den: :adult)
    ada.leaderships.create!(role: :den_leader, den: :tiger)
    sign_in_as "examplefamily"

    get dens_path
    assert_select "#den_tiger li.leader", text: /Den Leader: Ada Admin/
    assert_select "#other_personnel li", text: /Ada Admin/, count: 0
  end
end
