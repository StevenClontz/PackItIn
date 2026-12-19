module DensHelper
  DEN_EMOJI = { "lion" => "🦁", "tiger" => "🐯", "wolf" => "🐺", "bear" => "🐻", "webelos" => "🌽", "aol" => "🎯" }.freeze

  def den_emoji(den)
    emoji = DEN_EMOJI[den.to_s]
    tag.span(emoji, aria: { hidden: true }) if emoji
  end

  def person_name_or_link(person)
    return person.full_name unless can? :show, person
    link_to person.full_name, person_path(person), class: "font-medium text-scout-blue hover:underline"
  end

  def family_name_or_link(family)
    return family.name unless can? :show, family
    link_to family.name, family_path(family), class: "text-scout-blue hover:underline"
  end
end
