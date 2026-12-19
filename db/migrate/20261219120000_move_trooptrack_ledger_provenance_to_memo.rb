# Lines replayed from the TroopTrack export were marked with metadata "source" => "trooptrack", and some had the
# tender type "TroopTrack Deposit". The app no longer knows about TroopTrack, so that provenance moves into
# the memo. Balances, amounts and dates are untouched: only the JSON metadata of those lines is rewritten.
class MoveTrooptrackLedgerProvenanceToMemo < ActiveRecord::Migration[8.1]
  # Not DoubleEntry::Line, so this migration never depends on the gem's model.
  class Line < ActiveRecord::Base
    self.table_name = "double_entry_lines"
  end

  MEMO_LIMIT = 200 # LedgerEntry validates the memo's length when an entry is edited.

  def up
    Line.where.not(metadata: nil).find_each do |line|
      metadata = line.metadata
      next unless metadata.is_a?(Hash)

      deposit = metadata["tender_type"] == "TroopTrack Deposit"
      next unless metadata["source"] == "trooptrack" || deposit

      metadata = metadata.except("source")
      metadata.delete("tender_type") if deposit
      metadata["memo"] = self.class.memo_with_note(metadata["memo"], deposit ? "Imported from TroopTrack (TroopTrack deposit)" : "Imported from TroopTrack")
      line.update_columns(metadata: metadata)
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  # "Popcorn sales; Imported from TroopTrack", cutting the original memo short so the whole stays within MEMO_LIMIT.
  def self.memo_with_note(memo, note)
    memo = memo.to_s.strip
    return note if memo.empty?

    separator = "; "
    "#{memo.truncate(MEMO_LIMIT - note.length - separator.length)}#{separator}#{note}"
  end
end
