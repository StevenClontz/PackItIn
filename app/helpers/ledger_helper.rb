module LedgerHelper
  # "Scout Account: The Joneses", "Fund: General", "Event Account: Campout" or "Outside the pack", linked
  # to its statement when it has one.
  def ledger_owner_link(owner)
    name = LedgerEntry.owner_name(owner)
    case owner
    when Family then link_to(name, family_account_path(owner), class: "text-scout-blue hover:underline")
    when Fund then link_to(name, fund_path(owner), class: "text-scout-blue hover:underline")
    when Event then link_to(name, event_account_path(owner), class: "text-scout-blue hover:underline")
    else name
    end
  end

  # A Date (a ledger line's effective_date) or a time, e.g. "Dec 3, 2026".
  def ledger_date(date)
    date.strftime("%b %-d, %Y")
  end
end
