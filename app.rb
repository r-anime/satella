require 'dotenv/load'

require_relative './src/logger'
$logger.info { "Starting up Satella at: #{ENV["GIT_REPO_URL"]}/tree/#{ENV["GIT_COMMIT_HASH"]}" }

Signal.trap("TERM") do
  Thread.new do
    $logger.info { "Shutting down Satella" }
  end.join
  exit
end

require_relative './src/services/discord_service'
require_relative './src/services/placeholder_service'
require_relative './src/services/rabbit_service'
require_relative './src/services/reddit_service'
require_relative './src/services/toolbox_service'
require_relative './src/services/google_sheets_service'
require_relative './src/services/youtube_service'
require_relative './src/db'
require_relative './src/rules_config'
require_relative './src/rules'

def main
  reddit = RedditService.new(
    user_agent: ENV['REDDIT_USER_AGENT_RUBY'],
    client_id: ENV['REDDIT_CLIENT_ID'],
    secret: ENV['REDDIT_SECRET'],
    username: ENV['REDDIT_USERNAME'],
    password: ENV['REDDIT_USER_PASSWORD']
  )

  discord = DiscordService.new

  placeholder_service = PlaceholderService.new
  toolbox_service = ToolboxService.new(reddit:, discord:)
  google_sheets_service = GoogleSheetsService.new(ENV['GOOGLE_SHEETS_API_TOKEN'])
  youtube_service = YouTubeService.new(ENV['YOUTUBE_API_TOKEN'])

  rules_config = RulesConfig.new(reddit:, discord:, placeholder_service:, toolbox_service:, google_sheets_service:, youtube_service:)
  reddit.rules_config = rules_config

  toolbox_service.fetch_toolbox!
  rules_config.start_up!

  $logger.info { "active rules: #{rules_config.active_rule_modules.map { |rm| "#{rm.name}: #{rm.priority}" }}" }

  rabbit = RabbitService.new(
    host: ENV['RABBITMQ_HOST'],
    port: ENV['RABBITMQ_PORT'],
    username: ENV['RABBITMQ_USER'],
    password: ENV['RABBITMQ_PASS'],
    vhost: ENV['RABBITMQ_VHOST'],
    retry_exchange_name: "#{ENV['RABBITMQ_EXCHANGE']}.#{ENV['RABBITMQ_RETRY_EXCHANGE_PREFIX']}",
    queues: get_queues(rules_config),
    log_level: ENV['LOG_LEVEL_CONSOLE']
  )

  rabbit.listen!
end

def get_queues(rules_config)
  missing = []
  queues = ENV.select { |k, _| k.start_with?(RabbitService::RABBIT_QUEUE_ENV_PREFIX) }
              .transform_keys { |k| k.delete_prefix(RabbitService::RABBIT_QUEUE_ENV_PREFIX).downcase.to_sym }
              .map do |queue_key, queue_name|
    handler_name = "handle_#{queue_key.to_s.singularize}"
    missing << handler_name unless respond_to?(handler_name, true)
    [queue_key, {queue_name: queue_name, handler: method(handler_name).curry.call(rules_config)}] if respond_to?(handler_name, true)
  end.compact.to_h

  raise NoMethodError, "Missing handler methods: #{missing.join(', ')}" if missing.any?

  queues
end

def handle_post(rules_config, message)
  if $logger.level <= Logger::TRACE
    $logger.trace { "[posts] Received: #{JSON.generate(message)}" }
  else
    $logger.info { "[posts] Received: #{message[:reddit][:id]}" }
  end

  results = rules_config.active_rule_modules
    .select { |rule_module| rule_module.base_static_post_check?(message) }
    .select { |rule_module| rule_module.static_post_check?(message) }
    .map { |rule_module| ActiveRecord::Base.connection.cache { rule_module.post_check(message) } }
    .reject { |rule_result| rule_result.is_a?(RuleResult::NoAction) }
  # TODO actually process and merge results into generic grand action
  results.each { |rule_result| ActiveRecord::Base.connection.cache { rule_result.rule_module.execute_post(rule_result) } }
end

def handle_comment(rules_config, message)
  if $logger.level <= Logger::TRACE
    $logger.trace { "[comments] Received: #{JSON.generate(message)}" }
  else
    $logger.info { "[comments] Received: #{message[:reddit][:id]}" }
  end

  results = rules_config.active_rule_modules
    .select { |rule_module| rule_module.base_static_comment_check?(message) }
    .select { |rule_module| rule_module.static_comment_check?(message) }
    .map { |rule_module| ActiveRecord::Base.connection.cache { rule_module.comment_check(message) } }
    .reject { |rule_result| rule_result.is_a?(RuleResult::NoAction) }
  # TODO actually process and merge results into generic grand action
  results.map { |rule_result| ActiveRecord::Base.connection.cache { rule_result.rule_module.execute_comment(rule_result) } }
end

def handle_mod_action(rules_config, message)
  if $logger.level <= Logger::TRACE
    $logger.trace { "[mod_actions] Received: #{JSON.generate(message)}" }
  else
    $logger.info { "[mod_actions] Received: #{message[:reddit][:id]}" }
  end

  results = rules_config.active_rule_modules
    .select { |rule_module| rule_module.base_static_mod_action_check?(message) }
    .select { |rule_module| rule_module.static_mod_action_check?(message) }
    .map { |rule_module| ActiveRecord::Base.connection.cache { rule_module.mod_action_check(message) } }
    .reject { |rule_result| rule_result.is_a?(RuleResult::NoAction) }
  # TODO actually process and merge results into generic grand action
  results.map { |rule_result| ActiveRecord::Base.connection.cache { rule_result.rule_module.execute_mod_action(rule_result) } }
end

main
