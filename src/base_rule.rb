require_relative './rule_result'

# TODO have a standard class that is a subclass of this
# it should parse auto mod and provide baseline checks for anything that is there
# it should have a list of auto mod fields to ignore.
class BaseRule
  attr_reader :reddit, :discord
  attr_accessor :config, :rules_config, :placeholder_service, :toolbox_service, :google_sheets_service, :youtube_service

  def initialize(config:, reddit:, discord:, rules_config:, placeholder_service:, toolbox_service:, google_sheets_service:, youtube_service:)
    @config = config
    @reddit = reddit
    @discord = discord
    @rules_config = rules_config
    @placeholder_service = placeholder_service
    @toolbox_service = toolbox_service
    @google_sheets_service = google_sheets_service
    @youtube_service = youtube_service
  end

  # @abstract true
  # @fast true
  # The name of the rule (without the prefix), to be matched against the id field in automod config
  # @return string
  def self.name
    raise NotImplementedError, "#{self.class} must implement #name"
  end

  # @abstract true
  # @fast true
  # The name of the rule (without the prefix), to be matched against the id field in automod config
  # @return string
  def name
    self.class.name
  end

  # @overrideable false
  # @parallel false
  # @fast false
  # a hook to run when the rules are initialized or updated
  # this should be the sole initialization of (automod based) config for a rule module
  # @return nil
  def base_on_upsert
    if config
      @check_mods = if !config["moderators_exempt"].nil?
        !config["moderators_exempt"]
      else
        !["report", "remove"].include?(config["action"])
      end
    end
  end

  # @abstract true
  # @parallel false
  # @fast false
  # a hook to run when the rules are initialized or updated
  # this should be the sole initialization of (automod based) config for a rule module
  # @return nil
  def on_upsert
    raise NotImplementedError, "#{self.class} must implement #on_upsert"
  end

  # @fast true
  # gets the priority of the rule for the order they should be processed in
  # @return integer
  def priority
    config&.[]('priority') || 0
  end

  # @overridable true
  # @parallel false
  # Use this if it should always be active and doesn't have an automod config
  # This is mainly for internal use only, for rules like the RuleUpdaterRule
  # @return boolean
  def self.no_automod_config?
    false
  end

  # @overridable true
  # @parallel false
  # Use this if it should always be active and doesn't have an automod config
  # This is mainly for internal use only, for rules like the RuleUpdaterRule
  # @return boolean
  def no_automod_config?
    self.class.no_automod_config?
  end

  # @overridable false
  # @parallel false
  # @fast true
  # A hook for global static post eligibility to be run.
  # This should not be overridden. Use static_post_check? instead.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return true if the other checker should be invoked
  def base_static_post_check?(rabbit_message)
    @check_mods || !rules_config.mods.include?(rabbit_message[:reddit][:author][:name])
  end

  # @overridable false
  # @parallel false
  # @fast true
  # A hook for global static comment eligibility to be run.
  # This should not be overridden. Use static_comment_check? instead.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return true if the other checker should be invoked
  def base_static_comment_check?(rabbit_message)
    @check_mods || !rules_config.mods.include?(rabbit_message[:reddit][:author][:name])
  end

  # @overridable false
  # @parallel false
  # @fast true
  # A hook for global static mod action eligibility to be run.
  # This should not be overridden. Use static_mod_action_check? instead.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return true if the other checker should be invoked
  def base_static_mod_action_check?(_rabbit_message)
    true
  end

  # @overridable true
  # @parallel false
  # @fast true
  # A hook for static post eligibility to be run.
  # There should be no long processing like a DB call or an API call in this.
  # This is just to determine if it remotely makes sense to run the checker for this given the existing data.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return true if the main checker should be invoked
  def static_post_check?(_rabbit_message)
    false
  end

  # @overridable true
  # @parallel false
  # @fast true
  # A hook for static comment eligibility to be run.
  # There should be no long processing like a DB call or an API call in this.
  # This is just to determine if it remotely makes sense to run the checker for this given the existing data.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return true if the main checker should be invoked
  def static_comment_check?(_rabbit_message)
    false
  end

  # @overridable true
  # @parallel false
  # @fast true
  # A hook for static mod action eligibility to be run.
  # There should be no long processing like a DB call or an API call in this.
  # This is just to determine if it remotely makes sense to run the checker for this given the existing data.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return true if the main checker should be invoked
  def static_mod_action_check?(_rabbit_message)
    false
  end

  # @overridable true
  # @parallel false
  # @fast false
  # A hook for the actual post rule check.
  # This can use DB calls or API requests to do so.
  # Eventually it will be run in parallel, but currently it is run in sequence.
  # No action should be taken in this method. Those should be done in execute_post.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return args for execute_post at the moment. Eventually it will return a custom object detailing what action it would like to take, and letting the main loop take care of combining them all and doing it at the end. For now, put all result effect in execute_post.
  def post_check(rabbit_message)
    RuleResult::NoAction.new(rule_module: self, rabbit_message:)
  end

  # @overridable true
  # @parallel false
  # @fast false
  # A hook for the actual comment rule check.
  # This can use DB calls or API requests to do so.
  # Eventually it will be run in parallel, but currently it is run in sequence.
  # No action should be taken in this method. Those should be done in execute_comment.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return args for execute_comment at the moment. Eventually it will return a custom object detailing what action it would like to take, and letting the main loop take care of combining them all and doing it at the end. For now, put all result effect in execute_comment.
  def comment_check(rabbit_message)
    RuleResult::NoAction.new(rule_module: self, rabbit_message:)
  end

  # @overridable true
  # @parallel false
  # @fast false
  # A hook for the actual mod action rule check.
  # This can use DB calls or API requests to do so.
  # Eventually it will be run in parallel, but currently it is run in sequence.
  # No action should be taken in this method. Those should be done in execute_comment.
  # @param rabbit_message The rabbitmq message with the reddit and db object in json form
  # @return args for execute_mod_action at the moment. Eventually it will return a custom object detailing what action it would like to take, and letting the main loop take care of combining them all and doing it at the end. For now, put all result effect in execute_mod_action.
  def mod_action_check(rabbit_message)
    RuleResult::NoAction.new(rule_module: self, rabbit_message:)
  end

  # @overridable true (you should still call super)
  # @parallel false
  # @fast false
  # For now, it should use direct side effects to achieve it's effects.
  # This will eventually be changed to just have exceptional effects (beyond the standard actions). It will only be called if the checks say that it should run.
  # @param result The RuleResult that the post_check returned
  # @return nil
  def execute_post(result)
    $logger.info do
      attrs = [:id, [:author, :name], :link_flair_text, :title]
        .map { Array(it) }.map do
        [it.map(&:to_s).join('.').to_sym, result.rabbit_message[:reddit].dig(*it)]
      end.reject { |(key, value)| !value }.to_h
      "#{self.class.name} Actioning message: #{attrs}"
    end
  end

  # @overridable true (you should still call super)
  # @parallel false
  # @fast false
  # For now, it should use direct side effects to achieve it's effects.
  # This will eventually be changed to just have exceptional effects (beyond the standard actions). It will only be called if the checks say that it should run.
  # @param result The RuleResult that the check_check returned
  # @return nil
  def execute_comment(result)
    $logger.info do
      attrs = [:id, [:author, :name], :body]
        .map { Array(it) }.map do
        [it.map(&:to_s).join('.').to_sym, result.rabbit_message[:reddit].dig(*it).truncate(300)]
      end.reject { |(key, value)| !value }.to_h
      "#{self.class.name} Actioning message: #{attrs}"
    end
  end

  # @overridable true (you should still call super)
  # @parallel false
  # @fast false
  # For now, it should use direct side effects to achieve it's effects.
  # This will eventually be changed to just have exceptional effects (beyond the standard actions). It will only be called if the checks say that it should run.
  # @param result The RuleResult that the mod_action_check returned
  # @return nil
  def execute_mod_action(result)
    $logger.info do
      attrs = [:mod_id36, :action, :details, :description].map { [it, result.rabbit_message[:reddit][it]] }.to_h
      "#{self.class.name} Actioning message: #{attrs}"
    end
  end

  def to_short_s
    attrs = [:name, :priority]
      .map { |attr| "#{attr}=#{send(attr)&.inspect}" }
      .join(', ')
    "#<#{self.class} #{attrs}>"
  end

  def inspect
    attrs = [:name, :priority, :config]
      .map { |attr| "#{attr}=#{send(attr)&.inspect}" }
      .join(', ')
    "#<#{self.class} #{attrs}>"
  end

  protected

  # @overridable false
  # @helper true
  # @fast true
  # A helper method to parse and handle config that can apply to multiple flairs and should be linked together.
  # @param an block for doing a calculated config for a specific flair. Yields the unmodified specific flair config
  # @return a hash of each flairs configuration
  def parse_multi_flair_config
    config["body"]["flair_configs"].flat_map do |flair_config|
      Array(flair_config["flairs"]).map do |flair|
        merged_flair_config = flair_config.symbolize_keys.merge(flairs: Array(flair_config["flairs"]))
        [flair, block_given? ? yield(merged_flair_config) : merged_flair_config]
      end
    end.map do |(flair, c)|
      [flair, c.merge(human_flairs: c[:flairs].join("/"))]
    end.to_h
  end
end
