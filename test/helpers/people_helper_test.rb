require "test_helper"

class PeopleHelperTest < ActionView::TestCase
  GRAY_CLASSES = "rounded-full px-2 py-0.5 text-xs font-medium bg-gray-100 text-gray-700".freeze

  attr_accessor :current_family

  setup { self.current_family = families(:admin) }

  def family_signed_in? = current_family.present?

  Person.dens.each_key do |den|
    test "the badge for #{den} shows its label and a separate unregistered pill" do
      assert_dom_equal %(<span class="badge-den #{GRAY_CLASSES}">#{I18n.t("people.dens.#{den}")}</span> ) +
                       %(<span class="badge-unregistered #{GRAY_CLASSES}">#{I18n.t("people.unregistered")}</span>),
                       person_badges(Person.new(den: den))
    end
  end

  test "the badge uses the display label, not the raw den" do
    assert_includes person_badges(Person.new(den: "aol")), ">AOL<"
    assert_includes person_badges(Person.new(den: "aol")), ">Unregistered<"
    assert_includes person_badges(people(:smith_dad)), ">Adult (Lion)<"
  end

  test "an adult's badge lists every regular den in their family, in den order" do
    families(:one).people.create!(first_name: "Wes", last_name: "Smith", den: :bear)
    assert_includes person_badges(people(:smith_dad)), ">Adult (Lion/Bear)<"
  end

  test "an adult with no regular-den family members gets a plain badge" do
    solo_adult = families(:admin).people.create!(first_name: "Ada", last_name: "Admin", den: :adult, scouting_america_id: "SA-100003")
    assert_includes person_badges(solo_adult), ">Adult<"
    assert_not_includes person_badges(solo_adult), "("
  end

  test "an other_youth sibling never appears in the parenthetical" do
    families(:two).people.create!(first_name: "Kit", last_name: "Jones", den: :other_youth)
    assert_includes person_badges(people(:jones_dad)), ">Adult (Bear)<"
  end

  test "an inactive person gets a separate Inactive pill" do
    person = Person.new(den: :lion, scouting_america_id: "SA-1", active: false)
    assert_dom_equal %(<span class="badge-den #{GRAY_CLASSES}">Lion</span> <span class="badge-inactive #{GRAY_CLASSES}">Inactive</span>),
                     person_badges(person)
  end

  test "a registration expiring within 30 days gets an amber due pill" do
    travel_to Date.new(2026, 12, 19) do
      html = person_badges(Person.new(den: :lion, scouting_america_id: "SA-1", registration_expires_on: Date.new(2026, 12, 29)))
      assert_includes html, ">Registration due Dec 29<"
      assert_includes html, "bg-amber-100"
      assert_includes html, %(title="December 29, 2026")
    end
  end

  test "an SYT that has expired gets a red expired pill" do
    travel_to Date.new(2026, 12, 19) do
      html = person_badges(Person.new(den: :adult, scouting_america_id: "SA-1", syt_expires_on: Date.new(2026, 12, 18)))
      assert_includes html, ">SYT expired<"
      assert_includes html, "bg-red-100"
    end
  end

  test "an expiry more than 30 days out gets no renewal pill" do
    travel_to Date.new(2026, 12, 19) do
      html = person_badges(Person.new(den: :lion, scouting_america_id: "SA-1",
                                  registration_expires_on: Date.new(2027, 2, 2), syt_expires_on: Date.new(2027, 2, 2)))
      assert_not_includes html, "badge-renewal"
      assert_not_includes html, "badge-expired"
    end
  end

  test "a non-admin sees only the den pill" do
    self.current_family = families(:one)
    person = Person.new(den: :lion, active: false, registration_expires_on: Date.current - 1)
    assert_dom_equal %(<span class="badge-den #{GRAY_CLASSES}">Lion</span>), person_badges(person)
  end

  test "a signed-out visitor sees only the den pill" do
    self.current_family = nil
    assert_dom_equal %(<span class="badge-den #{GRAY_CLASSES}">Lion</span>), person_badges(Person.new(den: :lion))
  end
end
