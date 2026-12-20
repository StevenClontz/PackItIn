require "test_helper"

# Every <select> is enhanced into a filterable combobox (app/javascript/controllers/combobox_controller.js).
class SelectsTest < ActiveSupport::TestCase
  SELECT_HELPER = /(?<![\w.])(?:f\.select|select_tag|f\.collection_select|f\.grouped_collection_select)\b/

  test "every select in the views uses the combobox controller" do
    missing = Dir[Rails.root.join("app/views/**/*.erb")].flat_map do |path|
      # Each ERB output tag, as one string even when it spans lines.
      File.read(path).scan(/<%=.*?%>/m).filter_map do |tag|
        "#{path.delete_prefix("#{Rails.root}/")}: #{tag.squish}" if tag.match?(SELECT_HELPER) && !tag.include?('controller: "combobox"')
      end
    end
    assert_empty missing, "Add data: { controller: \"combobox\" } to these selects"
  end
end
