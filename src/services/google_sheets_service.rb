require 'google/apis/sheets_v4'

class GoogleSheetsService
  attr_accessor :client

  def initialize(api_token)
    @client = Google::Apis::SheetsV4::SheetsService.new
    @client.key = api_token
  end

  def fetch_row(spreadsheet_id:, tab_name:, column:, cell_value:)
    column_values = @client.get_spreadsheet_values(spreadsheet_id, "#{tab_name}!#{column}:#{column}")
                           .values

    row_index = column_values.index { |row| row&.first == cell_value }
    raise "Unable to find cell value \"#{cell_value}\" in sheet: \"#{spreadsheet_id}\", tab: \"#{tab_name}\" and column: \"#{column}\"" unless row_index

    row_number = row_index + 1

     @client.get_spreadsheet_values(spreadsheet_id, "#{tab_name}!#{row_number}:#{row_number}")
            .values
            .first
  end

  def column_index(column_code)
    column_code.chars.reduce(0) { |index, char| index * 26 + char.ord - 64 } - 1
  end

  def fetch_video_duration(id)
    $logger.debug { "Fetching YouTube duration for #{id}" }
    response = @client.list_videos('contentDetails', id:)
    ISO8601::Duration.new(response.items.first.content_details.duration).to_seconds.to_i
  end
end
