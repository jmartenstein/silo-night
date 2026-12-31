require_relative '../../config/vcr'

VCR.configure do |config|
  config.configure_rspec_metadata!
end


