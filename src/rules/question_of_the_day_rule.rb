module Rules
  class QuestionOfTheDayRule < BaseRule
    def self.name
      "Question of the Day Rule"
    end

    def on_upsert
      @authors_regex = /#{Array(config["author"]["name"]).map { |a| Regexp.escape(a) }.join("|")}/i if config.dig("author", "name")
      @flair_ids = Array(config["flair_template_id"]).to_set
      @title_prefix = config["title (starts-with)"]&.downcase

      @comment_text_template = config["comment"]
      @comment_sticky = !!config["comment_stickied"]

      @google_sheet_config = config["body"]["google_sheet"].transform_keys(&:to_sym)
      @questions_config = config["body"]["questions"].transform_keys(&:to_sym)
    end

    def static_post_check?(rabbit_message)
      (!@authors_regex || @authors_regex.match?(rabbit_message[:reddit][:author][:name])) &&
        (!@title_prefix || rabbit_message[:reddit][:title].downcase.strip.start_with?(@title_prefix)) &&
        @flair_ids.include?(rabbit_message[:reddit][:link_flair_template_id])
    end

    def post_check(rabbit_message)
      RuleResult::CustomAction.new(rule_module: self, rabbit_message:)
    end

    def execute_post(custom_action)
      super(custom_action)
      date = Date.parse(custom_action.rabbit_message[:reddit][:title])
      row = google_sheets_service
        .fetch_row(spreadsheet_id: @google_sheet_config[:id], tab_name: @google_sheet_config[:tab_name],
                   column: @google_sheet_config[:date_column], cell_value: date.strftime('%-m/%-d/%Y'))

      questions_text = calc_questions_text(custom_action, row)

      comment_text = placeholder_service.replace_placeholders(
        @comment_text_template, fullname: custom_action.rabbit_message[:reddit][:name], customs: {
        questions: questions_text
      })

      reddit.mod_comment(custom_action.rabbit_message[:reddit][:name], comment_text, sticky: @comment_sticky)
    end

    def calc_questions_text(custom_action, row)
      question_index = google_sheets_service.column_index(@google_sheet_config[:question_column])
      attribution_index = google_sheets_service.column_index(@google_sheet_config[:attribution_column])
      modified_index = google_sheets_service.column_index(@google_sheet_config[:modified_column])

      questions = []
      while question_index < row.size && row[question_index]
        question = row[question_index]
        modified = row[modified_index].downcase == 'true'

        attribution = row[attribution_index].strip.empty? ?
          @questions_config[:anonymous_attributions].sample :
          "u/" + row[attribution_index].strip.delete_prefix("/u/").delete_prefix("u/")
        question_word = modified ?
          @questions_config[:modified_question_words].sample + @questions_config[:modified_question_word_extra] :
          @questions_config[:question_words].sample

        questions << placeholder_service.replace_placeholders(
          @questions_config[:question_template], fullname: custom_action.rabbit_message[:reddit][:name], customs: {
          question_word:, attribution:, question:
        })

        question_index += @google_sheet_config[:columns_per_question]
        attribution_index += @google_sheet_config[:columns_per_question]
        modified_index += @google_sheet_config[:columns_per_question]
      end

      questions.join(@questions_config[:question_joiner])
    end
  end
end
