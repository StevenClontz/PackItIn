namespace :import do
  desc "Import TroopTrack and Scouting America exports from a directory (default data/). DRY_RUN=1 to only report."
  task :trooptrack, [ :dir ] => :environment do |_task, args|
    TroopTrackImport.new(dir: args[:dir].presence || Rails.root.join("data"), dry_run: ENV["DRY_RUN"].present?).run
  end
end
