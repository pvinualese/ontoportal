# ontologies_api_client init (default config works for the UI)
require 'ontologies_api_client'

# Monkey patch to rewrite localhost URLs to api hostname
# This is needed because the API returns localhost in its link responses
module LinkedData
  module Client
    module HTTP
      class << self
        alias_method :original_get, :get
        
        def get(path, params = {}, options = {})
          # Rewrite path if it contains localhost
          path = path.gsub('localhost:9393', 'api:9393') if path.is_a?(String) && path.include?('localhost:9393')
          
          # Execute the request
          result = original_get(path, params, options)
          
          # Rewrite any localhost URLs in the response
          rewrite_localhost_urls(result)
          result
        end
        
        def rewrite_localhost_urls(obj)
          case obj
          when OpenStruct
            obj.each_pair do |key, value|
              if value.is_a?(String) && value.include?('localhost:9393')
                obj[key] = value.gsub('localhost:9393', 'api:9393')
              elsif value.is_a?(OpenStruct) || value.is_a?(Array)
                rewrite_localhost_urls(value)
              end
            end
          when Array
            obj.each { |item| rewrite_localhost_urls(item) }
          when LinkedData::Client::HTTP::Link
            if obj.include?('localhost:9393')
              obj.replace(obj.gsub('localhost:9393', 'api:9393'))
            end
          end
          obj
        end
      end
    end
  end
end

# Configure the LinkedData::Client after Rails initialization is complete
Rails.application.config.after_initialize do
  # Force reset of configuration flags to allow reconfiguration
  # This is necessary because config_connection only runs once
  LinkedData::Client.instance_variable_set(:@settings_run, false)
  LinkedData::Client.instance_variable_set(:@settings_run_connection, false)
  
  # Also clear any existing settings object to force complete reconfiguration
  LinkedData::Client.instance_variable_set(:@settings, OpenStruct.new)
  
  LinkedData::Client.config do |config|
    config.cache        = $CLIENT_REQUEST_CACHING || false
    config.rest_url     = $REST_URL || ENV['API_URL'] || 'http://api:9393'
    config.purl_prefix  = Rails.configuration.settings.purl[:prefix] || 'https://purl.bioontology.org/ontology'
    config.purl_host    = Rails.configuration.settings.purl[:host] || 'purl.bioontology.org'
    config.debug_client = $DEBUG_RUBY_CLIENT || false
    config.debug_client_keys = $DEBUG_RUBY_CLIENT_KEYS || []
    config.apikey = $API_KEY || ENV['API_KEY'] || ''
    config.federated_portals = $PORTALS_INSTANCES ? $PORTALS_INSTANCES.map{|x| x[:api] && x[:apikey] ? [x[:name].downcase.to_sym, x] : nil }.compact.to_h : {}
  end
  
  # IMPORTANT: config_connection must be called to actually configure the connection
  LinkedData::Client.config_connection
  
  # Clear the cached top_level_links in all model classes to force refetch with new configuration
  # This cache can contain old URLs from previous API responses
  ObjectSpace.each_object(Class).select { |klass| klass < LinkedData::Client::Base rescue false }.each do |model_class|
    model_class.instance_variable_set(:@top_level_links, nil) rescue nil
  end

  # Log configuration status after initialization
  Rails.logger.info "LinkedData::Client configured: rest_url=#{LinkedData::Client.settings.rest_url}, connection_configured=#{LinkedData::Client.connection_configured?}"
end
