module LedgerHelper
  # "Scout Account: The Joneses", "Fund: General", "Event Account: Campout" or "Outside the pack", linked
  # to its statement when it has one.
  def ledger_owner_link(owner)
    case owner
    when :outside, nil then "Outside the pack"
    when Family then link_to("Scout Account: #{owner.name}", family_account_path(owner), class: "text-scout-blue hover:underline")
    when Fund then link_to("Fund: #{owner.name}", fund_path(owner), class: "text-scout-blue hover:underline")
    when Event then link_to("Event Account: #{owner.title}", event_account_path(owner), class: "text-scout-blue hover:underline")
    end
  end

  def ledger_date(time)
    time.strftime("%b %-d, %Y")
  end
end
